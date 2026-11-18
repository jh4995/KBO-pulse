# E7b 결과 — 사전 집계: 집계 테이블 + 트리거 (read + mixed 분산 + mixed 집중)

판정에 쓴 결과 폴더:
- read ①: `perf/results/E7b/20261118T090310Z/` (재측정 — 1차 `20261118T085006Z` 는 편차 초과로 무효, 아래 "무효 실행")
- mixed ② 분산: `perf/results/E7b/20261118T091139Z/` (한 번에 유효)
- mixed ③ 집중 (`FAULT_VOTE_PLAYER=244`): `perf/results/E7b/20261118T092233Z/` (한 번에 유효)
- 기준: E4 read `perf/results/E4/20261118T032258Z/` · mixed `perf/results/E4/20261118T033155Z/`, E7a read `perf/results/E7a/20261118T073707Z/` · mixed `perf/results/E7a/20261118T074527Z/`
- smoke (판정에 쓰지 않음): read `perf/results/_smoke/E7b/20261118T083433Z/` (400 VU · 30s) · mixed 분산 `20261118T083851Z` · 집중 `20261118T084257Z`

실행 조건:
- 커밋 `84a9a03`, `git.dirty = false` (네 실행 모두)
- 카드 sha256 `fda1f174…c8af` (= 커밋 `2fc7865` 의 card.md — 소켓 상한 정정 반영본, 아래 "계획 변경")
- 적용물 sha256: `sql/experiments/E4.sql` `5c93af47…bf07` · `sql/experiments/E7b.sql` `35f1f083…c20c` · `env/E7b.env` `6934199f…09e3`
- `RANKING_SOURCE=agg` · `REDIS_ENABLED=false` · k6 v2.3.0 · mixed `PROBE_INTERVAL` 기본 1s (E4 와 같음)
- 분석 스크립트 (커밋 `84a9a03`):
  - `perf/analysis/E7b_sockstat_collect.sh` sha256 `f8eeeae8…68f8` — read 동안 nginx · app-1 · app-2 의 `/proc/net/sockstat` 2초 수집
  - `perf/analysis/E7b_sockstat.py` sha256 `b0cde739…30dd` — N2 · 전환 · 4초 RPS · 소켓 판정
  - `perf/analysis/E7b_write.py` sha256 `368873ed…18ec` — mixed W · U · L · T1 · D1 (E7a mixed 에 돌려 E7a notes 값과 같음을 확인했다)
- read 두 실행은 run_experiment 직후 카드의 고정 명령으로 nginx 로그를 저장했고(`nginx_access.log.gz`), 소켓 파일 4개(`sockstat_{nginx,app1,app2,sysctl}.txt`)를 스탬프 폴더로 옮겼다

E4 와의 간격: read 약 5시간 41분 (03:22Z → 09:03Z), mixed 약 5시간 40분 (03:31Z → 09:11Z). E7a 와의 간격: 약 1시간 26분.

## 결과 표

- 편차 = (최대 − 최소) / 중앙값. 변화 = (E7b − 기준) / 기준 (중앙값)
- 칸 출처는 각 폴더의 `run<n>/` 파일이다

### read ① — `20261118T090310Z` (400 VU closed · 2분 × 3 · 워밍업 30초)

| 지표 | run1 | run2 | run3 | 중앙값 | 편차 | E4 중앙값 [범위] · 변화 | E7a 중앙값 [범위] · 변화 | 출처 |
|---|---|---|---|---|---|---|---|---|
| R1 랭킹 RPS | 1,640.23 | 1,555.76 | 1,601.31 | **1,601.31** | **5.28%** | 70.36 [68.67, 70.56] · **+2,176% (×22.8)** 안 겹침 | 1,615.48 [1,550.92, 1,674.78] · **−0.88%** 겹침 | `k6_summary.json` `http_reqs.rate` |
| R2 랭킹 평균 ms | 239.52 | 252.46 | 245.29 | **245.29** | **5.28%** | 5,477.1 [5,460.7, 5,607.6] · **−95.52%** 안 겹침 | 243.14 [234.49, 253.26] · **+0.88%** 겹침 | 〃 `avg` |
| R3 랭킹 p50 ms | 262.26 | 272.38 | 268.31 | **268.31** | **3.77%** | 5,387.9 · −95.02% 안 겹침 | 239.70 [232.86, 243.69] · +11.94% 안 겹침 | 〃 `med` |
| p95 / p99 ms (기록) | 453.5 / 547.2 | 482.4 / 586.7 | 476.0 / 562.2 | 476.0 / 562.2 | 6.09 / 7.03% | 7,298.3 / 7,618.0 | 442.7 / 553.2 | 〃 |
| 실패율 · `conn_failed.count` | 0 · 0 | 0 · 0 | 0 · 0 | 0 | — | 0 · 0 | 0 · 0 | 〃 |
| 요청 수 | 197,027 | 186,937 | 192,405 | 192,405 | — | 8,827 | 194,141 | 〃 `http_reqs.count` |
| `stagger_ms` · `conn_error_sleep_ms` | 10 · 100 | 10 · 100 | 10 · 100 | — | — | 같음 | 같음 | 〃 (수동 확인) |
| M4 postgres CPU 평균 | 113.8% | 113.7% | 114.5% | **113.8%** | — | 196.9% | 125.1% | `docker_stats.csv` (36샘플) |
| A1 app-1 / app-2 CPU 평균 | 72.0 / 77.1% | 73.6 / 78.1% | 73.4 / 78.8% | 73.4 / 78.1% | — | 6.9 / 6.6% | 74.6 / 74.5% | 〃 |
| N1 nginx CPU 평균 | 328.4% | 317.5% | 330.8% | 328.4% | — | 3.0% | 335.3% | 〃 |
| N2 nginx 고 CPU(> 300%) 샘플 비율 | 0.667 (24/36) | 0.611 (22/36) | 0.639 (23/36) | 0.639 | — | 0 | 0.722 / 0.694 / 0.667 (다시 계산) | 〃 · `E7b_sockstat.py` |
| P1 active client backend 평균 (최대) | 1.50 (7) | 1.52 (7) | 1.28 (6) | 1.50 | — | 37.2 (40) | 1.84 (10) | `wait_events.csv` |
| C1 랭킹 mean_exec ms | 0.1629 | 0.1763 | 0.1673 | 0.1673 | — | 520.4 (live) | 0.2161 (MV) | `pgss.csv` `FROM ranking_agg a` 행 |
| B1 랭킹 hit/call · read | 11.00 · 0 | 11.00 · 0 | 11.00 · 0 | 11.00 | — | 188.3 | 11.00 | 〃 |
| 랭킹 버퍼 적중률 | 1.0 | 1.0 | 1.0 | 1.0 | — | 1.0 | 1.0 | 〃 |
| C2 요청당 DB CPU-ms | 0.694 | 0.731 | 0.715 | 0.715 | — | 27.98 | 0.771 (REFRESH 몫 포함) | M4 × 10 / R1 |
| 랭킹 calls vs 요청 수 | 197,027 = 197,027 | 186,937 = 186,937 | 192,405 = 192,405 | 차이 0.000% | — | — | — | `pgss.csv` · `k6_summary.json` |

nginx 기준 앱별 요청 수 · p50 (upstream 응답 시간, `nginx_access.log.gz`, 회차 구간):

| 회차 | 172.19.0.4 n · p50 | 172.19.0.5 n · p50 |
|---|---|---|
| run1 | 98,513 · 323ms | 98,514 · 80ms |
| run2 | 93,468 · 355ms | 93,469 · 84ms |
| run3 | 96,202 · 355ms | 96,203 · 66ms |

### EXPLAIN (측정 뒤 무부하 1회, `explain.txt`)

- `Seq Scan on ranking_agg a` (Filter game_id = 1561, Rows Removed by Filter 96, Buffers shared hit=1) → Hash Join players(hit 10) → top-N heapsort
- 전체 Buffers shared hit=14, Execution Time 0.212ms. `on votes` 없음
- E4: `Parallel Index Only Scan` 20만 행 집계 · E7a: `Seq Scan on ranking_mv` 같은 모양 (hit 14)

### nginx 소켓 상태 (S1) — read ①, `sockstat_*.txt` · `E7b_sockstat.py`

- sysctl (세 컨테이너 같음, `sockstat_sysctl.txt`): `ip_local_port_range` 32768–60999 (N = 28,232) · `tcp_max_tw_buckets` 65,536 · `tcp_fin_timeout` 60 · `tcp_tw_reuse` 2 → B_nginx = B_app = 28,232
- 수집: 회차 구간 안 최대 공백 2–3초. 준비 중 컨테이너 재생성 · 재시작 때문에 reconnect nginx 3 · 앱 5 회 (모두 회차 구간 밖)

| 회차 | nginx tw [최소, 최대] / B | app-1 tw 최대 / B | app-2 tw 최대 / B | nginx inuse 최대 · orphan 최대 | 전환 | 판정 |
|---|---|---|---|---|---|---|
| run1 | [26,310, 29,195] / 0.93–1.03 | 6,408 / 0.23 | 10,643 / 0.38 | 803 · 99 | 4 | 판정 불가 |
| run2 | [26,175, 29,603] / 0.93–1.05 | 7,456 / 0.26 | 7,147 / 0.25 | 802 · 101 | 6 | 판정 불가 |
| run3 | [26,590, 30,106] / 0.94–1.07 | 8,426 / 0.30 | 6,494 / 0.23 | 803 · 83 | 6 | 판정 불가 |

상태별 (4초 구간, nginx CPU > 300% = 고 / < 150% = 저):

| 회차 | 고 CPU 구간 수 · 평균 RPS · nginx tw | 저 CPU 구간 수 · 평균 RPS · nginx tw |
|---|---|---|
| run1 | 19 · 1,436 · 28,682–29,195 | 7 · 2,046 · 26,448–28,317 |
| run2 | 18 · 1,381 · 28,837–29,603 | 7 · 1,820 · 26,433–29,110 |
| run3 | 20 · 1,482 · 29,251–30,106 | 6 · 1,894 · 26,750–28,929 |

run1 계열 (4초, `--timeline`): 0–24초 nginx 412–484% · 1,218–1,401 RPS · tw 28,852–29,000 → 28–40초 73–203% · 1,822–2,082 RPS · tw 28,938 → 26,631 로 하강 → 44초 298% · tw 29,011 로 복귀 → 48–60초 351–392% · 1,603–1,748 RPS

### mixed ② 분산 — `20261118T091139Z` (투표 200/s + 랭킹 30/s + 측정 VU(1s) · 2분 × 3 · 회차마다 리셋 → DDL → 재생성)

| 지표 | run1 | run2 | run3 | 중앙값 [범위] | 편차 | E7a mixed 중앙값 [범위] · 변화 | E4 mixed 중앙값 [범위] · 변화 | 출처 |
|---|---|---|---|---|---|---|---|---|
| W1 투표 p50 ms | 3.167 | 3.166 | 3.199 | **3.167** [3.166, 3.199] | **1.06%** | 2.835 [2.831, 2.895] · **+11.7%** 안 겹침 | 3.238 [3.217, 3.351] · −2.2% 안 겹침 | `k6_summary.json` `vote.med` |
| W2 투표 p95 ms | 4.442 | 4.608 | 4.298 | **4.442** [4.298, 4.608] | 6.97% | 4.076 [4.053, 4.105] · +9.0% 안 겹침 | 8.357 [6.145, 12.887] · −46.8% | 〃 `p(95)` |
| W99 투표 p99 ms | 8.315 | 7.575 | 6.121 | 7.575 | 28.96% | 5.303 · +42.9% 안 겹침 | 141.7 · −94.7% | 〃 `p(99)` |
| 투표 평균 ms | 3.588 | 3.368 | 3.345 | 3.368 | 7.23% | 3.080 | 7.981 | 〃 `avg` |
| W3 투표 INSERT mean_exec ms | 0.1887 | 0.1805 | 0.1854 | **0.1854** [0.1805, 0.1887] | 4.43% | 0.1271 [0.1242, 0.1295] · **+45.9%** 안 겹침 | 0.2453 [0.2379, 0.3528] · −24.4% | `pgss.csv` INSERT INTO votes (toplevel t) |
| W4 INSERT hit/call | 37.43 | 37.07 | 37.00 | 37.07 | 1.17% | 30.53 · +21.4% | 32.79 · +13.1% | 〃 |
| INSERT max ms | 62.65 | 9.39 | 19.35 | — | — | 6.34 / 7.92 / 9.51 | 107.0 / 209.9 / 178.7 | 〃 |
| U1 upsert mean ms (calls) | 0.02321 (24,121) | 0.02314 (24,121) | 0.02337 (24,122) | **0.02321** | 0.98% | — | — | `pgss.csv` INSERT INTO ranking_agg (toplevel f) |
| U2 upsert max / stddev ms | 1.167 / 0.0158 | 0.735 / 0.0098 | 0.784 / 0.0119 | — | — | — | — | 〃 |
| upsert calls = INSERT calls | 예 | 예 | 예 | — | — | — | — | 〃 |
| FK players KEY SHARE max ms | 51.12 | 1.885 | 0.207 | — | — | — | — | 〃 (run1 INSERT max 62.65 의 대부분) |
| L1 Lock:transactionid + tuple | 0 | 0 | 0 | 0 | — | 0 | 0 | `wait_events.csv` · manifest `lock_wait` (116샘플) |
| L2 INSERT 세션 대기 | WALSync 12 · IO:WALWrite 2 | WALSync 9 · LWLock:WALWrite 1 | WALSync 20 | — | — | WALSync 12/7/6 · LWLock:WALWrite 0/0/5 | LWLock:WALWrite 27/14/32 · WALSync 17/14/20 | 〃 |
| T1 커밋 flush 체류 추정 ms | 0.517 | 0.431 | 0.862 | 0.517 | — | 0.470 | 1.90 | 〃 (리틀의 법칙, 카드 정의) |
| X1 혼합 랭킹 p50 ms | 2.128 | 2.181 | 2.145 | **2.145** | **2.45%** | 2.079 · +3.2% | 18.14 · −88.2% | `k6_summary.json` `ranking.med` |
| 랭킹 p95 / p99 ms | 3.379 / 6.339 | 3.681 / 5.466 | 3.262 / 4.827 | — | — | — | — | 〃 |
| 랭킹 mixed mean_exec · hit/call | 0.0780 · 11.02 | 0.0780 · 11.01 | 0.0759 · 11.01 | — | — | — | — | `pgss.csv` |
| D1 dropped 투표 / 랭킹 · vus_peak | 0 / 0 · 3 | 0 / 0 · 4 | 0 / 0 · 4 | — | — | 0 / 0 · 2–12 | 0 / 0 · 51–65 | manifest `runs[]` · `k6_summary.json` |
| vote_status · fail_codes | 201 × 24,001 · {} | 201 × 24,001 · {} | 201 × 24,001 · {} | — | — | — | — | `k6_summary.json` |
| postgres CPU 평균 | 14.3% | 15.0% | 14.7% | 14.7% | — | 18.9% | 106.2% | `docker_stats.csv` |
| 1561 투표 수 시작 → 끝 | 200,000 → 224,121 | 200,000 → 224,121 | 200,000 → 224,122 | — | — | — | — | manifest `runs[]` |

### mixed ③ 집중 (244) — `20261118T092233Z`

| 지표 | run1 | run2 | run3 | 중앙값 [범위] | 편차 | ② 중앙값 [범위] · 변화 | 출처 |
|---|---|---|---|---|---|---|---|
| W1 투표 p50 ms | 3.202 | 3.210 | 2.957 | 3.202 [2.957, 3.210] | 7.88% (기록) | 3.167 · +1.1% 겹침 | `k6_summary.json` |
| W2 투표 p95 ms | 4.362 | 4.426 | 4.313 | 4.362 | 2.58% | 4.442 · −1.8% 겹침 | 〃 |
| W99 투표 p99 ms | 7.075 | 6.676 | 11.437 | 7.075 | 67.29% | 7.575 · −6.6% 겹침 | 〃 |
| 투표 평균 ms | 3.467 | 3.397 | 3.573 | 3.467 | 5.05% | 3.368 | 〃 |
| W3 INSERT mean_exec ms | 0.2108 | 0.2307 | 0.2984 | 0.2307 [0.2108, 0.2984] | 37.98% | 0.1854 · +24.4% 안 겹침 | `pgss.csv` |
| W4 INSERT hit/call | 37.13 | 37.00 | 37.54 | 37.13 | 1.45% | 37.07 | 〃 |
| INSERT max ms | 50.42 | 86.30 | 132.43 | — | — | 62.65 / 9.39 / 19.35 | 〃 |
| **U1 upsert mean ms** (calls) | 0.04856 (24,120) | 0.06987 (24,121) | 0.12944 (24,122) | **0.06987** [0.04856, 0.12944] | 115.8% | 0.02321 [0.02314, 0.02337] · **+201.0%** 안 겹침 | 〃 |
| U2 upsert max / stddev ms | 47.58 / 0.720 | 86.00 / 1.387 | 116.66 / 2.070 | — | — | 1.167 / 0.0158 등 | 〃 |
| upsert calls = INSERT calls | 예 | 예 | 예 | — | — | — | 〃 |
| U1 초과 합 (calls × (U1 − ② U1)) | 0.61초 | 1.13초 | 2.56초 | — | — | — | 계산 |
| L1 Lock:transactionid + tuple | 0 | 0 | 0 | 0 | — | 0 | `wait_events.csv` · manifest `lock_wait` (116샘플) |
| L2 INSERT 세션 대기 | WALSync 12 · IO:WALWrite 1 | WALSync 11 · IO:WALWrite 2 | WALSync 11 · IO:WALWrite 2 | — | — | — | 〃 (`LWLock:BufferContent` · `MultiXact*` 0) |
| T1 ms | 0.517 | 0.474 | 0.474 | 0.474 | — | 0.517 | 〃 |
| X1 랭킹 p50 ms | 2.167 | 2.156 | 2.101 | 2.156 | **3.06%** | 2.145 · +0.5% | `k6_summary.json` |
| D1 dropped 투표 / 랭킹 · vus_peak | 0 / 0 · **20** | 0 / 0 · **15** | 0 / 0 · **27** | — | — | 0 / 0 · 3 / 4 / 4 | manifest · `k6_summary.json` |
| vote_status · fail_codes | 201 × 24,000 · {} | 201 × 24,001 · {} | 201 × 24,001 · {} | — | — | — | `k6_summary.json` |
| postgres CPU 평균 | 14.8% | 15.1% | 15.5% | 15.1% | — | 14.7% | `docker_stats.csv` (run3 한 샘플 45.8%, 이상치 6) |
| `fault_vote_player` | 244 | 244 | 244 | — | — | null | k6 `config` · manifest `params.mixed` |

### 반영 (F) — ② · ③

| 실행 | samples · reflected · unreflected · first_poll | `lag_request_ms` 평균 / 최대 (회차별) | 출처 |
|---|---|---|---|
| ② | 120 · 120 · 0 · 120 (×3, incomplete 0/0/1) | 0.042 / 1 · 0.033 / 1 · 0 / 0 | `k6_summary.json` `reflect_lag` |
| ③ | 120 · 120 · 0 · 120 (×3, incomplete 0/0/1) | 0.008 / 1 · 0.017 / 1 · 0.025 / 1 | 〃 |
| E4 (나란히) | 120 · 120 · 0 · 120 | 0–0.042 / ≤ 1 | E4 `k6_summary.json` |
| E7a (나란히) | 32 · 32 · 0 · 0 | 1,512.7–1,578.8 / 2,973–3,082 | E7a `k6_summary.json` |

### 동등성 · 상태 기록 (kbo_db 읽기 전용 — 결과 폴더 밖, 메인 세션 psql)

조회 SQL (네 번 모두 같다):

```sql
-- #1 집계 경로 랭킹 분포 (getRankingFromAgg SQL, 1561, limit 22)
SELECT vote_count, COUNT(*) AS players FROM (
  SELECT p.player_id, p.name, p.team_short, a.vote_count
  FROM ranking_agg a JOIN players p ON a.player_id = p.player_id
  WHERE a.game_id = 1561 ORDER BY vote_count DESC LIMIT 22) t
GROUP BY vote_count ORDER BY vote_count DESC;

-- #2~#4 양방향 EXCEPT + 합계 + 244 행
SELECT 'agg_minus_live', COUNT(*) FROM (SELECT game_id, player_id, vote_count FROM ranking_agg
  EXCEPT SELECT game_id, player_id, COUNT(*) FROM votes GROUP BY 1,2) a
UNION ALL SELECT 'live_minus_agg', COUNT(*) FROM (SELECT game_id, player_id, COUNT(*) FROM votes GROUP BY 1,2
  EXCEPT SELECT game_id, player_id, vote_count FROM ranking_agg) b
UNION ALL SELECT 'agg_rows', COUNT(*) FROM ranking_agg
UNION ALL SELECT 'agg_1561_sum', SUM(vote_count) FROM ranking_agg WHERE game_id = 1561
UNION ALL SELECT 'votes_1561', COUNT(*) FROM votes WHERE game_id = 1561
UNION ALL SELECT 'agg_244', vote_count FROM ranking_agg WHERE game_id = 1561 AND player_id = 244
UNION ALL SELECT 'votes_244', COUNT(*) FROM votes WHERE game_id = 1561 AND player_id = 244;
```

| # | 시점 | 결과 | 기대 |
|---|---|---|---|
| 1 · 2 | read ① 1차 뒤 `08:58:29Z` · 재측정 뒤 `09:11:33Z` (두 번 같음) | 분포 9092: 13 / 9091: 2 / 9090: 2 / 9089: 2 / 9088: 3 · agg_minus_live 0 / live_minus_agg 0 / agg_rows 118 / 1561 합 200,000 / 244 = 9,092 | 같음 |
| 3 | ② 3회차 부하 끝(09:22:08.7Z) 직후, ③ 리셋 전 | agg_minus_live 0 / live_minus_agg 0 / agg_rows 118 / agg_1561_sum 224,122 = votes_1561 224,122 / 244 = 10,235 = votes 10,235 | 같음 (`runs[2].votes_1561_end` 224,122) |
| 4 | ③ 3회차 부하 끝(09:33:04.7Z) 직후 | agg_minus_live 0 / live_minus_agg 0 / agg_rows 118 / agg_1561_sum 224,122 = votes_1561 224,122 / 244 = **33,093** = votes 33,093 (= 9,092 + 24,001) | 같음 (`runs[2].votes_1561_end` 224,122) |

- `\d ranking_agg`: game_id integer · player_id integer · vote_count bigint (모두 not null), `"ranking_agg_pkey" PRIMARY KEY, btree (game_id, player_id)`
- 트리거: `trg_votes_ranking_agg` (tgenabled O) — `CREATE TRIGGER trg_votes_ranking_agg AFTER INSERT ON public.votes FOR EACH ROW EXECUTE FUNCTION ranking_agg_on_vote_insert()`
- 크기: 힙 8,192 B · PK 16,384 B · relpages 1 (#2 · #3 · #4 모두 같음)

| 시점 | n_live_tup | n_dead_tup | n_tup_ins | n_tup_upd | n_tup_hot_upd | autovacuum (마지막 · 횟수) | 마지막 autoanalyze |
|---|---|---|---|---|---|---|---|
| #2 (read 뒤) | 118 | 0 | 118 | 0 | 0 | 없음 · 0 | 08:51:15Z (1차) |
| #3 (② 뒤) | 118 | 114 | 118 | 24,122 | 24,122 | 09:20:50Z · 1 | 09:21:50Z |
| #4 (③ 뒤) | 118 | 92 | 118 | 24,122 | 24,122 | 09:32:46Z · 2 | 09:32:46Z |

- 갱신은 전부 HOT 이었다 (n_tup_upd = n_tup_hot_upd). 3회차 리셋 뒤의 누적이다

WAL (오케 결정 2 — `pg_stat_statements`, **마지막 회차만 · E7b 절대값만**, 비교 대상 없음):

| 실행 | 행 | calls | wal_records | wal_fpi | wal_bytes | bytes/call |
|---|---|---|---|---|---|---|
| ② | 투표 INSERT (toplevel t, 하위 포함) | 24,122 | 267,635 | 264 | 19,271,598 | 798.9 |
| ② | 트리거 upsert (f) | 24,122 | 48,668 | 1 | 3,119,709 | 129.3 |
| ② | FK users / players / games KEY SHARE (f) | 24,122 각 | 24,122 / 24,122 / 24,234 | 156 / 8 / 1 | 2,580,696 / 1,354,316 / 1,317,025 | 107.0 / 56.1 / 54.6 |
| ③ | 투표 INSERT (t) | 24,122 | 267,704 | 176 | 18,707,365 | 775.5 |
| ③ | 트리거 upsert (f) | 24,122 | 48,659 | 1 | 3,086,044 | 127.9 |
| ③ | FK users / players / games (f) | 24,122 각 | 24,122 / 24,163 / 24,405 | 156 / 2 / 1 | 2,580,696 / 1,318,980 / 1,330,779 | 107.0 / 54.7 / 55.2 |

- 투표 INSERT 행(toplevel t)은 하위 트리거 · FK 의 WAL 을 포함한다. upsert 는 투표 1건 WAL 의 약 16% (129 / 799 B)

### 표 3 E7b 행

| 확인 수치 | 값 (회차 중앙값) | 출처 |
|---|---|---|
| 랭킹 RPS · p50 / p95 (read) | 1,601.3 · 268.3 / 476.0ms (평균 245.3ms). E4 70.36 · 5,387.9 / 7,298.3ms · E7a 1,615.5 · 239.7 / 442.7ms | read `k6_summary.json` |
| 투표 p50 / p95 / p99 (분산 ②) | 3.167 / 4.442 / 7.575ms. E4 3.238 / 8.357 / 141.7 · E7a 2.835 / 4.076 / 5.303 | ② `k6_summary.json` |
| 투표 p50 / p95 / p99 (집중 ③) | 3.202 / 4.362 / 7.075ms (② 와 범위 겹침) | ③ `k6_summary.json` |
| 락 대기 (세 지표) | L1 행 잠금 샘플 ② 0 · ③ 0 (세 회차 모두, 116샘플/회차). U1 upsert mean ② 0.0232 → ③ 0.0699ms (+201%), U2 max ② 0.7–1.2 → ③ 47.6–116.7ms. 투표 p95 / p99 는 ② · ③ 범위 겹침 | `wait_events.csv` · `pgss.csv` · `k6_summary.json` |
| 반영 지연 | **즉시** — 120/120 첫 조회 반영, `lag_request_ms` 평균 0–0.042 · 최대 ≤ 1ms (② · ③) | mixed `k6_summary.json` |
| 집계 테이블 크기 | 118행 · 힙 1페이지(8,192 B) · PK 16,384 B — 회차당 24,122 갱신 뒤에도 1페이지 (전부 HOT) | 동등성 #2–#4 |

## 유효성

| 조건 | read ① `090310Z` | ② | ③ | 근거 |
|---|---|---|---|---|
| `base = E4` · `pg_conf = base` · `git.dirty = false` · `card.checked = true` · card sha256 = 커밋본 | PASS | PASS | PASS | `manifest.json` |
| applies 순서 · sha256 = 카드 | PASS | PASS | PASS | 〃 `applies` |
| `app_env = {agg, ""}` | PASS | PASS | PASS | 〃 |
| `show` · `nondefault_settings` = E4 `032258Z` | PASS | PASS | PASS | dict 비교 결과 같음 |
| pending_restart 0 · file_settings_error 0 | PASS | PASS | PASS | 〃 |
| votes 인덱스 5개 = E4 | PASS (최상위 + 세 회차, `idx_votes_game_player` 7,004,160 B) | PASS (회차마다 5개) | PASS (회차마다 5개) | 〃 |
| 회차마다 `refresh_log.txt` 없음 | PASS | PASS | PASS | 폴더 목록 |
| `ranking_agg` · 트리거 존재 | PASS | PASS | PASS | explain `Seq Scan on ranking_agg`, pgss upsert 행, `\d` · `pg_trigger` (동등성) |
| 자원 제한 = E4 · REDIS false ×2 · flushall OK · k6 v2.3.0 | PASS | PASS | PASS | 〃 |
| `running_containers` kbo-* 만 · `monitoring_stopped` [prometheus, grafana] | PASS | PASS | PASS | 〃 |
| `runs[].valid = true` ×3 | PASS | PASS | PASS | 〃 `runs[]` |
| read: `votes_1561_after_reset = 200000` · postmaster 3회 같음 | PASS | — | — | 〃 |
| read: stagger 10 · sleep 100 (수동) · conn_failed 기록 | PASS (0 ×3) | — | — | `run<n>/k6_summary.json` |
| read: 편차 ≤ 10% (RPS · p50 · 평균) | PASS (5.28 · 3.77 · 5.28%) | — | — | 결과 표 |
| mixed: `votes_1561_start = 200000` · vote_failed ≤ 0.01 · ranking dropped 0 | — | PASS | PASS | `runs[]` |
| ②: vote dropped 0 · `params.mixed` = E4 mixed 완전히 같음 | — | PASS | — | `params.mixed` 비교 차이 없음 |
| ③: `params.mixed` = ② 이고 `fault_vote_player` 만 244 | — | — | PASS | 차이 키 하나 (null → 244) |
| 편차 ≤ 10% — ②: 투표 · 랭킹 p50 / ③: 랭킹 p50 | — | PASS (1.06 · 2.45%) | PASS (3.06%, 투표 p50 7.88% 기록) | 결과 표 |
| H 전제 (read): explain `ranking_agg` · `on votes` 없음 · 랭킹 행 1 · calls = count · live / MV 행 없음 | PASS | — | — | `explain.txt` · `pgss.csv` |
| H 전제 (mixed): upsert calls = INSERT calls | — | PASS | PASS | `pgss.csv` |
| 다른 부하 없음 | PASS | PASS | PASS | wait_events backend 종류는 launcher · bgwriter · checkpointer · walwriter · client 만 |
| 소켓 수집 (수동): 공백 ≤ 10초 | PASS (최대 3초) | — | — | `sockstat_*.txt` |

**read ① (재측정) · ② · ③ 모두 유효.**

### 무효 실행

- **read ① 1차 `perf/results/E7b/20261118T085006Z/`** — 회차 편차 RPS 13.27% · 평균 11.77% · p50 16.62% (문턱 10%) → 무효. 그 밖의 조건은 모두 PASS (valid ×3, stagger 10 / 100, conn_failed 0)
  - 회차별: RPS 1,373.3 / 1,378.8 / 1,556.3 · 평균 285.9 / 284.8 / 252.4 · p50 286.1 / 289.5 / 241.9 ms
  - N2 0.667 / 0.611 / 0.611 (재측정과 비슷) · nginx CPU 평균 360.0 / 342.4 / 331.0% · 4초 RPS 최소 604 / 740 / 1,091
  - 소켓: nginx tw [24,031–28,740] / [25,017–28,933] / [25,533–29,260], 앱 tw ≤ 9,787 — 판정 불가 ×3 (재측정과 같은 모양)
  - nginx 기준 앱별 요청 수 · p50 (`nginx_access.log.gz`, 폴더 안):

    | 회차 | 172.19.0.4 n · p50 | 172.19.0.5 n · p50 |
    |---|---|---|
    | run1 | 82,553 · 167ms | 82,556 · 286ms |
    | run2 | 82,883 · 301ms | 82,879 · 161ms |
    | run3 | 93,509 · 229ms | 93,510 · 189ms |

  - 원인은 그대로 둔 채(E0 선례, nginx 설정 변경 없음) 같은 조건으로 재측정했다 (사용자 결정 2026-11-18). 재측정은 한 번에 유효였다
  - 결과 폴더는 지우지 않았다. 판정에는 쓰지 않는다

## 가설 판정

### H(E7b 읽기): **지지**

- 전제: explain 이 `ranking_agg` 를 읽고 `on votes` 는 없다. 랭킹 행 1개 · calls = count (차이 0) · live · MV 행 0. B1 11.00 (예측 ≈ 11) — PASS
- (a) E4 대비
  - R1: [1,555.8, 1,640.2] vs [68.7, 70.6] 안 겹침, +2,176% (≥ 5%), RPS ↑
  - R2: [239.5, 252.5] vs [5,460.7, 5,607.6] 안 겹침, −95.52%, 평균 ↓
  - 둘 다 개선 방향 효과 있음. 크기 예측 R1 ≥ 703.6 은 **맞음**
- (b) E7a 대비 (대등 문턱 10%, 카드 게이트)
  - R1 −0.88% · R2 +0.88% — 둘 다 10% 미만 → 대등
- 판정표 둘째 줄 → **지지**
- R3: E4 대비 효과 있음 (−95.0%). 기록: E7a 대비 +11.9% 이고 범위가 안 겹친다 (이상치 2)

### 병목 이동 (기록): **"그 밖 — 앱 밖(nginx · k6 · Windows 포트 포워딩), 미분리"** — E7a 와 같다

- M4 113.8% < 180 → A1 73.4 / 78.1% < 90 → P1 1.50 < 36 → "그 밖"
- N1 328.4% · N2 0.611–0.667 · conn_failed 0. S1 판정 불가 (아래)

### nginx 상태 교대 — 소켓 (S1): **판정 불가** (세 회차 같음)

- 카드 판정표를 위에서부터 적용했다
  1. 수집 공백 ≤ 3초 · N2 0.611–0.667 (교대 있음) → 판정 불가 첫 줄이 아니다
  2. 지지: 저→고 전환 창의 nginx tw 최대는 0.93–1.05 B 로 ≥ 0.9 를 만족한다. 그러나 고→저 전환 창의 nginx tw 최소가 0.94–1.03 B 로 **0.9 아래로 내려가지 않는다** — "tw 가 내려간 뒤 저 CPU 로 돌아온다"가 관측되지 않았다 → 지지 아님
  3. 기각: nginx tw 최대 1.03–1.07 B ≥ 0.5 → 기각 아님
  4. 그 밖 → **판정 불가**
- 관측 (판정 밖, 기록):
  - nginx netns 의 TIME_WAIT 는 회차 내내 포화 근처(0.93–1.07 N)다. 앱 쪽은 0.38 B 이하다 — TIME_WAIT 는 nginx 쪽에 쌓인다
  - 고 CPU 구간의 nginx tw 는 모두 N 을 넘었고(28,682–30,106), 저 CPU 구간은 26,433–29,110 이다. 순서는 **저 CPU 진입이 먼저**이고 tw 하강은 저 CPU 구간 안에서 일어난다 (run1 28초 202% · tw 28,938 → 40초 tw 26,631, 44초에 tw 29,011 로 돌아오며 고 CPU)
  - 카드 기준으로는 "포화 → 교대"의 순서를 말할 수 없다. 포화 상태가 교대의 배경에 있다는 것까지만 말한다

### H(E7b 반영): **지지**

- ② · ③ 여섯 회차 모두 unreflected 0 · first_poll = reflected = 120 → 기각 줄이 아니다 → **지지**
- `lag_request_ms` 평균 0–0.042 · 최대 0–1ms 로 E4 live(0–0.042 / ≤ 1)와 같다. 집중 ③ 에서도 같다

### H(E7b 쓰기 · 분산): **지지**

- upsert calls = INSERT calls (×3) → 판정 불가 줄이 아니다
- W3: [0.1805, 0.1887] vs E7a [0.1242, 0.1295] 안 겹침, +45.9% (≥ 5%), 증가 → **지지**
- 예측 대조:
  - W3 크기 예측 +50–80% → 실측 +45.9% (아래쪽 밖, 판정 밖)
  - W4 > E7a 30.53 → **맞음** (37.07, +21.4%)
  - W1 · W2 증가 < 5% → **빗나감** — W1 +11.7% · W2 +9.0%, 둘 다 범위 안 겹침 (이상치 3)
  - L1 = 0 → **맞음** (세 회차)
- 구조식 W3(②) ≈ W3(E7a) + U1(②) = 0.1503 → 실측 0.1854, 잔차 0.035ms (이상치 4)

### H(E7b 쓰기 · 집중): **부분 지지**

- ③ upsert calls = INSERT calls · `fault_vote_player` = 244 → 판정 불가 줄이 아니다
- U1: [0.0486, 0.1294] vs ② [0.0231, 0.0234] 안 겹침, +201.0% (≥ 20%), 증가 → U1 효과 있음
- L1 = 0 / 0 / 0 → 판정표 "U1 효과 있음, L1 = 0 (세 회차)" 줄 → **부분 지지**
  - 같은 행 비용은 늘었지만 행 잠금으로 귀속하지 못한다 (HOT 체인 · 커밋 정체와 분리 불가, 1초 샘플 누락)
- 보조 (카드 게이트 — 판정 밖):
  - W1 +1.1% · W2 −1.8% · W99 −6.6% · X1 +0.5% — 모두 ② 와 범위가 겹친다. 종단 투표 지연에는 보이지 않았다
  - D1: dropped 0 (쓰기량 유지 실패 없음). vus_peak 20 / 15 / 27 (② 3 / 4 / 4, 상한 1,000)
  - U2: upsert max 47.6 / 86.0 / 116.7ms (② 0.7–1.2), stddev 0.72–2.07 (② 0.01–0.016). U1 증가분은 드문 긴 지연에 몰려 있다 (회차당 초과 합 0.6 / 1.1 / 2.6초)
  - L2: `Lock:*` · `LWLock:BufferContent` · `MultiXact*` 샘플 0
  - W3 증가 (+24.4%)는 U1 증가로 거의 다 설명된다: W3 − U1 은 ② 0.166 / 0.157 / 0.162, ③ 0.162 / 0.161 / 0.169
- 크기 예측 (판정 밖): ② 원본으로 h = T1 + U1 ≈ 0.45–0.89ms, ρ = 200/s × h ≈ 0.09–0.18 → 무작위 도착 근사 ΔU1 ≈ 0.023–0.095ms. 실측 ΔU1 +0.025 / +0.047 / +0.106ms
  - 카드 예측("균등 간격이라 근사보다 작을 것")과 달리 근사와 같은 크기다

## 해석

- **집계 테이블 경로는 읽기에서 MV 와 같은 자리에 왔다.**
  - 랭킹 요청이 20만 행 집계(mean_exec 520ms, hit/call 188)에서 118행 1페이지 조회(0.17ms, hit/call 11)로 바뀌었다 (`pgss.csv`, `explain.txt`)
  - 요청당 DB CPU 27.98 → 0.71ms, postgres CPU 197% → 114%, active backend 37 → 1.5 — DB 는 병목에서 빠졌다 (`docker_stats.csv` · `wait_events.csv`)
  - 처리량 · 평균 지연은 E7a 와 ±0.9% 로 대등하다. REFRESH 가 없는 만큼 postgres CPU 는 E7a 보다 낮다 (114 vs 125%) — 남는 한계는 DB 밖이라 처리량에 나타나지 않는다
- **읽기 처리량의 한계는 E7a 와 같은 곳(DB 밖)에 있고, 그곳이 결과를 흔든다.**
  - 같은 적용물의 두 실행이 R1 1,379(무효) · 1,601 로 갈렸다. 1차는 N2 가 비슷한데도 저 RPS 구간이 더 깊었다
  - "E7a 와 대등"은 재측정 한 번에 기댄 결과이고, 이 RPS 영역의 nginx 교대 단서를 붙인다
- **nginx 쪽 TIME_WAIT 는 포화돼 있다. 다만 교대를 만든다는 순서는 확인하지 못했다.**
  - nginx netns 의 TIME_WAIT 가 회차 내내 출발 포트 수 근처에 있다. 앱 쪽은 작다 (`sockstat_*.txt`)
  - 고 CPU 구간은 tw 가 N 을 넘을 때와 겹친다. 하지만 저 CPU 로 돌아가는 시점은 tw 하강보다 먼저다 — 카드 판정은 판정 불가
  - keepalive 를 바꾸면 이 포화 자체는 없어질 것으로 보이지만, 시험하지 않았다
- **트리거는 즉시 반영을 지켰다.** 투표와 집계 +1 이 같은 트랜잭션이라 201 직후 첫 조회에 보였다 — 분산 · 집중 모두 E4 live 와 같은 반영
- **트리거의 분산 쓰기 비용은 서버 쪽에서 투표 1건당 +0.058ms(+46%) 다.**
  - upsert 자체는 0.023ms 이고, 투표 INSERT WAL 의 약 16%(129 / 799 B)를 차지한다 (WAL 조회)
  - 종단 투표 p50 은 E7a 대비 +0.33ms 로 서버 증가보다 크다. E4 대비로는 −2.2% 다. 종단 차이의 원인은 분리하지 않았다 (이상치 3)
  - E4 대비 꼬리(p95 −47% · p99 −95%)와 WALWrite 대기(27/14/32 → 0/1/0)가 줄었다. live 랭킹 부하가 없어진 것과 함께 관측됐다 (E7a 와 같은 모양) — 원인은 분리하지 않는다
- **집중(인기 선수 한 명에 200/s)은 같은 행 갱신 비용을 3배로 만들었다. 그 증가는 드문 긴 대기(최대 117ms)에 몰려 있다.**
  - upsert 긴 지연이 투표 INSERT 최대와 거의 같다 (run2 86.00 vs 86.30ms) — 투표가 upsert 안에서 기다렸다
  - k6 vus_peak 가 5–7배로 늘었다 (동시에 걸린 요청이 쌓인 순간이 있다)
  - 그러나 1초 샘플에는 `Lock:*` 가 한 번도 잡히지 않았다. 종단 투표 p50 · p95 · p99 도 분산과 범위가 겹친다
  - 200/s 균등 간격에서 인기 선수 경합은 "평균에는 안 보이고, 드문 긴 대기로 나타난다"까지만 말한다
- **E7a ↔ E7b — 맞교환 (DB 튜닝 단계 정리)**
  - 읽기: 둘 다 DB 를 랭킹 병목에서 빼고 처리량을 E4 의 약 23배로 올렸다 (1,615 vs 1,601 RPS, 대등). 다음 한계는 둘 다 DB 밖(nginx → 앱 연결)이다
  - 대가가 다르다
    - E7a(MV)는 반영 지연을 낸다: 평균 1.5초 · 최대 3초 (T = 3s). 대신 투표 쓰기 경로는 E4 그대로다 (W3 0.127ms)
    - E7b(트리거)는 반영 지연이 없다: 즉시. 대신 모든 투표가 집계 행 갱신을 함께 한다 (W3 0.185ms, +46%). 인기 선수에 몰리면 같은 행 대기가 생긴다 (U1 ×3, 최대 117ms)
  - 결론 문장 후보: "사전 집계로 DB 는 랭킹 병목에서 빠지지만, 반영 지연(MV)이나 인기 선수 쓰기 경합(트리거) 중 하나를 대가로 치른다 — Redis 단계의 비교 기준"
- **말할 수 없는 것**
  - 집중의 U1 증가가 행 잠금 대기 때문이라는 것 (L1 = 0 — 1초 샘플이 놓쳤을 수 있다. HOT 체인 · 커밋 정체와 분리 근거 없음)
  - 그 비용이 트리거 고유인지 (트리거 없는 집중 기준을 재지 않았다)
  - "락 대기 발생 횟수"의 정확한 값
  - read 에서 E7b 가 E7a 보다 낫거나 못하다는 것 (평균 · RPS 대등, p50 은 앱 쏠림으로 다름, 같은 조건 무효 실행이 −14.6%)
  - 분산 종단 W1 · W2 증가가 트리거 때문이라는 것
  - nginx 교대의 원인이 TIME_WAIT 포화라는 것
  - 더 높은 도착률 · 실제 사용자 분포에서의 경합 크기, 클라우드 · 1학기와의 비교, mixed 와 read 랭킹 수치의 비교

### 이상치 · 설명 안 되는 관측

1. **read 1차 무효 — 같은 조건에서 RPS 가 1,373–1,640 으로 퍼진다.** N2 는 재측정과 비슷한데(0.61–0.67) RPS 가 낮고 nginx CPU 는 높았다(360 / 342%). 교대 비율로는 설명되지 않는다 (위 "무효 실행")
2. **read p50 이 E7a 보다 11.9% 높고 평균보다 크다** (268 vs 평균 245, E7a 는 p50 < 평균). nginx 앱별 p50 이 회차마다 323–355ms 와 66–84ms 로 크게 갈린다 — round robin 에서 두 앱 대기열이 쏠린 두 봉우리 분포(`experiment-protocol` §4 read 해석 주의)가 원인 후보다. 평균 · RPS 판정에는 영향이 없다
3. **분산의 종단 증가(W1 +0.33ms · W2 +0.37ms)가 서버 증가(W3 +0.058ms)보다 크다.** ② W1(3.167)은 E4(3.238)에 가깝고 E7a(2.835) 쪽이 낮다. 후보: `PROBE_INTERVAL` 차이(측정 투표 1/s vs 0.27/s), 측정 시점(약 1시간 26분 간격), pgss 실행 시간 밖의 커밋 · 앱 처리 — 미분리
4. **W3(②) 가 W3(E7a) + U1(②) 보다 0.035ms 크다.** W4 증가 6.5 블록 중 upsert 몫은 4.0 이다. 트리거 함수 호출 오버헤드(upsert 행 밖)가 후보다. FK games 검사도 소폭 느리다 (analyst) — 확인하지 않았다
5. **③ U1 이 회차 순서대로 커진다** (0.049 → 0.070 → 0.129). 긴 대기 최대도 47.6 → 86.0 → 116.7ms. 회차마다 리셋하므로 누적은 아니다. 호스트 fsync 변동 · HOT 정리 시점이 후보 — 미분리. ② 의 run1 긴 대기(INSERT max 62.65)는 upsert 가 아니라 FK players 검사(51.12)에 있었다
6. **③ run3 postgres CPU 한 샘플 45.8%** (09:31:43.694Z, 나머지 13–19%). 같은 시각 wait_events 에는 INSERT 1건 WALSync 만 있다 — 설명되지 않는다
7. **mixed wait_events 에 autovacuum worker 샘플이 없다.** 그러나 `pg_stat_user_tables` 로는 ② · ③ 모두 autovacuum 이 돌았다 (#3 1회, #4 2회) — 1초 샘플이 짧은 autovacuum 을 놓쳤다
8. **nginx tw 가 N 을 넘는다 (최대 30,106).** 두 upstream 이라 이론상 2N 까지 가능하지만, 실제로는 N 근처에서 평평하다 (smoke 에서 처음 관측 — 카드 정정 근거). 커널 포트 선택 방식이 후보다 — 확인하지 않았다
9. **U1(②) 0.023ms 는 E7-CODE smoke(0.091ms)의 1/4 이다.** smoke 는 20/s · 콜드 상태였다. 카드의 W3 크기 예측(+50–80%)은 이 값에 기대어 있었다

## 판정 대조

| 항목 | 메인 | analyst | 대조 |
|---|---|---|---|
| 유효성 | read 1차 무효(편차) · 재측정 · ② · ③ 유효 | 같음 | 일치 |
| H(읽기) | 지지 (a) +2,176% / −95.52% (b) −0.88% / +0.88% | 같음 | 일치 |
| 병목 이동 | 그 밖 — 앱 밖 미분리 | 같음 | 일치 |
| S1 소켓 | 판정 불가 ×3 (고→저 창 tw 최소 ≥ 0.9 B) | 판정 불가 ×3 (저 CPU 진입이 tw 하강보다 먼저) | 일치. 상태별 평균 RPS 는 문턱 정의가 달라 조금 다르다 (메인: 고 > 300 · 저 < 150 → 1,436 / 2,046 등, analyst 1,457 / 1,966 등) — 방향 같음 |
| H(반영) | 지지 | 같음 | 일치 |
| H(쓰기·분산) | 지지 (W3 +45.9%), W1 · W2 예측 빗나감 | 같음 + 구조식 잔차 0.035ms | 일치. 잔차는 analyst 가 짚었고 메인이 같은 값으로 확인했다 (이상치 4) |
| H(쓰기·집중) | 부분 지지 (U1 +201%, L1 0) | 같음 + U1 초과 합 · ② 긴 대기가 FK 쪽 | 일치. 추가 관측은 이상치 5 에 반영 |
| 동등성 #1–#4 · WAL · 집계 테이블 상태 | 통과 · 기록 (메인 psql) | 결과 폴더 밖이라 판정 불가 | 메인 조회 출력을 이 notes 에 옮겼다 |
| 수치 | — | — | 회차값 · 중앙값 · 편차 · 변화율 모두 같다 |

## 계획 변경

1. **소켓 상한 B_nginx = 2N → N** (smoke 관측 뒤 · 본 측정 전, 사용자 결정 2026-11-18, 카드 재커밋 `2fc7865`)
   - read smoke `_smoke/E7b/20261118T083433Z` 에서 nginx tw 가 28,506–29,165 에서 평평했다. 2N 이면 메커니즘이 맞아도 지지가 나올 수 없었다
   - 다른 판정 줄은 바꾸지 않았다. 바꾼 뒤에도 본 측정 판정은 "판정 불가"다 (2N 이었다면 비율 0.47–0.53 이라 역시 판정 불가)
2. **read ① 재측정** — 1차가 편차 초과로 무효. 원인은 그대로 두고 같은 조건으로 한 번 더 쟀다 (사용자 결정). 실행 순서 ① → ② → ③ 은 유지했다
3. **표 3 "락 대기 발생 횟수" → 세 지표** (L1 · U1/U2 · 투표 p95/p99) — 정확한 횟수는 얻을 수 없다 (카드 등록 내용)
4. **오케 결정 1 의 BufferContent 귀속 정정** — 집계 행이 한 페이지라 ② 에도 페이지 경합이 있다. 결과적으로 ② · ③ 모두 `LWLock:BufferContent` 샘플은 0 이었다 (카드 등록 내용)
5. **소켓 수집 범위 nginx → nginx + 두 앱** (카드 게이트, 사용자)
6. **쓰기 판정 주지표 종단 → 서버 쪽 (W3 · U1 + L1)** (카드 게이트, 사용자)
7. 수집 셸(`E7b_sockstat_collect.sh`)은 컨테이너 재생성 · 재시작을 견디도록 다시 붙는 방식으로 만들었다 (카드의 단일 `docker exec` 루프는 준비 단계에서 끊긴다)

## 누적 결정 (제안)

- **누적하지 않는다** — 카드 누적 기준. E7a 와 E7b 는 서로 대안이다 (계획서 §5). 이로써 DB 튜닝 단계(②)의 로컬 측정이 끝난다
- 이 세션은 `perf/bases/` 를 만들지 않는다
- 측정이 끝난 뒤 kbo_db 에는 `ranking_agg` · 트리거가 남아 있고, 앱은 `RANKING_SOURCE=agg` 상태다 — 다음 run_experiment 리셋 · 재생성이 되돌린다
- 다음 단계에 영향을 주는 관측 (보고서 6절로 올린다):
  - **nginx → 앱 연결의 TIME_WAIT 는 고 RPS 에서 nginx 쪽에 포화돼 있다** (출발 포트 수 근처). 교대 원인이라는 순서는 확인하지 못했다. Redis read 도 고 RPS 라 같은 영역에 든다 — keepalive 변경 여부는 Redis 단계 브리핑에서 (계획서 §12)
  - 고 RPS read 는 같은 조건에서도 편차 초과가 나올 수 있다 (E7b 1차 13.3%). Redis read 카드는 재측정 가능성을 일정에 넣는 것이 좋다
  - 인기 선수 경합은 평균이 아니라 드문 긴 대기로 나타났다 — Redis 쓰기 비교에서도 max · stddev · vus_peak 를 함께 보는 것이 좋다
