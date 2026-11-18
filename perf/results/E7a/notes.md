# E7a 결과 — 사전 집계: Materialized View + 주기적 REFRESH (read + mixed)

판정에 쓴 결과 폴더:
- read: `perf/results/E7a/20261118T073707Z/` (한 번에 유효 — 무효 실행 없음)
- mixed: `perf/results/E7a/20261118T074527Z/` (한 번에 유효 — 무효 실행 없음)
- 기준 (E4): read `perf/results/E4/20261118T032258Z/` · mixed `perf/results/E4/20261118T033155Z/`
- smoke (판정에 쓰지 않음): read `perf/results/_smoke/E7a/20261118T065423Z/` (400 VU · 30s) · mixed `perf/results/_smoke/E7a/20261118T065934Z/` (`PROBE_INTERVAL=3700ms`)

실행 조건:
- 커밋 `5ed9984`, `git.dirty = false` (read · mixed 둘 다)
- 카드 sha256 `b1def9df…3a91` (= 커밋 `73774f5` 의 card.md)
- 적용물 sha256: `sql/experiments/E4.sql` `5c93af47…bf07` · `sql/experiments/E7a.sql` `abca06a7…36ae` · `env/E7a.env` `0cfa3e42…f797`
- `RANKING_SOURCE=mv` · `RANKING_REFRESH_MS=3000` · `REDIS_ENABLED=false` · k6 v2.3.0
- mixed 만 `PROBE_INTERVAL=3700ms` (카드)
- 분석 스크립트 `perf/analysis/E7a_refresh_overlap.py` (커밋 `5ed9984`, sha256 `df679baa…a23e`)
- nginx 로그는 각 `run_experiment.sh` 직후 카드의 고정 명령으로 저장했다 (`<스탬프>/nginx_access.log.gz`, read 5.2MB · mixed 0.86MB)

E4 와의 간격: read 약 4시간 15분 (E4 03:22Z, E7a 07:37Z), mixed 약 4시간 15분 (E4 03:31Z, E7a 07:45Z).

## 결과 표

- 편차 = (최대 − 최소) / 중앙값
- 변화 = (E7a 중앙값 − E4 중앙값) / E4 중앙값
- 칸 출처는 각 폴더의 `run<n>/` 파일이다

### read — `20261118T073707Z` (400 VU closed · 2분 × 3 · 워밍업 30초)

| 지표 | run1 | run2 | run3 | 중앙값 | 편차 | E4 중앙값 [범위] | 변화 | 범위 겹침 | 출처 |
|---|---|---|---|---|---|---|---|---|---|
| R1 랭킹 RPS | 1,615.48 | 1,674.79 | 1,550.92 | **1,615.48** | **7.67%** | 70.36 [68.67, 70.56] | **+2,196% (×22.96)** | 안 겹침 | `k6_summary.json` `http_reqs.rate` |
| R2 랭킹 평균 ms | 243.1 | 234.5 | 253.3 | **243.1** | **7.72%** | 5,477.1 [5,460.7, 5,607.6] | **−95.56%** | 안 겹침 | 〃 `http_req_duration.avg` |
| R3 랭킹 p50 ms | 239.7 | 232.9 | 243.7 | **239.7** | **4.52%** | 5,387.9 [5,317.5, 5,693.6] | −95.55% | 안 겹침 | 〃 `med` |
| 랭킹 p95 ms (기록) | 442.7 | 424.5 | 476.4 | 442.7 | 11.74% | 7,298.3 [6,917.6, 8,791.5] | −93.93% | 안 겹침 | 〃 `p(95)` |
| 랭킹 p99 ms (기록) | 544.8 | 553.2 | 622.8 | 553.2 | 14.11% | 7,618.0 | −92.7% | 안 겹침 | 〃 `p(99)` |
| 실패율 · `conn_failed.count` | 0 · 0 | 0 · 0 | 0 · 0 | 0 | — | 0 · 0 | — | — | 〃 |
| 요청 수 | 194,141 | 201,262 | 186,360 | 194,141 | — | 8,827 | — | — | 〃 `http_reqs.count` |
| `stagger_ms` · `conn_error_sleep_ms` | 10 · 100 | 10 · 100 | 10 · 100 | — | — | 같음 | — | — | 〃 (수동 확인) |
| M4 postgres CPU 평균 (최대) | 121.5% (161.2) | 129.1% (166.9) | 125.1% (173.9) | **125.1%** | — | 196.9% | −36% | — | `docker_stats.csv` (36샘플) |
| A1 app-1 / app-2 CPU 평균 | 73.4 / 73.7% | 76.0 / 76.8% | 74.6 / 74.5% | 74.6 / 74.5% | — | 6.9 / 6.6% (run1) | — | — | 〃 (샘플 최대 95.6–101.7%) |
| N1 nginx CPU 평균 (최대) | 354.9% (533.4) | 334.5% (507.2) | 335.3% (577.9) | 335.3% | — | 3.0% (run1) | — | — | 〃 (nginx 는 CPU 제한 없음) |
| P1 active 랭킹 backend 평균 (최대) | 1.84 (10) | 2.06 (8) | 1.76 (11) | 1.84 | — | 37.16 (40) | — | — | `wait_events.csv` (application_name ≠ kbo_ranking_refresh) |
| C1 랭킹 mean_exec ms | 0.2008 | 0.2161 | 0.2236 | 0.2161 | — | 520.4 (live) | −99.96% | — | `pgss.csv` `FROM ranking_mv m` 행 |
| B1 랭킹 hit/call · read | 11.00 · 0 | 11.00 · 0 | 11.00 · 0 | 11.00 | — | 188.3 | −94.2% | — | 〃 |
| 랭킹 버퍼 적중률 | 1.0 | 1.0 | 1.0 | 1.0 | — | 1.0 | — | — | 〃 |
| C2 요청당 DB CPU-ms | 0.752 | 0.771 | 0.806 | 0.771 | — | 27.98 | −97.2% | — | M4 × 10 / R1 (REFRESH 몫 포함) |
| G1 REFRESH 문 calls · mean · max ms | 42 · 145.1 · 347.4 | 44 · 137.1 · 274.4 | 42 · 126.9 · 235.5 | mean 137.1 | — | — | — | — | `pgss.csv` toplevel t |
| G1 REFRESH total ms · hit / read | 6,092 · 188,677 / 116,373 | 6,034 · 315,894 / 2,512 | 5,330 · 304,007 / 0 | — | — | — | — | — | 〃 |
| advisory lock 행 (try · unlock) calls | 82 · 42 | 84 · 44 | 82 · 42 | — | — | — | — | — | 〃 |

### REFRESH (F1~F3) · REFRESH 중 조회 (O1) — read

| 지표 | run1 | run2 | run3 | 출처 |
|---|---|---|---|---|
| F1 앱별 | app-1 refreshed 40 · app-2 skipped_locked 40 | 같음 | 같음 | `refresh_log.txt` (error 0 · skipped_running 0) |
| F2 REFRESH ms 평균 / p95 / 최대 | 182.7 / 295.3 / 403 | 178.3 / 280.3 / 300 | 163.8 / 257.5 / 302 | 〃 |
| F3 간격 평균 / 최소 / 최대 ms | 3,001.1 / 2,997 / 3,008 | 3,001.7 / 2,998 / 3,031 | 3,003.0 / 2,996 / 3,044 | 〃 |
| O1 REFRESH 중 n · p50 / p95 / p99 ms | 23,216 · 228.5 / 401 / 488 | 24,104 · 226 / 390 / 490 | 21,366 · 255 / 460 / 604 | `nginx_access.log.gz` + `refresh_log.txt` |
| O1 REFRESH 밖 n · p50 / p95 / p99 ms | 170,925 · 190 / 351 / 444.8 | 177,158 · 186 / 349 / 444 | 164,994 · 201 / 373 / 476 | 〃 |
| nginx 회차 요청 수 = k6 count | 194,141 | 201,262 | 186,360 | 〃 (모두 200, 재시도 0) |

### EXPLAIN — E4 와 나란히 (측정 뒤 무부하 1회, `explain.txt`)

| | E4 read | E7a read | E7a mixed (3회차 뒤) |
|---|---|---|---|
| 랭킹 소스 노드 | `Parallel Index Only Scan using idx_votes_game_player` on votes | `Seq Scan on ranking_mv m` (Filter game_id = 1561, 22행) | `Seq Scan on ranking_mv m` (22행) |
| 나머지 | Gather Merge · Partial HashAggregate · Hash Join | Hash Join players (Seq Scan 810행) → top-N heapsort | 같음 |
| Buffers (전체) | — (`E4/notes.md`) | shared hit 14 | shared hit 15 (MV 2페이지 읽음) |
| `on votes` | 있음 | **없음** | **없음** |

### mixed — `20261118T074527Z` (투표 200/s + 랭킹 30/s + 측정 VU(3,700ms) · 2분 × 3 · 회차마다 리셋 → DDL → 재생성)

| 지표 | run1 | run2 | run3 | 중앙값 | 편차 | E4 run1 / run2 / run3 (중앙값) | 변화 | 범위 겹침 | 출처 |
|---|---|---|---|---|---|---|---|---|---|
| W1 투표 p50 ms | 2.835 | 2.895 | 2.831 | **2.835** | **2.29%** | 3.351 / 3.238 / 3.217 (3.238) | −12.45% | 안 겹침 | `k6_summary.json` `vote.med` |
| W2 투표 p95 ms | 4.053 | 4.105 | 4.076 | 4.076 | 1.3% | 12.887 / 6.145 / 8.357 (8.357) | −51.2% | 안 겹침 | 〃 |
| 투표 p99 ms | 5.303 | 5.102 | 5.660 | 5.303 | 10.5% | 141.7 / 81.5 / 172.2 (141.7) | −96.3% | 안 겹침 | 〃 |
| X1 랭킹 p50 ms | 2.101 | 2.079 | 2.047 | **2.079** | **2.57%** | 18.483 / 17.848 / 18.138 (18.138) | −88.5% | 안 겹침 | 〃 `ranking.med` |
| 랭킹 p95 / p99 ms | 3.19 / 4.29 | 3.15 / 3.94 | 3.07 / 4.56 | 3.15 / 4.29 | — | p95 41.6 / 29.2 / 32.8 | −90% | 안 겹침 | 〃 |
| W3 INSERT mean_exec ms | 0.1242 | 0.1271 | 0.1295 | 0.1271 | — | 0.3528 / 0.2453 / 0.2379 (0.2453) | −48% | 안 겹침 | `pgss.csv` |
| W4 INSERT hit/call | 30.53 | 30.50 | 30.77 | 30.53 | — | 33.10 / 32.79 / 32.73 (32.79) | **−6.9%** | 안 겹침 | 〃 |
| INSERT dirtied/call · 중복 확인 mean · hit/call | 0.027 · 0.030 · 3.00 | 0.027 · 0.028 · 3.00 | 0.027 · 0.031 · 3.00 | — | — | 중복 확인 hit/call 3.0 | — | — | 〃 |
| MV 랭킹 행 calls · mean · hit/call | 4,125 · 0.077 · 12.33 | 4,142 · 0.077 · 12.36 | 4,120 · 0.075 · 11.68 | — | — | — | — | — | 〃 (측정 VU limit=22 포함) |
| G1 REFRESH calls · mean · max · 적중률 | 83 · 37.1 · 68.9 · 0.91 | 81 · 36.6 · 61.1 · 0.87 | 41 · 38.1 · 56.9 · 0.61 | — | — | — | — | — | 〃 toplevel t |
| postgres CPU 평균 (최대) | 18.9% (34.3) | 20.0% (32.7) | 17.2% (25.9) | 18.9% | — | 112.7 / 104.6 / 106.2% | −82% | — | `docker_stats.csv` |
| app-1 / app-2 / nginx CPU 평균 | 13.1 / 12.8 / 5.7% | 12.9 / 13.2 / 5.7% | 11.8 / 13.0 / 5.7% | — | — | — | — | — | 〃 |
| dropped (투표 / 랭킹) · `vote_status` | 0 / 0 · 201 ×24,001 | 0 / 0 · 201 ×24,001 | 0 / 0 · 201 ×24,000 | — | — | 0 / 0 | — | — | `k6_summary.json` |
| `vus_peak` | 2 | 4 | 12 | — | — | 51 / 65 / 61 | — | — | 〃 |
| `lock_wait` (세션 · 초) | 0 | 0 | 0 | — | — | 0 | — | — | `manifest.json` `runs[]` |
| WALWrite 대기 샘플 (LWLock) | 0 (IO WALWrite 2) | 0 | 5 | — | — | 27 / 14 / 32 | — | — | `wait_events.csv` (analyst 계산) |

### 반영 지연 (L1) · REFRESH (F1~F3) · REFRESH 중 요청 (O1 · O2) — mixed

| 지표 | run1 | run2 | run3 | 출처 |
|---|---|---|---|---|
| L1 `lag_request_ms` 평균 / 최대 | **1,524.4 / 2,976** | **1,578.8 / 3,082** | **1,512.7 / 2,973** | `k6_summary.json` `reflect_lag` |
| samples · reflected · unreflected · incomplete · first_poll | 32 · 32 · 0 · 1 · 0 | 같음 | 같음 | 〃 |
| resolution 평균 / 최대 ms | 103.2 / 115 | 103.1 / 110 | 102.9 / 104 | 〃 |
| F1 앱별 | app-1 refreshed 41 · app-2 refreshed 40 + skipped_locked 1 | app-1 refreshed 40 + skipped_locked 1 · app-2 refreshed 41 | app-1 refreshed 40 · app-2 skipped_locked 40 | `refresh_log.txt` (error 0 · skipped_running 0) |
| F2 REFRESH ms 평균 / p95 / 최대 | 38.9 / 46.0 / 72 | 38.3 / 43.0 / 63 | 39.6 / 43.1 / 63 | 〃 |
| F3 간격 평균 / 최소 / 최대 ms | 1,500.7 / 61 / 3,000 | 1,500.5 / 43 / 2,999 | 3,000.0 / 2,997 / 3,001 | 〃 |
| Ŵ (구조식) · 판정 구간 | 1,528.8 · [1,328.8, 1,728.8] | 1,544.1 · [1,344.1, 1,744.1] | 1,589.6 · [1,389.6, 1,789.6] | 〃 + 카드 식 |
| 최대 상한 (F3최대 + F2최대 + 2P) | 3,272 | 3,262 | 3,264 | 〃 |
| O1 REFRESH 중 n · p50 / p95 / p99 ms | 115 · 2 / **3** / 4.9 | 97 · 2 / **3** / 4 | 41 · 2 / **3** / 4.2 | `nginx_access.log.gz` + `refresh_log.txt` |
| O1 REFRESH 밖 n · p50 / p95 / p99 ms | 3,486 · 1 / 2 / 2 | 3,504 · 1 / 2 / 2 | 3,559 · 1 / 2 / 3 | 〃 |
| O2 (투표, 기록) REFRESH 중 n · p95 / p99 | 651 · 4 / 9.5 | 649 · 4 / 5 | 332 · 4 / 12.8 | 〃 |
| O2 REFRESH 밖 n · p95 / p99 | 23,350 · 3 / 4 | 23,352 · 3 / 4 | 23,668 · 3 / 4 | 〃 |
| E4 `lag_request_ms` 평균 / 최대 (나란히) | 0 / 0 | 0.025 / 1 | 0.042 / 1 | E4 `k6_summary.json` |

### 동등성 · 상태 기록 (kbo_db 읽기 전용 — 결과 폴더 밖, 메인 세션 psql)

#1 · #2 — read 측정 직후 · mixed 전, `2026-11-18T07:45:20Z`:

```sql
SELECT vote_count, COUNT(*) AS players FROM (
  SELECT p.player_id, p.name, p.team_short, m.vote_count
  FROM ranking_mv m JOIN players p ON m.player_id = p.player_id
  WHERE m.game_id = 1561 ORDER BY vote_count DESC LIMIT 22) t
GROUP BY vote_count ORDER BY vote_count DESC;
--  9092 | 13 / 9091 | 2 / 9090 | 2 / 9089 | 2 / 9088 | 3        → 기대와 같음

SELECT 'mv_minus_live', COUNT(*) FROM (SELECT game_id, player_id, vote_count FROM ranking_mv
  EXCEPT SELECT game_id, player_id, COUNT(*) FROM votes GROUP BY 1,2) a
UNION ALL SELECT 'live_minus_mv', COUNT(*) FROM (SELECT game_id, player_id, COUNT(*) FROM votes GROUP BY 1,2
  EXCEPT SELECT game_id, player_id, vote_count FROM ranking_mv) b
UNION ALL SELECT 'mv_rows', COUNT(*) FROM ranking_mv;
--  mv_minus_live 0 / live_minus_mv 0 / mv_rows 118               → 기대와 같음
```

- `\d ranking_mv`: game_id integer · player_id integer · vote_count bigint, `"uidx_ranking_mv_game_player" UNIQUE, btree (game_id, player_id)`
- MV 8,192 B · relpages 1. `pg_stat_user_tables`: n_live_tup 118 · n_dead_tup 0 · last_autovacuum 없음 · last_autoanalyze 07:37:51Z

#3 — mixed 3회차 부하 종료(07:55:56Z) 뒤 26초, `2026-11-18T07:56:22Z`:

```
mv_minus_live 0 / live_minus_mv 0 / mv_rows 118 / mv_1561_sum 224,033 / votes_1561 224,033
```

- 1561 합계 = `runs[2].votes_1561_end` 224,033 → 기대와 같음
- MV 8,192 B · relpages 1. n_live_tup 118 · n_dead_tup 0 · n_tup_ins 1,012 · n_tup_del 894 · last_autovacuum 07:56:13Z · autovacuum_count 3
- 3회차 리셋 뒤의 누적이다. MV 갱신은 바뀐 행만 DELETE/INSERT 해서 1페이지 안에서 유지됐다

### 표 3 E7a 행

| 확인 수치 | 값 (회차 중앙값) | 출처 |
|---|---|---|
| 랭킹 RPS · p50 / p95 (read) | 1,615.5 · 239.7 / 442.7ms (평균 243.1ms). E4 70.36 · 5,387.9 / 7,298.3ms | read `k6_summary.json` |
| 반영 지연 평균 / 최대 (mixed) | **1,524.4 / 2,976ms** (T = 3000ms, unreflected 0). E4 ≈ 0 / 1ms | mixed `k6_summary.json` |
| REFRESH 소요 평균 / p95 / 최대 | read 178.3 / 280.3 / 302ms · mixed 38.9 / 43.1 / 63ms | `refresh_log.txt` |
| REFRESH 중 조회 p95 (nginx upstream) | **mixed 3ms (밖 2ms, n 41–115)** · read 401ms (밖 351ms) | `nginx_access.log.gz` + `refresh_log.txt` |
| 두 앱의 REFRESH 빈도 | read: 주기당 1회 (app-1 40 · app-2 skipped_locked 40, 세 회차). mixed: run1 · run2 는 주기당 2회 (41+40, 40+41), run3 는 1회 (40) | `refresh_log.txt` |

## 유효성

| 조건 | read | mixed | 근거 |
|---|---|---|---|
| `base = E4` · `pg_conf = base` · `git.dirty = false` · `card.checked = true` · card sha256 = 커밋본 | PASS | PASS | `manifest.json` |
| applies 순서 · sha256 = 카드 | PASS | PASS | 〃 `applies` |
| `app_env = {mv, 3000}` | PASS | PASS | 〃 |
| `show` · `nondefault_settings` = E4 `032258Z` | PASS | PASS | dict 비교 결과 같음 |
| pending_restart 0 · file_settings_error 0 | PASS | PASS | 〃 |
| votes 인덱스 5개 = E4 (정의 · 크기) | PASS (최상위 + 세 회차) | PASS (회차마다 5개) | 〃 `votes_indexes` · `runs[].votes_indexes` |
| `ranking_mv` · 유니크 인덱스 존재 | PASS | PASS | explain `Seq Scan on ranking_mv`, refresh_log refreshed, `\d ranking_mv` |
| 자원 제한 = E4 · REDIS false ×2 · flushall OK · k6 v2.3.0 | PASS | PASS | 〃 |
| `running_containers` kbo-* 만 · `monitoring_stopped` [prometheus, grafana] | PASS | PASS | 〃 |
| `runs[].valid = true` ×3 | PASS | PASS | 〃 `runs[]` |
| 회차마다 refresh_log 있음 · error 0 | PASS | PASS | `run<n>/refresh_log.txt` |
| read: `votes_1561_after_reset = 200000` · postmaster 3회 같음 | PASS | — | `manifest.json` |
| read: stagger 10 · sleep 100 (수동) · conn_failed 기록 | PASS (conn_failed 0 ×3) | — | `run<n>/k6_summary.json` |
| read: 편차 ≤ 10% (RPS · p50 · 평균) | PASS (7.67 · 4.52 · 7.72%) | — | 결과 표 |
| mixed: `votes_1561_start = 200000` · vote_failed ≤ 0.01 · dropped 0 | — | PASS | `runs[]` |
| mixed: `params.mixed` 가 E4 와 같고 probe_interval 만 3700ms | — | PASS | `params.mixed` 비교 결과 다른 키는 그 하나뿐 |
| mixed: 편차 ≤ 10% (투표 p50 · 랭킹 p50) | — | PASS (2.29 · 2.57%) | 결과 표 |
| H 전제: explain 이 ranking_mv · `on votes` 없음 | PASS | (기록) 같음 | `explain.txt` |
| H 전제: MV 행 1개 · calls = count (차이 0.000%) · live 행 없음 | PASS (세 회차) | — | `pgss.csv` |
| 다른 부하 없음 | PASS | PASS | wait_events application_name 은 '' · kbo_ranking_refresh 만, nginx 요청 수 = k6 count |

**read · mixed 둘 다 유효.**

## 가설 판정

### H(E7a 읽기): **지지** (문턱 근처 아님)

- 전제: explain 이 `ranking_mv` 를 읽고 `on votes` 는 없다. MV 행 1개 · calls = count · live 행 0. B1 11.00 ≪ 188.3
- R1: [1,550.9, 1,674.8] vs E4 [68.7, 70.6] 로 안 겹친다. 중앙값 +2,196% (≥ 5%), RPS ↑
- R2: [234.5, 253.3] vs [5,460.7, 5,607.6] 로 안 겹친다. −95.56%, 평균 ↓
- 둘 다 개선 방향으로 효과 있음 → **지지**
- R3 도 효과 있음 (−95.55%, 안 겹침)
- 크기 예측 R1 ≥ 703.6 은 **맞음** (1,615.5). 400 / R1 = 247.6ms 이고 실측 평균은 243.1ms 다

### 병목 이동 (기록): **"그 밖 — 앱 밖(nginx · k6 클라이언트 · Windows 포트 포워딩), 미분리"** — 카드 예측(앱 CPU) 빗나감

- 판정표를 위에서부터 적용했다
  - M4 125.1% < 180 → DB CPU 병목은 풀렸다
  - A1 74.6 / 74.5% < 90 → 앱 CPU 줄이 아니다
  - P1 1.84 < 36 → 풀 상한 줄이 아니다
- 남은 줄이 "그 밖"이다. N1 335.3% (최대 578%), conn_failed 0
- 회차 평균으로는 앱 CPU 예측이 맞지 않았다. 구간별로는 앱 CPU 한도 상태와 nginx 과부하 상태가 번갈아 나온다 (이상치 1)

### H(E7a 반영): **지지**

카드 판정표를 위에서부터 적용했다.
1. F1 error 0, refreshed 합 81 / 81 / 40 ≥ ⌊120.6 / 3⌋ − 2 = 38 → 판정 불가 줄이 아니다
2. unreflected 0 ×3, L1 최대가 상한 이하 → 기각 줄이 아니다
   - 2,976 ≤ 3,272 · 3,082 ≤ 3,262 · 2,973 ≤ 3,264
3. L1 평균이 [Ŵ ± 200] 안 → 기각 줄이 아니다
   - 1,524.4 ∈ [1,328.8, 1,728.8] · 1,578.8 ∈ [1,344.1, 1,744.1] · 1,512.7 ∈ [1,389.6, 1,789.6]
4. 그 밖 → **지지**

- samples 32 로 예측 28–34 안이다
- run1 · run2 는 두 앱 tick 위상 차(43–61ms)가 REFRESH 소요(약 38ms)보다 길어 주기당 2회 REFRESH 했다
  - 두 번째 REFRESH 는 첫 번째 뒤 43–61ms 라 반영 지연을 거의 줄이지 못한다
  - 이 경우도 Ŵ 식이 실측을 설명했다

### H(E7a 쓰기): 기록만 (판정 · 누적에 쓰지 않는다)

| 예측 | 결과 |
|---|---|
| X1 ↓ | 맞음 (18.14 → 2.08ms, −88.5%) |
| postgres CPU ↓ | 맞음 (106.2 → 18.9%, −82%) |
| W4 ≈ 32.79 (±3%) | **빗나감** — 30.53 (−6.9%). W3 도 −48% |
| REFRESH 주기 부하가 투표 지연에 더해진다 | O2 REFRESH 중 p95 4ms vs 밖 3ms (1ms 분해능). 투표 p50 · p95 · p99 는 오히려 E4 보다 낮다 (12% · 51% · 96% ↓) |

## 해석

- **읽기 구조를 바꾸자 DB 가 병목에서 빠졌다.**
  - 요청당 DB 작업은 20만 행 집계(live mean_exec 520ms, hit/call 188)에서 MV 22행 + players 조인(0.22ms, hit/call 11)으로 줄었다 (`pgss.csv`)
  - 요청당 DB CPU 는 27.98 → 0.77ms 다 (REFRESH 몫 포함)
  - read RPS 는 약 23배가 됐다. postgres CPU 는 197% → 125% 로 한도(200%) 아래로 내려왔고, active 랭킹 쿼리는 풀 상한 40 → 평균 2 다 (`docker_stats.csv` · `wait_events.csv`)
- **다음 한계는 DB 밖에 있지만 어느 하나로 분리되지 않았다.**
  - read 회차 안에서 두 상태가 약 60초 주기로 번갈아 나타났다 (이상치 1)
    - nginx 70–85% · 앱 95–99% · 약 2,100–2,200 RPS
    - nginx 400–530% · 약 1,100–1,500 RPS
  - R1 1,615 는 두 상태가 섞인 값이다. "MV 경로의 처리량 한계"로 말하지 않는다
- **반영 지연은 구조식대로 나왔다.**
  - REFRESH 주기 T = 3000ms 에서 평균 ≈ T/2 + REFRESH 소요 + 조회 간격/2 ≈ 1.5s, 최대 ≈ T + REFRESH ≈ 3.0s
  - 측정 VU 를 위상에 고르게 퍼뜨린 표본(회차당 32개)이다. 위상 고정을 피하지 않았다면 평균은 ≈ T 로 나왔을 것이다 (smoke 기본 측정기 2.5–2.7s, 카드 "반영 지연 측정기")
  - 실시간 반영이 필요한 서비스라면 이 지연이 MV 의 대가다
- **REFRESH 의 비용은 작았고, REFRESH 중 조회 지연도 크지 않았다.**
  - read: REFRESH 문이 회차당 약 42회 · 총 5.3–6.1초다. postgres 2 vCPU × 120초 = 240 CPU-초에 비하면 약 2.5% 다
  - mixed: 37ms × 40–83회
  - REFRESH 중 조회 p95 는 mixed 3ms (밖 2ms) · read 401ms (밖 351ms) 로, 겹친 쪽이 조금 높다
  - 다만 인과로 말하지 않는다. 응답이 긴 요청일수록 REFRESH 구간과 겹칠 확률이 커지는 길이 편향이 있고, mixed 는 n 이 41–115 로 작으며 분해능이 1ms 다
- **mixed 에서는 투표 꼬리(p99 141.7 → 5.3ms)와 WALWrite 대기 샘플(27/14/32 → 0/0/5)이 함께 줄었다.**
  - live GROUP BY 30/s 가 사라져 postgres CPU 가 106% → 19% 로 내려간 것과 **같이 일어났다**
  - E4 쓰기 꼬리는 "원인 미분리"(계획서 §12)이고, 이 결과도 원인을 분리하지 않는다 — 함께 관측됐다고만 말한다
- **말할 수 없는 것**
  - MV 경로의 처리량 한계 값 (상태가 둘이고 원인이 미분리, k6 호스트 CPU 를 수집하지 않음)
  - 다음 병목이 앱 CPU 라는 단정
  - REFRESH 가 조회 p95 를 올린다는 인과
  - 실제 사용자 분포에서의 반영 지연 (측정 VU 1명, 회차당 32표본, 위상 균등 전제)
  - 클라우드 사양 · 1학기 수치와의 비교, mixed 와 read 의 랭킹 수치 비교

### 이상치 · 설명 안 되는 관측

1. **read 에서 nginx CPU 와 처리량이 약 60초 주기로 두 상태를 오간다 (세 회차 모두, analyst 발견, 메인 재현).**
   - run1 의 4초 단위 nginx 초당 요청 수와 nginx CPU (`nginx_access.log.gz` · `docker_stats.csv`):
     - 0–24초: 1,084–1,150 RPS · nginx 507–533%
     - 28–40초: 1,729–2,163 RPS · nginx 73–84%
     - 44–88초: 1,291–2,103 RPS · nginx 362–495%
     - 92–104초: 1,923–2,201 RPS · nginx 71–108%
     - 108–116초: 1,618–1,876 RPS · nginx 367–389%
   - 상태별 평균 (analyst): nginx > 300% 구간 1,448 / 1,509 / 1,392 RPS, < 150% 구간 2,055 / 2,096 / 1,964 RPS
   - **원인 후보 (미검증):** nginx → 앱 upstream 에 keepalive 가 없어(`nginx/nginx.conf` upstream 블록) 요청마다 새 TCP 연결을 연다
     - 측정 뒤 읽은 nginx 컨테이너 값: `ip_local_port_range` 32768–60999 (28,232개 × upstream 2개) · `tcp_tw_reuse` 2(루프백에만) · `tcp_fin_timeout` 60
     - 2,100 RPS 면 약 27초 안에 출발 포트가 TIME_WAIT 로 찬다. 그러면 연결마다 포트 탐색 비용이 커져 nginx CPU 가 오르고 처리량이 떨어진다
     - TIME_WAIT 가 60초 뒤 풀리면 좋은 상태로 돌아간다 — 관측된 주기와 맞는다
     - 소켓 상태(TIME_WAIT 수)는 수집하지 않았으므로 원본으로 확인되지 않는다
   - nginx 설정은 1학기부터 같은 측정 환경이라 이 실험에서 바꾸지 않았다
   - smoke(400 VU · 30s)에서도 같은 현상이 보였다 (RPS 1,160 / 1,117 / 685, nginx 68–389%)
2. **병목 예측이 빗나갔다** — A1 은 두 앱 모두 90% 이상으로 예측했으나 실측은 74.6 / 74.5% 다. 이상치 1 의 나쁜 상태가 평균을 끌어내렸다
3. **W4 가 예측(±3%) 밖이다** — 30.53 (E4 대비 −6.9%), W3 −48%
   - 투표 1건의 쿼리 · 인덱스는 E4 와 같다. INSERT calls 차이(24,034 vs 24,122)는 측정 VU 간격 때문이지만, 호출당 hit 수 차이는 설명되지 않는다
   - 랭킹 쿼리가 votes 를 읽지 않으면서 버퍼 · 잠금 경합이 줄었다는 것이 후보지만, 확인하지 않았다
4. **REFRESH 소요가 read 에서 약 4배 길다** — refresh_log 기준 read 164–183ms, mixed 38–40ms
   - read 의 CPU 경합(앱 · postgres · nginx 합이 8 vCPU 근처)이 후보다
   - refresh_log 와 pgss 의 차이도 read 에서만 크다 (read 약 37ms, mixed 약 1ms). 앱 이벤트 루프 지연이 후보다 — 둘 다 미분리
5. **REFRESH 버퍼 적중률이 회차마다 다르다**
   - read 0.62 / 0.99 / 1.00 — run1 은 재시작 뒤 콜드 캐시라는 설명이 가능하다 (client backend reads 37,405 → 784 → 0, `pg_stat_io.csv`)
   - mixed 0.91 / 0.87 / 0.61 — run3 만 낮은 이유는 설명되지 않는다
6. **mixed run1 · run2 에서 주기당 2회 REFRESH 했다** — 카드가 예상한 경우다 (무효 아님). REFRESH 비용이 회차마다 최대 2배까지 다르다 (G1 calls 83 / 81 / 41)
7. **mixed O1 "REFRESH 중" n 이 115 / 97 / 41 이다** — 카드 예상(100–200)보다 작다. REFRESH 가 약 38ms 로 주기의 약 1.3% 라서 그렇다. run3 의 p95 · p99 는 신뢰하기 어렵다
8. **autovacuum worker 의 `pg_stat_io` hits 가 E4 의 552–642 에서 E7a 의 5,521–7,697 로 늘었다** (read · mixed 모두)
   - MV · REFRESH 임시 테이블의 카탈로그 정리가 후보다. mixed 끝 MV 는 autovacuum 3회 · n_dead_tup 0 이었다 (동등성 #3). 확인하지 않았다
9. **(기록) E4 는 RANKING_SOURCE 분기 코드(`6f3d03c`)가 들어오기 전 커밋(`cd4d06c`)에서 측정됐다.** 비교 대상은 분기 이전 코드의 live 경로다. E7-CODE 가 live 경로 SQL 을 바꾸지 않은 것은 E7-CODE 수용 때 검사로 확인됐다

## 판정 대조

| 항목 | 메인 | analyst | 대조 |
|---|---|---|---|
| 유효성 | read · mixed 유효 | 같음 | 일치 |
| H(읽기) | 지지 (R1 +2,196%, R2 −95.56%, 비겹침), 크기 예측 맞음 | 같음 | 일치 |
| 병목 이동 | 그 밖 — 앱 밖 미분리, 예측 빗나감 | 같음 + 두 상태 교대 발견 | 일치. 두 상태 교대는 메인이 run1 4초 단위로 재현했다 (이상치 1) |
| H(반영) | 지지 (세 회차 [Ŵ ± 200] 안, 최대 상한 이하, unreflected 0) | 같음 | 일치 (Ŵ · 구간 값 같음) |
| H(쓰기) | 기록: X1 · CPU 예측 맞음, W4 빗나감 | 같음 | 일치 |
| 동등성 #1–#3 | 통과 (메인 psql) | 원본이 결과 폴더 밖이라 판정 불가 | 메인 조회 출력을 이 notes 에 옮겼다 |
| 수치 | — | — | 회차값 · 중앙값 · 편차 · Ŵ · O1 · O2 모두 같다 |

## 계획 변경

없음. 카드 그대로 실행했다. (참고: 브리핑 결정 2 의 "read `limit=10`" 은 카드 단계에서 `limit=5` 로 바로잡았다 — 카드 "테스트")

## 누적 결정 (제안)

- **누적하지 않는다** — 카드 누적 기준. E7a 와 E7b 는 서로 대안이다 (계획서 §5). E7b 의 기준은 E4 그대로다
- 이 세션은 `perf/bases/` 를 만들지 않는다
- 측정이 끝난 뒤 kbo_db 에는 `ranking_mv` 가 남아 있고, 앱은 `RANKING_SOURCE=mv` 상태다 — 다음 실험의 run_experiment 리셋 · 재생성이 되돌린다
- 다음 실험(E7b)에 영향을 주는 관측 (보고서 6절로 올린다):
  - read RPS 가 크게 오르면 nginx → 앱 연결 처리(이상치 1)가 처리량과 편차를 정한다. E7b 도 랭킹이 가벼워지는 실험이라 같은 일이 생길 가능성이 크다. E7a 와 E7b 의 read RPS 를 비교할 때 이 상태 교대를 함께 봐야 한다
  - mixed 투표 지연을 비교할 기준선: E4 와 함께 E7a(REFRESH 있음 · live 랭킹 없음)도 나란히 두면 E7b 의 쓰기 비용(트리거)을 더 잘 볼 수 있다
