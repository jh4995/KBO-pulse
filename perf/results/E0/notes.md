# E0 결과 — 기준선 측정: 현재 설정 그대로 (read + mixed)

판정에 쓴 결과 폴더:
- read: `perf/results/E0/20261118T013340Z/` (재측정 — 아래 "무효 실행")
- mixed: `perf/results/E0/20261118T011708Z/`
- 무효 실행 (남겨 둔다): `perf/results/E0/20261118T010836Z/` (read, p50 편차 17.6% > 10%)

모든 실행: 커밋 `20f001a`, `git.dirty = false`, 카드 sha256 `f6a4d1fe…893dbc` (= 커밋 `12ab6be` 의 card.md), k6 v2.3.0, `REDIS_ENABLED=false`.
기준 실험 없음 (E0 가 기준선) — "기준 대비 변화" 칸은 없다.

## 결과 표

편차 = (최대 − 최소) / 중앙값. 칸 출처는 해당 폴더의 `run<n>/` 파일.

### read — `20261118T013340Z` (400 VU closed · 2분 × 3 · 워밍업 30초)

| 지표 | run1 | run2 | run3 | 중앙값 | 편차 | 출처 |
|---|---|---|---|---|---|---|
| 랭킹 RPS (`http_reqs.rate`) | 58.79 | 59.05 | 58.64 | **58.79** | **0.70%** | `k6_summary.json` |
| 랭킹 p50 ms | 6,700.9 | 6,700.9 | 6,701.3 | **6,700.9** | **0.01%** | `k6_summary.json` `http_req_duration.med` |
| 랭킹 p95 ms (기록) | 8,084.6 | 9,102.8 | 7,799.5 | 8,084.6 | 16.1% | 〃 `p(95)` |
| 랭킹 p99 ms (기록) | 8,401.3 | 9,502.6 | 8,183.5 | 8,401.3 | 15.7% | 〃 `p(99)` |
| 랭킹 평균 ms (참고) | 6,519.5 | 6,500.5 | 6,535.7 | 6,519.5 | 0.54% | 〃 `avg` |
| 실패율 (`ranking_failed`) | 0 | 0 | 0 | 0 | — | 〃 |
| 요청 수 | 7,456 | 7,467 | 7,434 | 7,456 | — | 〃 `http_reqs.count` |
| postgres CPU 평균 / 최대 | 200.4 / 209.8% | 199.5 / 205.8% | 200.4 / 210.7% | 200.4% | — | `docker_stats.csv` kbo-postgres |
| postgres 메모리 평균 / 최대 MiB | 150.1 / 153.3 | 150.0 / 154.4 | 150.5 / 154.8 | 150.1 | — | 〃 |
| app-1 CPU 평균 · 메모리 평균 | 5.5% · 37.8MiB | 4.6% · 38.3MiB | 4.7% · 38.5MiB | — | — | 〃 kbo-app-1 |
| app-2 CPU 평균 · 메모리 평균 | 5.2% · 38.2MiB | 5.0% · 38.3MiB | 4.9% · 38.4MiB | — | — | 〃 kbo-app-2 |
| 랭킹 서버 실행시간 mean ms | 632.6 | 625.7 | 634.9 | 632.6 | — | `pgss.csv` 랭킹 행 `mean_exec_time` |
| lock_wait (samples · lock_sessions) | 123 · 0 | 123 · 0 | 123 · 0 | — | — | `manifest.json` `runs[].lock_wait` |
| docker_stats_ms 평균 | 2,178.6 | 2,200.0 | 2,167.2 | — | — | `manifest.json` `runs[].docker_stats_ms` |

- `http_reqs.rate` 는 count / `test_run_duration_ms`(약 126.8초 — 첫 반복 시차 약 4초와 종료 구간 포함)다. count / 120초로는 62.13 · 62.23 · 61.95. 실험 간 비교는 같은 정의라 유효하고, 절대값을 인용할 때는 이 정의를 붙인다
- `explain.txt` (측정 뒤 무부하 1회): `Parallel Index Scan using idx_votes_game` → Hash Join(players Seq Scan) → Partial HashAggregate → Gather Merge → top-N heapsort. Buffers `shared hit=1608`, read 없음. Workers Launched 1. Execution Time 25.2ms

### H1 판정 지표 (read `20261118T013340Z`)

| 기호 | 지표 | run1 | run2 | run3 | 기각 기준 | 출처 |
|---|---|---|---|---|---|---|
| — | 랭킹 pgss 행 수 · calls vs k6 count | 1 · 7,456 = 7,456 | 1 · 7,467 = 7,467 | 1 · 7,434 = 7,434 | 1행 · 차이 ≤ 1% | `pgss.csv` · `k6_summary.json` |
| M1 | 랭킹 적중률 hit / (hit + read) | 10,844,652 / 0 → **100%** | 10,861,851 / 0 → **100%** | 10,813,015 / 0 → **100%** | K1 < 99% | `pgss.csv` |
| M2 | relation reads (client backend + background worker) | **98** | **0** | **0** | K2 > 1,605 | `pg_stat_io.csv` |
| — | autovacuum relation reads (기록) | 0 | 0 | 0 | — | 〃 |
| M3 | kbo-postgres BlockIO 읽기 증가 | 0B → 0B = **0B** | **0B** | **0B** | K3 > 13.1MB | `docker_stats.csv` |
| M4 | postgres CPU 회차 평균 | **200.4%** | **199.5%** | **200.4%** | K4 < 180% | 〃 |
| — | 180% 미만 샘플 | 0 / 39 | 0 / 39 | 0 / 39 | — | 〃 |
| — | hit / call | 1,454.5 | 1,454.6 | 1,454.5 | — | `pgss.csv` |
| — | wait IO 행 · DataFileRead | 5 · 0 | 2 · 0 | 1 · 0 | 보조 | `wait_events.csv` (IO 는 모두 DSMAllocate) |

- run1 의 M2 98블록은 랭킹 행 read 가 0이라 랭킹 몫이 아니다. smoke(`_smoke/E0/20261105T155341Z`) run1 의 166 과 같은 "재시작 뒤 첫 회차" 양상

### mixed — `20261118T011708Z` (투표 200/s + 랭킹 30/s · 2분 × 3 · 회차마다 리셋 · 워밍업 30초)

| 지표 | run1 | run2 | run3 | 중앙값 | 편차 | 출처 |
|---|---|---|---|---|---|---|
| 투표 p50 ms | 3.182 | 3.243 | 3.194 | **3.194** | **1.89%** | `k6_summary.json` `vote.med` |
| 투표 p95 ms (기록) | 4.880 | **19.978** | 4.850 | 4.880 | — | 〃 `vote.p(95)` |
| 투표 p99 ms (기록) | 11.59 | **97.79** | 14.19 | 14.19 | — | 〃 |
| 랭킹 p50 ms | 20.614 | 21.084 | 20.867 | **20.867** | **2.26%** | 〃 `ranking.med` |
| 랭킹 p95 ms (기록) | 25.61 | **64.36** | 25.83 | 25.83 | — | 〃 |
| 랭킹 p99 ms (기록) | 42.69 | **232.95** | 42.81 | 42.81 | — | 〃 |
| 투표 수 · 도착률 | 24,001 · 200.00/s | 24,001 · 200.00/s | 24,001 · 199.97/s | — | — | 〃 |
| 랭킹 수 · 도착률 | 3,600 · 30.00/s | 3,600 · 30.00/s | 3,601 · 30.00/s | — | — | 〃 |
| 실패율 투표 / 랭킹 | 0 / 0 | 0 / 0 | 0 / 0 | — | — | 〃 · `manifest.json` `runs[]` |
| `vote_status` · `vote_fail_codes` | {201: 24001} · {} | 〃 | 〃 | — | — | 〃 |
| dropped 투표 / 랭킹 · load_out_of_range | 0 / 0 · 0 | 0 / 0 · 0 | 0 / 0 · 0 | — | — | 〃 |
| vus_peak | 22 | 34 | 23 | — | — | 〃 |
| 반영 지연 `lag_request_ms` 평균 / 최대 | 0.025 / 1 | 0.017 / 1 | 0.017 / 1 | — | — | 〃 `reflect_lag` |
| `first_poll / samples` · 미반영 | 120/120 · 0 | 120/120 · 0 | 120/120 · 0 | — | — | 〃 |
| `resolution_ms` 평균 / 최대 | 0.025 / 1 | 0.017 / 1 | 0.017 / 1 | — | — | 〃 |
| `lag_response_ms` 평균 / 최대 (기록) | 23.7 / 52 | 32.7 / 284 | 24.6 / 113 | — | — | 〃 |
| 1561 시작 → 끝 · consistent | 200,000 → 224,121 · true | 〃 | 〃 | — | — | `manifest.json` `runs[]` |
| 락 대기 (samples · lock_sessions) | 116 · 0 | 116 · 0 | 116 · 0 | — | — | `manifest.json` `runs[].lock_wait` |
| postgres CPU 평균 / 최대 | 121.0 / 133.7% | 130.0 / **198.8%** | 121.4 / 133.5% | 121.4% | — | `docker_stats.csv` |
| postgres 메모리 평균 / 최대 MiB | 64.1 / 125.4 | 84.7 / 142.8 | 65.9 / 129.8 | 65.9 | — | 〃 |
| 랭킹 행 적중률 | 100% (read 0) | 100% | 100% | — | — | `pgss.csv` |
| 랭킹 행 calls (랭킹 + 측정 VU 폴링) | 3,721 | 3,721 | 3,722 | — | — | 〃 |

- 반영 지연 ≈ 0 은 DB live 경로에서 구조상 나오는 값이다 — 측정기 자체 검증이지 E0 의 성과가 아니다

### 블룸 필터 조건부 검토의 기준값 (계획서 §9) — mixed `pgss.csv`

| 회차 | 중복 확인 `SELECT EXISTS( SELECT $3 FROM votes WHERE game_id = $1 AND user_id = $2 )` total_exec_time | kbo_db 전체 total_exec_time | 비중 |
|---|---|---|---|
| run1 | 817.5ms (calls 24,121, mean 0.034ms) | 77,551ms | **1.05%** |
| run2 | 863.3ms (calls 24,121, mean 0.036ms) | 100,220ms | **0.86%** |
| run3 | 846.9ms (calls 24,121, mean 0.035ms) | 80,306ms | **1.05%** |

- 같은 회차 랭킹 쿼리 비중 93.3 · 92.8 · 91.9%, `INSERT INTO votes` 4.3 · 5.0 · 5.4%

### votes 테이블 · 인덱스 크기 — read 측정 직후 · mixed 전 읽기 전용 조회

조회 시각 2026-11-18 01:17:02 UTC (read 무효 실행 `20261118T010836Z` 직후 — 이 실행은 read 라 votes 를 바꾸지 않는다. 재측정도 같은 리셋 상태에서 시작한다: 인덱스 크기가 manifest 와 같다).

```sql
-- docker exec kbo-postgres psql -U kbo_user -d kbo_db -c "..."
select now() as queried_at;
select c.relname, c.relkind, pg_relation_size(c.oid) as bytes, pg_size_pretty(pg_relation_size(c.oid)) as size
from pg_class c where c.relname in ('votes','idx_votes_game','idx_votes_player','uidx_user_game','votes_pkey') order by c.relkind desc, c.relname;
select pg_size_pretty(pg_table_size('votes')) as table_size, pg_size_pretty(pg_indexes_size('votes')) as indexes_size, pg_size_pretty(pg_total_relation_size('votes')) as total, pg_total_relation_size('votes') as total_bytes;
select count(*) as votes_1561 , count(distinct (ctid::text::point)[0]) as heap_blocks_1561 from votes where game_id=1561;
show shared_buffers;
```

```
          queried_at
------------------------------
 2026-11-18 01:17:02.14596+00

     relname      | relkind |  bytes   |  size
------------------+---------+----------+---------
 votes            | r       | 52183040 | 50 MB
 idx_votes_game   | i       |  6479872 | 6328 kB
 idx_votes_player | i       |  6619136 | 6464 kB
 uidx_user_game   | i       | 31473664 | 30 MB
 votes_pkey       | i       | 22487040 | 21 MB

 table_size | indexes_size | total  | total_bytes
------------+--------------+--------+-------------
 50 MB      | 64 MB        | 114 MB |   119283712

 votes_1561 | heap_blocks_1561
------------+------------------
     200000 |             1275

 shared_buffers
----------------
 128MB
```

- 카드 사전 근거(보정 실행 뒤, 1561 = 224,121)의 heap 51MB · 합계 117MB · 1561 블록 1,452개보다 작다 — 리셋 상태(1561 = 200,000)라서다

## 유효성

| 조건 (카드 · experiment-protocol §4) | read `013340Z` | mixed `011708Z` | 근거 |
|---|---|---|---|
| base E0 · applies [] · pg_conf base · git.dirty false | PASS | PASS | `manifest.json` |
| card.checked true · sha256 = 커밋된 카드 | PASS | PASS | 〃 `card` |
| shared_buffers 128MB (base.conf) · pgss track all · preload | PASS | PASS | 〃 `show` |
| work_mem 4MB · effective_cache_size 4GB · random_page_cost 4 · max_parallel_workers_per_gather 2 · jit on · max_connections 100 | PASS | PASS | 〃 `show` (max_connections 의 source 는 default 가 아니라 initdb 의 postgresql.conf — 값은 같다) |
| pending_restart 0 · pg_file_settings 오류 0 | PASS | PASS | 〃 |
| votes 인덱스 4개 (템플릿 그대로) | PASS | PASS | 〃 `votes_indexes` · `runs[].votes_indexes` |
| 자원 제한 (postgres 2CPU/2GiB, app · redis 1CPU/512MiB, swap = memory) | PASS | PASS | 〃 `resources.inspect` |
| REDIS false (요청 · app-1 · app-2) · FLUSHALL OK | PASS | PASS | 〃 `redis_enabled` |
| k6 v2.3.0 | PASS | PASS | 〃 `k6_version` |
| kbo-* 외 컨테이너 없음 · 모니터링 정지 | PASS | PASS | 〃 `running_containers` · `monitoring_stopped` |
| 세 회차 valid (health 전후 · k6 exit 0 · 실패율 ≤ 1%) | PASS | PASS | 〃 `runs[]` |
| read: 1561 리셋 직후 200,000 · postmaster 동일 | PASS | — | 〃 |
| read: stagger_ms 10 · conn_error_sleep_ms 100 (수동) · conn_failed | PASS · 0 / 0 / 0 | — | `run<n>/k6_summary.json` |
| mixed: 회차마다 1561 시작 200,000 · 투표 실패율 ≤ 1% · dropped 0 | — | PASS | `manifest.json` `runs[]` |
| 재현성 (편차 ≤ 10%) | RPS 0.70% · p50 0.01% PASS | 투표 p50 1.89% · 랭킹 p50 2.26% PASS | `k6_summary.json` |
| H1 전제 (랭킹 행 1개 · calls = count) | PASS (차이 0) | — | `pgss.csv` · `k6_summary.json` |

**판정: read `013340Z` · mixed `011708Z` 유효.** mixed manifest 의 `show` 는 마지막 회차 값만 있다 (회차별 SHOW 는 직접 확인 불가 — 같은 base.conf 로 재생성).

### 무효 실행 — read `20261118T010836Z`

- 유효성 키는 모두 PASS 였고, 재현성만 FAIL 이었다:
  - 랭킹 p50 6,994.2 · 5,817.0 · 6,695.8ms → 편차 **17.58%** (> 10%)
  - RPS 56.26 · 58.55 · 58.62 → 편차 4.02% (통과)
- 원인 조사 (nginx 요청 단위 로그):
  - 출처: `docker logs -t kbo-nginx` 의 `upstream=… response_time=…` 줄, 회차 구간(`runs[].started_at ~ ended_at`)의 랭킹 요청
  - 결과 폴더 밖 원본이다 — nginx 컨테이너를 다시 만들면 사라진다

  | 실행 · 회차 | app .4 n · p50 | app .5 n · p50 | 전체 p50 | 전체 평균 (k6) |
  |---|---|---|---|---|
  | 010836Z run1 | 3,559 · 6.50s | 3,556 · 7.51s | 6.99s | 6.82s |
  | 010836Z run2 | 3,704 · **4.09s** | 3,708 · **9.31s** | 5.81s | 6.55s |
  | 010836Z run3 | 3,705 · 5.41s | 3,705 · 7.99s | 6.69s | 6.55s |
  | 013340Z run1 | 3,728 · 6.00s | 3,728 · 7.47s | 6.70s | 6.52s |
  | 013340Z run2 | 3,731 · 5.20s | 3,736 · 7.98s | 6.70s | 6.50s |
  | 013340Z run3 | 3,718 · 7.00s | 3,716 · 6.39s | 6.70s | 6.54s |

  - nginx round robin 이 요청 수는 두 app 에 반씩 맞춘다. 하지만 포화된 closed 400 VU 가 두 app 대기열(각 풀 max 20, `server/src/config/db.js:9`)에 어떻게 나뉘는지는 고정하지 않는다
  - 그래서 회차마다 app 별 지연이 다르게 벌어지고(쏠림 방향도 바뀐다 — 013340Z run3), 분포가 두 봉우리가 된다. 그 사이에 걸린 중앙값이 흔들린다
  - 평균(Little 법칙 400 / RPS 에 묶임)과 DB 실행시간(pgss mean 663 · 630 · 632ms)은 안정적이었다 — DB 쪽 재현성 문제가 아니다
- 사용자 결정 (2026-11-18): 원인을 고치지 않고 read 만 새 스탬프로 재측정 → `013340Z` 가 통과
- **원인은 남아 있다.** 재측정 run 들도 app 별 쏠림이 있다(5.20s 대 7.98s). 쏠림이 첫 실행 run2 만큼 크지 않아 통과한 것이다
  - 013340Z 의 p50 세 값이 0.5ms 안에 모인 것은 nginx 로그(6.697 · 6.698 · 6.699s)로도 확인된 실측값이다
  - p50 이 구조적으로 고정돼 있다는 근거는 없다 — 010836Z run2 에서 쏠림이 클 때 5.81s 로 움직였다. 이 수렴은 우연이 섞인 것으로 본다

## 가설 판정

**H1: 지지.** (read `013340Z`, 세 회차 모두)
- K1: M1 = 100% · 100% · 100% (≥ 99%) → 해당 없음
- K2: M2 = 98 · 0 · 0 (≤ 1,605) → 해당 없음
- K3: M3 = 0B · 0B · 0B (≤ 13.1MB) → 해당 없음
- → 1학기 전제(votes 가 shared_buffers 를 넘어 디스크 I/O)는 이 상태에서 성립하지 않는다
- E2 브리핑용 구분: "K1 · K2 는 있으나 K3 없음"(OS 페이지 캐시가 미스를 받음) 유형이 **아니다** — shared_buffers 미스 자체가 없다

**CPU 병목 (K4): 지지.** M4 = 200.4 · 199.5 · 200.4% (≥ 180%), 117개 샘플 중 180% 미만 0개.

무효 실행 `010836Z` 의 같은 지표도 방향이 같다 (판정에는 쓰지 않음):
- M1 100% × 3 · M2 98 / 0 / 0 · M3 0B × 3 · M4 195.2 / 194.9 / 195.7%

## 해석

말할 수 있는 것:
- 이 로컬 상태(shared_buffers 128MB · 리셋 시드 · 400 VU closed)에서 랭킹 조회가 건드리는 블록(호출당 약 1,455)은 모두 shared_buffers 안에 있었다
  - pgss 랭킹 행 read 0 × 3, `explain.txt` read 0
  - 1561 heap 블록 1,275개 + `idx_votes_game` 6.3MB 로, 128MB 보다 훨씬 작다 (위 votes 크기 조회)
- 같은 구간 postgres CPU 는 2 vCPU 한도에 붙어 있었고, app CPU 는 약 5% 였다 — 병목은 DB CPU 다 (`docker_stats.csv`)
- 랭킹 서버 실행시간(약 630ms)은 무부하 EXPLAIN(25ms)의 약 25배다
  - 동시 active 랭킹 쿼리는 평균 약 37개, 최대 40 (= 앱 풀 20 × 2, `wait_events.csv` — analyst 집계)
  - CPU 2개를 약 37개 쿼리가 나눠 쓰는 대기다
- 클라이언트 p50 6.7s ≈ 400 / RPS — closed 부하에서 대기열 시간이 p50 을 지배한다 (카드 해석 주의와 같다)
- mixed 에서도 랭킹 적중률 100%, 중복 확인 쿼리의 DB 시간 비중 약 1% (블룸 필터로 줄일 수 있는 몫의 상한이 이 정도다)

말할 수 없는 것:
- "CPU 를 쓰는 것이 GROUP BY 집계다" — CPU 프로파일이 없다. Hash Join · 병렬 조율 · 프로세스 경합과 나누지 못한다
- RPS 59 가 순수 DB 한계인지 — 동시 쿼리 상한 40(앱 풀)이 겹쳐 있다. CPU 가 포화라 풀을 늘려도 처리량이 늘 가능성은 작지만 분리하지 않았다
- 부하 중 실행 계획이 EXPLAIN 과 같은지 — 부하 중 parallel worker 는 평균 약 5개(최대 7)뿐이어서, 대부분의 실행이 worker 없이 돌았을 수 있다 (hit/call 1,454.5 vs EXPLAIN 1,608, 미검증)
- 클라우드에서도 디스크 읽기 0 이라는 것 — BlockIO 0B 는 WSL2 VM 페이지 캐시 영향일 수 있다. M1 = 100% 는 OS 캐시 앞 단계라 환경 영향을 덜 받는다
- 1학기 수치와의 비교 · read 와 mixed 랭킹 수치의 비교 · 락 대기 0 을 "경합 없음"으로 단정하는 것 (1초 샘플)

이상치 (판정에 영향 없음, 원인 미확정):
- **mixed run2 꼬리 지연**
  - 투표 p95 20.0ms(다른 회차 약 4.9) · 랭킹 p99 233ms(약 42.8) · vus_peak 34 · postgres CPU 최대 198.8%
  - 같은 회차에 LWLock WALWrite 대기 36건(run1 2건 · run3 0건, `wait_events.csv`), 01:23 무렵 회차 중간의 postgres 프로세스 수 재증가(`docker_stats.csv` pids)
  - 회차 시작 때 pids 46–49 는 세 회차에 공통(풀 채움)이고, 중간 재증가만 run2 고유다
  - 표 4 의 "쓰기 영향" 칸은 중앙값과 함께 이 회차를 병기한다
- **read p95 · p99 회차 편차 16%** (기록 지표) — 위 app 별 쏠림과 같은 원인으로 본다 (013340Z run2 의 쏠림이 가장 크다)

## 판정 대조

analyst 두 번:
- 1차: read `010836Z` + mixed `011708Z`
- 2차: read `013340Z` — 카드 · 결과 폴더 경로와 FIX-READ-CONNBURST 수동 확인만 넘겼다

메인 세션은 같은 원본에서 따로 계산했다 (scratchpad 스크립트).

| 항목 | analyst | 메인 | 일치 |
|---|---|---|---|
| read 010836Z 유효성 | 무효 (p50 편차 17.58%) | 무효 (17.58%) | 일치 |
| read 010836Z H1 | 판정 불가 (무효 측정). K1–K4 숫자는 해당 없음 | 판정 불가 (같은 이유) | 일치 |
| mixed 011708Z 유효성 · 편차 | 유효 · 1.89% / 2.26% | 유효 · 1.89% / 2.26% | 일치 |
| 블룸 필터 비중 | 1.0542 / 0.8614 / 1.0546% | 1.05 / 0.86 / 1.05% | 일치 |
| read 013340Z 유효성 · 편차 | 유효 · RPS 0.70% · p50 0.0069% | 유효 · 0.70% · 0.01% | 일치 |
| H1 · K4 | 지지 · 지지 | 지지 · 지지 | 일치 |
| M1–M4 회차별 값 | 100% · 98/0/0 · 0B · 200.43/199.53/200.43% | 같다 | 일치 |

다른 점과 해소:
1. **010836Z p50 편차의 원인**
   - analyst: "분포가 넓어졌다, 원본만으로 원인 미확정"
   - 메인: 결과 폴더 밖의 nginx 로그로 app 별 쏠림을 확인 (위 표)
   - 충돌이 아니라 메인이 원본을 하나 더 봤다
2. **analyst 1차가 지적한 카드 문구 충돌**
   - 카드: "이 판정은 E0 유효성과 별개다"
   - protocol §4: 편차는 유효성 조건이다
   - 메인 해석: 카드 문장은 H1 결과가 E0 유효성을 좌우하지 않는다는 뜻이고, 무효 측정으로 H1 을 판정해도 된다는 뜻이 아니다
   - 결론(판정 불가 → 재측정)은 같았고, 재측정으로 해소됐다
3. **analyst 2차의 이상치 "p50 세 값이 0.46ms 안"**
   - analyst 는 p50 을 고정하는 구조적 요인이 있을 수 있다고 봤다
   - 메인: nginx 로그로 실측값임을 확인했다(6.697 · 6.698 · 6.699s). 010836Z run2 에서 p50 이 움직였으므로 구조적 고정 근거는 없다

## 계획 변경

1. **read 부하의 첫 연결 시차** (FIX-READ-CONNBURST, `20f001a`) — 카드 등록(`12ab6be`) 뒤의 측정 경로 변경
   - read 부하는 첫 반복 전 VU 별 시차 10ms(400 VU → 약 4초)와 연결 실패 뒤 100ms 대기를 쓴다
   - 시차 구간은 집계에서 빼지 않아 read RPS · p50 절대값에 조금 들어간다 (2분 회차의 약 3%, 모든 실험 동일)
   - 카드의 "VU 400(closed, constant-vus)"는 그대로다
   - 유효성에 수동 확인을 더했다: 회차마다 `stagger_ms = 10` · `conn_error_sleep_ms = 100` (위 유효성 표)
2. **read 재측정** — 첫 read 실행 `010836Z` 가 p50 편차 17.58% 로 무효
   - 사용자 결정으로 원인(nginx round robin + 두 app 대기열 쏠림)은 고치지 않고 read 만 재측정했다 (`013340Z`)
   - mixed 는 다시 재지 않았다 — read 와 독립이고 유효했다
   - 실행 순서는 read(무효) → votes 크기 조회 → mixed → read(재측정)이다. 카드의 "read 먼저, 그다음 mixed" 와 다르다
     - read 는 실험 시작 때 리셋 · postgres 재생성부터 하므로 앞선 mixed 의 상태를 물려받지 않는다 (`votes_1561_after_reset = 200000`, 인덱스 크기 = 리셋 직후 값)

## 누적 결정 (제안)

- E0 는 변경이 없으므로 다음 실험(E2)의 기준 상태 = **E0 (`perf/bases/E0.list` 빈 목록)** 그대로. 새 기준 목록 파일을 만들지 않는다
- E2 비교에 쓰는 E0 기준값 = read `013340Z` · mixed `011708Z`
- 확정은 오케스트레이션 세션이 한다
