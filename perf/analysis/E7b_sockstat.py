#!/usr/bin/env python3
"""E7b 분석 — read ① nginx 상태 교대와 TCP TIME_WAIT (S1 · N2, 소켓 판정).

출처: perf/results/E7b/card.md "판정 지표" N2 · S1, "nginx 상태 교대 — 소켓 상태 확인" (판정 표 그대로).
측정 경로 밖의 분석 도구다 — 결과 폴더를 읽기만 하고 아무것도 쓰지 않는다 (출력은 stdout).

사용:
  python -I perf/analysis/E7b_sockstat.py <스탬프 폴더> [--sock-dir <소켓 파일 폴더>] [--timeline] [--json]
    --sock-dir 를 안 주면 스탬프 폴더에서 sockstat_*.txt 를 찾는다
    E7a 처럼 소켓 파일이 없는 폴더에도 N2 · 전환 · 4초 RPS 는 계산한다 (소켓 판정만 '판정 불가 — 수집 없음')
입력:
  manifest.json                runs[].n · started_at · ended_at (회차 경계)
  run<n>/docker_stats.csv      ts,name,cpu_perc,... — kbo-nginx 의 cpu_perc (약 3.3초 간격)
  nginx_access.log.gz          'docker logs -t kbo-nginx' 원본 (E7a_refresh_overlap.py 와 같은 형식) — 4초 구간 RPS. 없으면 건너뛴다
  sockstat_{nginx,app1,app2}.txt   E7b_sockstat_collect.sh 출력 — '<UTC %FT%TZ>' 다음 /proc/net/sockstat 원문
  sockstat_sysctl.txt          '== <컨테이너> <시각>' 다음 'ip_local_port_range a b' · 'tcp_max_tw_buckets n' ...
정의 (카드):
  고 CPU 샘플  nginx cpu_perc > 300%
  N2           회차 구간의 고 CPU 샘플 수 / nginx 샘플 수
  전환         nginx 샘플을 시각순으로 놓고 이웃 샘플의 상태(고 / 저)가 바뀐 곳. 시각 = 두 샘플의 중간
  N            nginx ip_local_port_range 의 포트 수 (b − a + 1)
  B_nginx      min(nginx tcp_max_tw_buckets, N)  — 카드 수정(smoke 관측: nginx tw 가 N 근처에서 평평, 처음 등록 2 × N)
  B_app        min(그 앱 tcp_max_tw_buckets, N)       — 앱 쪽 튜플 (앱:3000, nginx:출발 포트)
  비율         tw / 그 컨테이너의 B. 전환 창 = 전환 시각 ± 6초 (소켓 2초 · stats 약 3.3초 간격의 여유)
판정 (회차마다, 위에서부터):
  1. 소켓 수집 누락 · 회차 구간 안 공백 > 10초(앞뒤 경계 포함), 또는 N2 = 0 또는 1   → 판정 불가
  2. 전환 ≥ 2, 모든 저→고 전환 창의 최대 비율(세 곳 중) ≥ 0.9,
     모든 고→저 전환 창의 최소 비율(그 저→고에서 0.9 를 넘긴 컨테이너) < 0.9           → 지지 (어느 netns 인지 적는다)
  3. 세 곳 모두 회차 구간 tw 최대 < 0.5 × B                                          → 기각 (TIME_WAIT 포화 아님)
  4. 그 밖                                                                           → 판정 불가
  실험 판정: 세 회차가 같으면 그 판정, 갈리면 판정 불가.
"""
import gzip
import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

HIGH_CPU = 300.0
WINDOW_MS = 6000.0
GAP_MS = 10000.0
BIN_MS = 4000.0
CONTAINERS = [("nginx", "kbo-nginx"), ("app1", "kbo-app-1"), ("app2", "kbo-app-2")]

NGINX_RE = re.compile(r"^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(?:\.(\d+))?Z \S+ - (\S+) (\S+) ")
TS_RE = re.compile(r"^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(?:\.(\d+))?Z$")
TCP_RE = re.compile(r"^TCP: inuse (\d+) orphan (\d+) tw (\d+) alloc (\d+)")


def ts_ms(base, frac):
    sec = datetime.strptime(base, "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc).timestamp()
    f = float("0." + frac) if frac else 0.0
    return (sec + f) * 1000.0


def iso_ms(s):
    m = TS_RE.match(s.strip())
    if not m:
        raise ValueError(f"시각 형식이 아니다: {s}")
    return ts_ms(m.group(1), m.group(2))


def read_stats(path):
    """docker_stats.csv → kbo-nginx [(ts_ms, cpu)] 시각순."""
    out = []
    lines = path.read_text(encoding="utf-8").splitlines()
    for line in lines[1:]:
        cols = line.split(",")
        if len(cols) < 3 or cols[1] != "kbo-nginx":
            continue
        out.append((iso_ms(cols[0]), float(cols[2].rstrip("%"))))
    out.sort()
    return out


def read_sockstat(path):
    """sockstat_*.txt → ([(ts_ms, inuse, orphan, tw, alloc)], reconnect 수)."""
    samples = []
    reconnects = 0
    cur = None
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = line.strip()
        if line.startswith("# reconnect"):
            reconnects += 1
            continue
        if TS_RE.match(line):
            cur = iso_ms(line)
            continue
        m = TCP_RE.match(line)
        if m and cur is not None:
            samples.append((cur,) + tuple(int(x) for x in m.groups()))
            cur = None
    samples.sort()
    return samples, reconnects


def read_sysctl(path):
    """sockstat_sysctl.txt → {컨테이너: {키: [값...]}}."""
    out = {}
    cur = None
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = line.strip()
        if line.startswith("== "):
            cur = line.split()[1]
            out[cur] = {}
            continue
        if cur and line:
            parts = line.split()
            out[cur][parts[0]] = [int(x) for x in parts[1:]]
    return out


def read_nginx_bins(path, start, end):
    """nginx 로그 → 회차 구간 4초 구간별 요청 수 (모든 요청). 끝의 덜 찬 구간은 버린다."""
    nbins = int((end - start) // BIN_MS)
    bins = [0] * nbins
    with gzip.open(path, "rt", encoding="utf-8", errors="replace") as f:
        for line in f:
            m = NGINX_RE.match(line)
            if not m:
                continue
            t = ts_ms(m.group(1), m.group(2))
            if start <= t < start + nbins * BIN_MS:
                bins[int((t - start) // BIN_MS)] += 1
    return bins


def in_range(samples, a, b):
    return [s for s in samples if a <= s[0] <= b]


def max_gap(samples, start, end):
    ts = [start] + [s[0] for s in samples if start <= s[0] <= end] + [end]
    return max(b - a for a, b in zip(ts, ts[1:]))


def transitions(stats):
    """nginx 샘플 → [(시각, 'up'|'down')]."""
    out = []
    for (t0, c0), (t1, c1) in zip(stats, stats[1:]):
        h0, h1 = c0 > HIGH_CPU, c1 > HIGH_CPU
        if h0 != h1:
            out.append(((t0 + t1) / 2.0, "up" if h1 else "down"))
    return out


def judge_run(run, stats, socks, bounds, sock_missing):
    start, end = run["start"], run["end"]
    st = in_range(stats, start, end)
    n_high = sum(1 for _, c in st if c > HIGH_CPU)
    n2 = n_high / len(st) if st else None
    tr = transitions(st)
    res = {"n": run["n"], "nginx_samples": len(st), "high_samples": n_high, "N2": n2,
           "nginx_cpu_avg": sum(c for _, c in st) / len(st) if st else None,
           "transitions": [{"t_off_s": round((t - start) / 1000.0, 1), "dir": d} for t, d in tr],
           "containers": {}}
    gaps_bad = []
    for key, _ in CONTAINERS:
        s = socks.get(key)
        if s is None:
            res["containers"][key] = None
            continue
        rs = in_range(s, start, end)
        gap = max_gap(s, start, end)
        if gap > GAP_MS:
            gaps_bad.append(key)
        tw = [x[3] for x in rs]
        b = bounds.get(key)
        res["containers"][key] = {
            "samples": len(rs), "max_gap_s": round(gap / 1000.0, 1),
            "tw_max": max(tw) if tw else None, "tw_min": min(tw) if tw else None,
            "inuse_max": max(x[1] for x in rs) if rs else None,
            "orphan_max": max(x[2] for x in rs) if rs else None,
            "B": b, "tw_max_ratio": (max(tw) / b) if (tw and b) else None,
        }

    def window_ratios(t):
        out = {}
        for key, _ in CONTAINERS:
            s = socks.get(key)
            b = bounds.get(key)
            if not s or not b:
                continue
            w = [x[3] / b for x in s if t - WINDOW_MS <= x[0] <= t + WINDOW_MS]
            if w:
                out[key] = (min(w), max(w))
        return out

    for item, (t, d) in zip(res["transitions"], tr):
        item["window_ratio"] = {k: [round(v[0], 4), round(v[1], 4)] for k, v in window_ratios(t).items()}

    # 판정
    if sock_missing or gaps_bad or not st:
        res["verdict"] = "판정 불가"
        res["reason"] = "소켓 수집 누락" if sock_missing else (
            f"공백 > 10초: {', '.join(gaps_bad)}" if gaps_bad else "nginx 샘플 없음")
        return res
    if n2 in (0.0, 1.0):
        res["verdict"] = "판정 불가"
        res["reason"] = f"교대 없음 (N2 = {n2:g})"
        return res
    ups = [(t, d) for t, d in tr if d == "up"]
    support = len(tr) >= 2 and len(ups) >= 1
    who = set()
    if support:
        hit_by_up = []
        for t, d in tr:
            wr = window_ratios(t)
            if d == "up":
                hot = {k for k, (_, mx) in wr.items() if mx >= 0.9}
                if not hot:
                    support = False
                    break
                hit_by_up.append(hot)
                who |= hot
            else:
                prev = hit_by_up[-1] if hit_by_up else set(wr.keys())
                if not prev or not all(wr.get(k, (1.0, 1.0))[0] < 0.9 for k in prev):
                    support = False
                    break
    if support:
        res["verdict"] = "지지"
        res["reason"] = f"저→고 전환 창에서 tw ≥ 0.9 B: {', '.join(sorted(who))}"
        return res
    ratios = [c["tw_max_ratio"] for c in res["containers"].values() if c and c["tw_max_ratio"] is not None]
    if len(ratios) == len(CONTAINERS) and all(r < 0.5 for r in ratios):
        res["verdict"] = "기각"
        res["reason"] = "세 곳 모두 tw 최대 < 0.5 B (TIME_WAIT 포화 아님)"
        return res
    res["verdict"] = "판정 불가"
    res["reason"] = "지지 · 기각 조건 어느 쪽에도 맞지 않음 — 관측을 적는다"
    return res


def main(argv):
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except AttributeError:
        pass
    args = [a for a in argv if not a.startswith("--")]
    if "--sock-dir" in argv:
        args.remove(argv[argv.index("--sock-dir") + 1])
    as_json = "--json" in argv
    timeline = "--timeline" in argv
    if not args:
        print(__doc__, file=sys.stderr)
        return 2
    stamp = Path(args[0])
    sock_dir = stamp
    if "--sock-dir" in argv:
        sock_dir = Path(argv[argv.index("--sock-dir") + 1])
    manifest = json.loads((stamp / "manifest.json").read_text(encoding="utf-8"))

    socks, reconnects = {}, {}
    for key, _ in CONTAINERS:
        p = sock_dir / f"sockstat_{key}.txt"
        if p.exists():
            socks[key], reconnects[key] = read_sockstat(p)
    sock_missing = len(socks) < len(CONTAINERS) or any(not v for v in socks.values())

    bounds = {}
    sysctl = {}
    sp = sock_dir / "sockstat_sysctl.txt"
    if sp.exists():
        sysctl = read_sysctl(sp)
        nginx = sysctl.get("kbo-nginx", {})
        if "ip_local_port_range" in nginx:
            a, b = nginx["ip_local_port_range"][:2]
            n_ports = b - a + 1
            for key, cname in CONTAINERS:
                tw_b = sysctl.get(cname, {}).get("tcp_max_tw_buckets", [None])[0]
                bounds[key] = min(tw_b, n_ports) if tw_b else n_ports
    elif socks:
        sock_missing = True

    nginx_log = stamp / "nginx_access.log.gz"
    runs = []
    for r in manifest.get("runs", []):
        run = {"n": r["n"], "start": iso_ms(r["started_at"]), "end": iso_ms(r["ended_at"])}
        stats = read_stats(stamp / f"run{r['n']}" / "docker_stats.csv")
        res = judge_run(run, stats, socks, bounds, sock_missing)
        if nginx_log.exists():
            bins = read_nginx_bins(nginx_log, run["start"], run["end"])
            res["rps_4s"] = [round(c / (BIN_MS / 1000.0), 1) for c in bins]
        if timeline:
            rows = []
            nb = int((run["end"] - run["start"]) // BIN_MS)
            for i in range(nb):
                a = run["start"] + i * BIN_MS
                b = a + BIN_MS
                cpu = [c for t, c in stats if a <= t < b]
                row = {"t_off_s": i * 4,
                       "rps": res.get("rps_4s", [None] * nb)[i] if res.get("rps_4s") else None,
                       "nginx_cpu": round(sum(cpu) / len(cpu), 1) if cpu else None}
                for key, _ in CONTAINERS:
                    tw = [x[3] for x in socks.get(key, []) if a <= x[0] < b]
                    row[f"tw_{key}"] = max(tw) if tw else None
                rows.append(row)
            res["timeline"] = rows
        runs.append(res)

    verdicts = {r["verdict"] for r in runs}
    overall = runs[0]["verdict"] if len(verdicts) == 1 and runs else "판정 불가"
    out = {"stamp": str(stamp), "sock_dir": str(sock_dir), "bounds": bounds, "sysctl": sysctl,
           "reconnects": reconnects, "runs": runs, "overall": overall,
           "overall_note": "세 회차 같음" if len(verdicts) == 1 else f"회차 판정이 갈림: {[r['verdict'] for r in runs]}"}
    if as_json:
        print(json.dumps(out, ensure_ascii=False, indent=1))
        return 0
    print(f"스탬프: {stamp}  소켓: {sock_dir}")
    print(f"B: {bounds}  reconnect: {reconnects}")
    for r in runs:
        n2 = "-" if r["N2"] is None else f"{r['N2']:.3f}"
        cpu = "-" if r["nginx_cpu_avg"] is None else f"{r['nginx_cpu_avg']:.1f}"
        print(f"\nrun{r['n']}: N2 {n2} ({r['high_samples']}/{r['nginx_samples']}) · nginx CPU 평균 {cpu}% · 전환 {len(r['transitions'])}")
        for key, c in r["containers"].items():
            if c is None:
                print(f"  {key}: 수집 없음")
                continue
            ratio = "-" if c["tw_max_ratio"] is None else f"{c['tw_max_ratio']:.3f}"
            print(f"  {key}: 샘플 {c['samples']} · 최대 공백 {c['max_gap_s']}s · tw [{c['tw_min']}, {c['tw_max']}] / B {c['B']} = {ratio}"
                  f" · inuse 최대 {c['inuse_max']} · orphan 최대 {c['orphan_max']}")
        for t in r["transitions"]:
            print(f"  전환 {t['t_off_s']:>6}s {t['dir']:<4} 창 비율 {t.get('window_ratio')}")
        if "rps_4s" in r:
            v = r["rps_4s"]
            print(f"  4초 RPS: 최소 {min(v)} · 최대 {max(v)} · 구간 {len(v)}")
        print(f"  판정: {r['verdict']} — {r['reason']}")
        if timeline:
            print("  t_off  rps     nginx%  tw_nginx tw_app1 tw_app2")
            for row in r["timeline"]:
                print(f"  {row['t_off_s']:>5}  {row['rps'] if row['rps'] is not None else '-':>6}  "
                      f"{row['nginx_cpu'] if row['nginx_cpu'] is not None else '-':>6}  "
                      f"{row['tw_nginx'] if row['tw_nginx'] is not None else '-':>8} "
                      f"{row['tw_app1'] if row['tw_app1'] is not None else '-':>7} "
                      f"{row['tw_app2'] if row['tw_app2'] is not None else '-':>7}")
    print(f"\n실험 판정: {overall} ({out['overall_note']})")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
