#!/usr/bin/env python3
"""E7b 분석 — mixed 쓰기 지표 (W1~W4 · U1 · U2 · L1 · L2 · T1 · D1 · X1 · F) 를 회차별로 낸다.

출처: perf/results/E7b/card.md "판정 지표" · "가설 H(E7b 쓰기 · 분산 / 집중)" · "가설 H(E7b 반영)".
측정 경로 밖의 분석 도구다 — 결과 폴더를 읽기만 하고 아무것도 쓰지 않는다 (출력은 stdout).
E4 · E7a mixed 폴더에도 그대로 돌릴 수 있다 (트리거 행이 없으면 U 는 비운다).

사용:
  python -I perf/analysis/E7b_write.py <mixed 스탬프 폴더> [--json]
입력 (스탬프 폴더 아래):
  manifest.json                runs[] (구간 · dropped · lock_wait · votes_1561_*), params.mixed
  run<n>/k6_summary.json       vote · ranking (med · p(95) · p(99) · avg), *_dropped_iterations, vus_peak, reflect_lag, config
  run<n>/pgss.csv              투표 INSERT(toplevel t) · 트리거 upsert(toplevel f) · FK KEY SHARE(f) · 랭킹 행
  run<n>/wait_events.csv       1초 샘플 — kbo_db client backend 의 active 행
  run<n>/docker_stats.csv      postgres · app · nginx CPU
정의 (카드):
  W1 · W2 · W99 · 투표 avg   k6 vote.med · p(95) · p(99) · avg (ms)
  W3 · W4                    INSERT INTO votes (toplevel t) mean_exec_time · shared_blks_hit / calls
  U1 · U2                    INSERT INTO ranking_agg … ON CONFLICT (toplevel f) mean · max / stddev (calls 함께)
  L1                         회차 구간 wait_events 의 Lock:transactionid + Lock:tuple 행 수 (세션·초)
  L2                         회차 구간 client backend active 행의 대기 종류별 수 (wait_event 없는 행 = CPU)
  T1                         INSERT 세션(query 가 'INSERT INTO votes' 로 시작)의 IO:WALSync + LWLock:WALWrite 행 수 / 샘플 수
                             ÷ 투표 도착률(params vote_rate, 측정 투표는 뺀다) — 리틀의 법칙, ms
  D1                         vote_dropped_iterations · ranking_dropped_iterations · vus_peak
"""
import csv
import json
import sys
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path


def iso_ms(s):
    base, _, frac = s.rstrip("Z").partition(".")
    sec = datetime.strptime(base, "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc).timestamp()
    return (sec + (float("0." + frac) if frac else 0.0)) * 1000.0


def norm(q):
    return " ".join(q.split())


def pgss_rows(path):
    out = {"insert": None, "upsert": None, "fk": None, "ranking": None, "dup": None}
    for r in csv.DictReader(path.open(encoding="utf-8")):
        q = norm(r["query"])
        top = r["toplevel"]
        row = {
            "calls": int(r["calls"]),
            "mean": float(r["mean_exec_time"]),
            "max": float(r["max_exec_time"]),
            "stddev": float(r["stddev_exec_time"]),
            "total": float(r["total_exec_time"]),
            "hit_per_call": int(r["shared_blks_hit"]) / int(r["calls"]) if int(r["calls"]) else None,
            "read": int(r["shared_blks_read"]),
        }
        if top == "t" and q.startswith("INSERT INTO votes"):
            out["insert"] = row
        elif top == "f" and q.startswith("INSERT INTO ranking_agg"):
            out["upsert"] = row
        elif top == "f" and "players" in q and "FOR KEY SHARE" in q:
            out["fk"] = row
        elif top == "t" and q.startswith("SELECT EXISTS") and "FROM votes" in q:
            out["dup"] = row
        elif top == "t" and q.startswith("SELECT") and ("FROM ranking_agg a" in q or "FROM ranking_mv m" in q
                                                       or ("FROM votes v" in q and "GROUP BY" in q)):
            # mixed 는 limit=5 · limit=22 가 같은 쿼리 모양이라 한 행 — 경로가 섞이면 calls 가 큰 쪽
            if out["ranking"] is None or row["calls"] > out["ranking"]["calls"]:
                row["path"] = "agg" if "ranking_agg" in q else ("mv" if "ranking_mv" in q else "live")
                out["ranking"] = row
    return out


def waits(path, start, end):
    by_event = Counter()
    insert_flush = 0
    ts = set()
    for r in csv.DictReader(path.open(encoding="utf-8")):
        t = iso_ms(r["ts"])
        if not (start <= t <= end):
            continue
        ts.add(r["ts"])
        if r["backend_type"] != "client backend" or r["datname"] != "kbo_db" or r["state"] != "active":
            continue
        if r["application_name"] == "psql":
            continue
        key = f"{r['wait_event_type']}:{r['wait_event']}" if r["wait_event_type"] else "CPU"
        by_event[key] += 1
        if norm(r["query"]).startswith("INSERT INTO votes") and key in ("IO:WALSync", "LWLock:WALWrite"):
            insert_flush += 1
    return by_event, insert_flush, len(ts)


def cpu(path, start, end):
    acc = {}
    for line in path.read_text(encoding="utf-8").splitlines()[1:]:
        c = line.split(",")
        if len(c) < 3:
            continue
        t = iso_ms(c[0])
        if start <= t <= end:
            acc.setdefault(c[1], []).append(float(c[2].rstrip("%")))
    return {k: sum(v) / len(v) for k, v in acc.items()}


def rel(a, b):
    return None if (a is None or b in (None, 0)) else (a - b) / b


def main(argv):
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except AttributeError:
        pass
    args = [a for a in argv if not a.startswith("--")]
    if not args:
        print(__doc__, file=sys.stderr)
        return 2
    stamp = Path(args[0])
    m = json.loads((stamp / "manifest.json").read_text(encoding="utf-8"))
    mixed = (m.get("params") or {}).get("mixed") or {}
    vote_rate = mixed.get("vote_rate")
    runs = []
    for r in m["runs"]:
        n = r["n"]
        d = stamp / f"run{n}"
        start, end = iso_ms(r["started_at"]), iso_ms(r["ended_at"])
        s = json.loads((d / "k6_summary.json").read_text(encoding="utf-8"))
        p = pgss_rows(d / "pgss.csv")
        ev, flush, nts = waits(d / "wait_events.csv", start, end)
        l1 = ev.get("Lock:transactionid", 0) + ev.get("Lock:tuple", 0)
        vote, rank = s.get("vote") or {}, s.get("ranking") or {}
        rl = s.get("reflect_lag") or {}
        runs.append({
            "n": n,
            "valid": r.get("valid"),
            "fault_vote_player": (s.get("config") or {}).get("fault_vote_player"),
            "W1": vote.get("med"), "W2": vote.get("p(95)"), "W99": vote.get("p(99)"), "vote_avg": vote.get("avg"),
            "vote_count": vote.get("count"), "vote_failed_rate": r.get("vote_failed_rate"),
            "vote_status": s.get("vote_status"), "vote_fail_codes": s.get("vote_fail_codes"),
            "X1": rank.get("med"), "ranking_p95": rank.get("p(95)"), "ranking_p99": rank.get("p(99)"),
            "W3": p["insert"]["mean"] if p["insert"] else None,
            "W4": p["insert"]["hit_per_call"] if p["insert"] else None,
            "insert": p["insert"], "upsert": p["upsert"], "fk": p["fk"], "dup": p["dup"], "ranking_pgss": p["ranking"],
            "U1": p["upsert"]["mean"] if p["upsert"] else None,
            "U_calls_eq_insert": (p["upsert"]["calls"] == p["insert"]["calls"]) if (p["upsert"] and p["insert"]) else None,
            "L1": l1, "L2": dict(ev.most_common()), "wait_samples": nts,
            "manifest_lock_wait": r.get("lock_wait"),
            "T1_ms": (flush / nts / vote_rate * 1000.0) if (nts and vote_rate) else None, "insert_flush_rows": flush,
            "D1": {"vote_dropped": r.get("vote_dropped_iterations"), "ranking_dropped": r.get("ranking_dropped_iterations"),
                   "vus_peak": s.get("vus_peak")},
            "votes_1561": [r.get("votes_1561_start"), r.get("votes_1561_end")],
            "reflect": {k: rl.get(k) for k in ("samples", "reflected", "unreflected", "incomplete", "first_poll",
                                                "resolution_ms")} | {"lag_request_ms": rl.get("lag_request_ms")},
            "cpu": cpu(d / "docker_stats.csv", start, end),
        })

    def med_rng(key):
        v = sorted(x[key] for x in runs if x[key] is not None)
        if not v:
            return None
        mid = v[len(v) // 2] if len(v) % 2 else (v[len(v) // 2 - 1] + v[len(v) // 2]) / 2
        return {"median": mid, "min": v[0], "max": v[-1], "spread": (v[-1] - v[0]) / mid if mid else None}

    agg = {k: med_rng(k) for k in ("W1", "W2", "W99", "vote_avg", "W3", "W4", "U1", "L1", "T1_ms", "X1")}
    out = {"stamp": str(stamp), "vote_rate": vote_rate, "fault_vote_player": mixed.get("fault_vote_player"),
           "probe_interval": mixed.get("probe_interval"), "runs": runs, "summary": agg}
    if "--json" in argv:
        print(json.dumps(out, ensure_ascii=False, indent=1, default=str))
        return 0
    print(f"스탬프: {stamp} · vote_rate {vote_rate} · fault_vote_player {mixed.get('fault_vote_player')} · probe {mixed.get('probe_interval')}")

    def f(v, nd=3):
        return "-" if v is None else (f"{v:.{nd}f}" if isinstance(v, float) else str(v))

    for x in runs:
        print(f"\nrun{x['n']} valid={x['valid']} fault={x['fault_vote_player']} votes_1561={x['votes_1561']}")
        print(f"  투표 p50 {f(x['W1'])} · p95 {f(x['W2'])} · p99 {f(x['W99'])} · avg {f(x['vote_avg'])} ms · count {x['vote_count']} · 실패율 {x['vote_failed_rate']} · status {x['vote_status']}")
        print(f"  랭킹 p50 {f(x['X1'])} · p95 {f(x['ranking_p95'])} · p99 {f(x['ranking_p99'])} ms")
        for k in ("insert", "upsert", "fk", "dup", "ranking_pgss"):
            v = x[k]
            if v:
                print(f"  pgss {k:<12} calls {v['calls']} · mean {v['mean']:.4f} · max {v['max']:.3f} · stddev {v['stddev']:.4f} · hit/call {f(v['hit_per_call'], 2)} · read {v['read']}"
                      + (f" · path {v['path']}" if 'path' in v else ""))
        print(f"  U calls = INSERT calls: {x['U_calls_eq_insert']}")
        print(f"  L1 {x['L1']} (manifest {x['manifest_lock_wait']}) · 샘플 {x['wait_samples']} · T1 {f(x['T1_ms'])} ms (flush 행 {x['insert_flush_rows']})")
        print(f"  L2 {x['L2']}")
        print(f"  D1 {x['D1']}")
        print(f"  반영 {x['reflect']}")
        print("  CPU " + " · ".join(f"{k} {v:.1f}%" for k, v in sorted(x['cpu'].items())))
    print("\n요약 (중앙값 [최소, 최대] · 편차):")
    for k, v in agg.items():
        if v:
            print(f"  {k:<8} {v['median']:.4f} [{v['min']:.4f}, {v['max']:.4f}] · 편차 {f(v['spread'] * 100 if v['spread'] is not None else None, 2)}%")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
