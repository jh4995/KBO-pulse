#!/usr/bin/env python3
"""E7a 분석 — REFRESH 빈도 · 소요(F1~F3), 반영 지연 구조식(Ŵ), REFRESH 중 / 밖 요청 지연(O1 · O2).

출처: perf/results/E7a/card.md ("판정 지표" F1~F3 · O1 · O2, "가설 H(E7a 반영)" Ŵ), 브리핑 결정 2 · 3.
측정 경로 밖의 분석 도구다 — 결과 폴더를 읽기만 하고 아무것도 쓰지 않는다 (출력은 stdout).

사용:
  python -I perf/analysis/E7a_refresh_overlap.py <스탬프 폴더> [--json]
입력 (스탬프 폴더 아래):
  manifest.json              runs[].n · started_at · ended_at (회차 경계)
  run<n>/refresh_log.txt     '<app> [ranking-refresh][<id>] start=<ISO ms Z> ms=<n> result=<...>'
  nginx_access.log.gz        'docker logs -t kbo-nginx' 원본 — '<RFC3339 ns Z> <addr> - <METHOD> <URI> <PROTO>
                             upstream=<..> status=<..> response_time=<초>' (nginx/nginx.conf log_format upstream_log)
                             없으면 O1 · O2 를 건너뛴다
정의:
  F1  앱별 result 수 (회차 구간 줄)
  F2  refreshed 줄의 ms — 평균 · p95 · 최대 (두 앱 합쳐서)
  F3  두 앱 refreshed start 를 시각순으로 놓은 이웃 간격 — 평균 · 최대
  Ŵ   ΣI² / (2ΣI) + F2평균 + P/2   (I = F3 간격들, P = POLL_INTERVAL 100ms)
  O1  부하 랭킹 GET /api/vote/1561/ranking?limit=5
  O2  부하 투표 POST /api/vote/1561/<선수> (측정 선수 806 제외)
      측정 VU 조회(limit=22) · 그 밖 요청은 어디에도 넣지 않는다
  요청 구간 [t − response_time, t] (t = docker 기록 시각) 이 어느 refreshed [start, start + ms] 와 겹치면 "REFRESH 중".
  회차 경계: t 가 manifest runs[n].started_at ~ ended_at 안인 줄만.
  response_time 에 upstream 이 여럿(', ' 구분 — 재시도)이면 합을 쓰고 retried 로 센다. '-' 는 버린다(unparsed).
  백분위수: 선형 보간 (k6 · numpy 'linear' 와 같은 방식).
"""
import bisect
import gzip
import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

POLL_MS = 100.0
GAME = "1561"
PROBE_PLAYER = "806"

REFRESH_RE = re.compile(r"^(\S+) \[ranking-refresh\]\[(\S+)\] start=(\S+) ms=(\d+) result=(\w+)")
NGINX_RE = re.compile(
    r"^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(?:\.(\d+))?Z \S+ - (\S+) (\S+) \S+ "
    r"upstream=(\S+(?:, \S+)*) status=(\d+) response_time=(\S+(?:, \S+)*)\s*$"
)
RANKING_PATH = f"/api/vote/{GAME}/ranking?limit=5"
VOTE_PATH_RE = re.compile(rf"^/api/vote/{GAME}/(\d+)$")


def iso_ms(s):
    """ISO 8601 (Z, 소수 초 임의 자릿수) → epoch ms (float)."""
    m = re.match(r"^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(?:\.(\d+))?Z$", s)
    if not m:
        raise ValueError(f"시각 형식이 아니다: {s}")
    return ts_ms(m.group(1), m.group(2))


def ts_ms(base, frac):
    sec = datetime.strptime(base, "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc).timestamp()
    f = float("0." + frac) if frac else 0.0
    return (sec + f) * 1000.0


def pct(sorted_vals, p):
    """선형 보간 백분위수. 빈 목록이면 None."""
    n = len(sorted_vals)
    if n == 0:
        return None
    if n == 1:
        return sorted_vals[0]
    k = (n - 1) * p / 100.0
    lo = int(k)
    hi = min(lo + 1, n - 1)
    return sorted_vals[lo] + (sorted_vals[hi] - sorted_vals[lo]) * (k - lo)


def dist(vals):
    s = sorted(vals)
    if not s:
        return {"n": 0, "avg": None, "p50": None, "p95": None, "p99": None, "max": None}
    return {
        "n": len(s),
        "avg": sum(s) / len(s),
        "p50": pct(s, 50),
        "p95": pct(s, 95),
        "p99": pct(s, 99),
        "max": s[-1],
    }


def read_refresh(path):
    """refresh_log.txt → (F1, refreshed [(start_ms, ms)] 시각순)."""
    counts = {}
    refreshed = []
    bad = 0
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        m = REFRESH_RE.match(line.strip())
        if not m:
            if line.strip():
                bad += 1
            continue
        app, _, start, ms, result = m.groups()
        counts.setdefault(app, {}).setdefault(result, 0)
        counts[app][result] += 1
        if result == "refreshed":
            refreshed.append((iso_ms(start), float(ms)))
    refreshed.sort()
    return counts, refreshed, bad


def refresh_stats(refreshed):
    ms = [r[1] for r in refreshed]
    starts = [r[0] for r in refreshed]
    gaps = [b - a for a, b in zip(starts, starts[1:])]
    f2 = dist(ms)
    f3 = {"n": len(gaps), "avg": sum(gaps) / len(gaps) if gaps else None, "max": max(gaps) if gaps else None,
          "min": min(gaps) if gaps else None}
    w_hat = None
    if gaps and f2["avg"] is not None:
        w_hat = sum(g * g for g in gaps) / (2 * sum(gaps)) + f2["avg"] + POLL_MS / 2
    return f2, f3, w_hat


def parse_rt(s):
    parts = [p.strip() for p in s.split(",")]
    try:
        vals = [float(p) for p in parts]
    except ValueError:
        return None, len(parts) > 1
    return sum(vals) * 1000.0, len(parts) > 1


def classify(method, uri):
    if method == "GET" and uri == RANKING_PATH:
        return "O1"
    if method == "POST":
        m = VOTE_PATH_RE.match(uri)
        if m and m.group(1) != PROBE_PLAYER:
            return "O2"
    return None


def overlaps(intervals, starts, a, b):
    """[a, b] 가 intervals(시각순 (start, end)) 중 하나와 겹치는가. starts = 시작 목록."""
    i = bisect.bisect_right(starts, b)
    # start ≤ b 인 구간들 중 끝이 a 이상인 것이 있는가 — REFRESH 는 서로 거의 겹치지 않아 뒤에서 몇 개만 본다
    j = i - 1
    while j >= 0:
        s, e = intervals[j]
        if e >= a:
            return True
        if e < a - 60000:  # 1분보다 앞의 구간은 볼 필요 없다 (REFRESH 는 수백 ms)
            break
        j -= 1
    return False


def main(argv):
    if len(argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")  # Windows 콘솔 기본(cp949)에서도 같은 출력
    root = Path(argv[1])
    as_json = "--json" in argv[2:]
    manifest = json.loads((root / "manifest.json").read_text(encoding="utf-8"))
    runs = manifest.get("runs") or []
    out = {"stamp": str(root), "test": manifest.get("test"), "smoke": manifest.get("smoke"),
           "app_env": manifest.get("app_env"), "runs": []}

    run_info = []
    for r in runs:
        n = r["n"]
        rs, re_ = iso_ms(r["started_at"]), iso_ms(r["ended_at"])
        rl = root / f"run{n}" / "refresh_log.txt"
        info = {"n": n, "started_at": r["started_at"], "ended_at": r["ended_at"], "window_s": (re_ - rs) / 1000.0}
        if rl.exists():
            counts, refreshed, bad = read_refresh(rl)
            f2, f3, w_hat = refresh_stats(refreshed)
            info.update({"refresh_log": True, "F1": counts, "F1_unparsed_lines": bad, "F2_ms": f2,
                         "F3_gap_ms": f3, "W_hat_ms": w_hat})
        else:
            refreshed = []
            info.update({"refresh_log": False})
        intervals = [(s, s + ms) for s, ms in refreshed]
        run_info.append((n, rs, re_, intervals, [iv[0] for iv in intervals], info))

    log = root / "nginx_access.log.gz"
    if log.exists():
        acc = {n: {"O1": {"in": [], "out": []}, "O2": {"in": [], "out": []}, "status": {}, "retried": 0,
                   "unparsed_rt": 0} for n, *_ in run_info}
        unmatched = 0
        with gzip.open(log, "rt", encoding="utf-8", errors="replace") as f:
            for line in f:
                m = NGINX_RE.match(line.rstrip("\r\n"))
                if not m:
                    unmatched += 1
                    continue
                base, frac, method, uri, _up, status, rt_s = m.groups()
                kind = classify(method, uri)
                if kind is None:
                    continue
                t = ts_ms(base, frac)
                for n, rs, re_, intervals, starts, _ in run_info:
                    if rs <= t <= re_:
                        a = acc[n]
                        key = f"{kind}:{status}"
                        a["status"][key] = a["status"].get(key, 0) + 1
                        rt, retried = parse_rt(rt_s)
                        if retried:
                            a["retried"] += 1
                        if rt is None:
                            a["unparsed_rt"] += 1
                            break
                        side = "in" if overlaps(intervals, starts, t - rt, t) else "out"
                        a[kind][side].append(rt)
                        break
        out["nginx_unmatched_lines"] = unmatched
        for n, *_rest, info in run_info:
            a = acc[n]
            info["O1"] = {"in_refresh": dist(a["O1"]["in"]), "outside": dist(a["O1"]["out"])}
            info["O2"] = {"in_refresh": dist(a["O2"]["in"]), "outside": dist(a["O2"]["out"])}
            info["nginx_status"] = a["status"]
            info["nginx_retried"] = a["retried"]
            info["nginx_unparsed_rt"] = a["unparsed_rt"]
    else:
        out["nginx_log"] = "없음 — O1 · O2 건너뜀"

    out["runs"] = [ri[-1] for ri in run_info]
    if as_json:
        print(json.dumps(out, ensure_ascii=False, indent=2))
    else:
        print_text(out)
    return 0


def fmt(v, d=1):
    return "-" if v is None else f"{v:,.{d}f}"


def print_text(out):
    print(f"# {out['stamp']}  test={out['test']} smoke={out['smoke']} app_env={out['app_env']}")
    if "nginx_unmatched_lines" in out:
        print(f"nginx 형식 불일치 줄: {out['nginx_unmatched_lines']}")
    else:
        print(out.get("nginx_log", ""))
    for r in out["runs"]:
        print(f"\n## run{r['n']}  {r['started_at']} ~ {r['ended_at']} ({r['window_s']:.1f}s)")
        if not r.get("refresh_log"):
            print("refresh_log.txt 없음")
        else:
            print(f"F1 {json.dumps(r['F1'], ensure_ascii=False)}  (형식 불일치 {r['F1_unparsed_lines']})")
            f2, f3 = r["F2_ms"], r["F3_gap_ms"]
            print(f"F2 refreshed n={f2['n']} 평균 {fmt(f2['avg'])} · p95 {fmt(f2['p95'])} · 최대 {fmt(f2['max'], 0)} ms")
            print(f"F3 간격 n={f3['n']} 평균 {fmt(f3['avg'])} · 최소 {fmt(f3['min'], 0)} · 최대 {fmt(f3['max'], 0)} ms")
            print(f"Ŵ {fmt(r['W_hat_ms'])} ms")
        for k in ("O1", "O2"):
            if k not in r:
                continue
            for side, label in (("in_refresh", "REFRESH 중"), ("outside", "밖")):
                d = r[k][side]
                print(f"{k} {label:8s} n={d['n']:>7,}  p50 {fmt(d['p50'])} · p95 {fmt(d['p95'])} · p99 {fmt(d['p99'])} · "
                      f"최대 {fmt(d['max'])} ms")
        if "nginx_status" in r:
            print(f"status {json.dumps(r['nginx_status'])} · retried {r['nginx_retried']} · rt 해석 실패 {r['nginx_unparsed_rt']}")


if __name__ == "__main__":
    sys.exit(main(sys.argv))
