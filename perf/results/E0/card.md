# E0 — 기준선 측정: 현재 설정 그대로 (read + mixed)

- 기준 상태: E0 — `perf/bases/E0.list` 빈 목록. 누적된 변경 없음.
  E0 전에 측정 대상 경로를 바꾼 변경(PREP-1 ~ FIX-MIXED-READRATE)은 `perf/README.md` §2 표에 있다
- 바꾸는 변수: 없음 (기준선). 같은 기준 상태를 테스트 두 종류로 잰다 — read 먼저, 그다음 mixed
- 적용물: 없음 — `perf/pg/E0.conf` · `perf/sql/experiments/E0.sql` 을 만들지 않는다 (manifest `applies = []`, `pg_conf = base`)
- 실행 (사용자 승인 후, 순서대로 두 번):
  1. `bash perf/scripts/run_experiment.sh E0 --base E0`  (read)
  2. `bash perf/scripts/run_experiment.sh E0 --base E0 --test mixed`
  - `REDIS_ENABLED=false`(기본값). 부하 env 는 모두 기본값이고 실행 환경에 부하 env 를 남기지 않는다
  - 결과 폴더는 실행마다 `perf/results/E0/<UTC 스탬프>/` 로 따로 생긴다. notes.md 는 판정에 쓴 read 폴더 · mixed 폴더를 둘 다 가리킨다
- 테스트:
  - read — `perf/k6/ranking.js`, VU 400(closed, constant-vus) · 2분 × 3, 워밍업 30초,
    `GET /api/vote/1561/ranking?limit=5`. 준비(리셋 · postgres 재생성 · 앱 재생성)는 실험 시작 때 한 번
  - mixed — `perf/k6/mixed_1561.js`, 2분 × 3:
    - 투표 고정 도착률 200/s (투표 VU pre = max = 1,000, 유저 200,001–299,000, P 를 뺀 21명)
    - 랭킹 고정 도착률 30/s (limit=5, 랭킹 VU pre = max = 150)
    - 반영 지연 측정 VU 1개 (P = 806, 유저 299,001–300,000, PROBE_TIMEOUT 30s)
    - 회차마다 리셋 → 재생성 → 워밍업 30초(랭킹만)
- 확인 수치 (db-tuning-plan.md 표 3 E0 행): 랭킹 RPS · p50/p95/p99 · 실패율, 혼합 테스트 시 투표 p50/p95, DB 컨테이너 CPU/메모리, 3회 측정 간 편차

## 가설 H1 — 1학기 원인 가설의 전제 점검 (read 에서만 판정)

- 가설: 현재 시드 · 설정(shared_buffers 128MB)에서 랭킹 쿼리가 건드리는 블록은 약 1,600개(≈ 12.5MB)이고,
  shared_buffers 안에 들어간다. 범위는 1561 행이 있는 heap 블록, `idx_votes_game` 의 1561 범위, players 다.
  따라서 워밍업 뒤 read 부하에서 랭킹 조회는 shared_buffers 밖에서 블록을 거의 읽지 않는다.
  병목은 I/O 가 아니라 매 요청 GROUP BY 집계의 CPU 다.
  곧 1학기 서술 "votes(139MB) 가 shared_buffers(128MB) 를 넘어 디스크 I/O 가 발생한다"의 전제가 이 상태에서 성립하지 않는다는 주장이다.
- 측정 전 근거 (사전 등록 시점의 사실):
  - 2026-11-18 읽기 전용 조회 (`kbo_db`, 보정 실행 뒤 상태 — 1561 = 224,121):
    votes heap 51MB · 인덱스 포함 117MB, `idx_votes_game` 6.6MB, 1561 행이 있는 heap 블록 1,452개(≈ 11MB)
  - 리셋 직후 votes 인덱스 크기 (smoke manifest `_smoke/E0/20261105T155341Z`):
    idx_votes_game 6,479,872 B · idx_votes_player 6,619,136 B · uidx_user_game 31,473,664 B · votes_pkey 22,487,040 B
  - smoke EXPLAIN (`_smoke/E0/20261104T061712Z/explain.txt`): `Parallel Index Scan using idx_votes_game` + top-N heapsort,
    Buffers `shared hit=1605`, read 없음
  - read smoke (`_smoke/E0/20261105T155341Z`, 10 VU · 10초 × 3):
    - 랭킹 pgss `shared_blks_read` 0, 랭킹 행 calls 469 · 467 · 469 = k6 `http_reqs.count`
    - `pg_stat_io` client backend reads 166 · 0 · 0 (run1 은 autovacuum worker 73 별도)
    - kbo-postgres BlockIO 읽기 0B
    - postgres CPU 회차 평균 160% · 158% · 151%, 랭킹 RPS 46 (본 측정 값이 아니다)
- 예측 (read 회차마다):
  - P1 랭킹 쿼리 버퍼 적중률 ≥ 99%
  - P2 shared_buffers 밖 relation 읽기 ≈ 0
  - P3 postgres 블록 장치 읽기 증가 ≈ 0
  - P4 postgres CPU 회차 평균 ≈ 한도 (2 vCPU = 200%)

### 판정 지표 정의 (모두 read 결과 폴더의 파일로 계산한다)

| 기호 | 지표 | 계산 | 출처 |
|---|---|---|---|
| M1 | 랭킹 버퍼 적중률 | 랭킹 행의 `shared_blks_hit / (shared_blks_hit + shared_blks_read)`. 랭킹 행 = query 에 `GROUP BY p.player_id, p.name, p.team_short` 가 든 행 | `run<n>/pgss.csv` |
| M2 | shared_buffers 밖 읽기 블록 수 | `object = relation` 이고 `backend_type ∈ {client backend, background worker}` 인 행의 `reads` 합. autovacuum 행은 따로 기록한다 | `run<n>/pg_stat_io.csv` |
| M3 | postgres 블록 장치 읽기 증가 | `name = kbo-postgres` 의 `block_io` 읽기 쪽(앞 값)에서 회차 마지막 샘플 − 첫 샘플. docker 단위는 10진(kB · MB · GB) | `run<n>/docker_stats.csv` |
| M4 | postgres CPU 회차 평균 | `name = kbo-postgres` 의 `cpu_perc` 평균 | `run<n>/docker_stats.csv` |

### 기각 조건 (회차 판정 — read 세 회차 각각에 적용)

- K1: M1 < 99% → 랭킹이 shared_buffers 밖에서 유의미하게 읽는다
- K2: M2 > 1,605 블록
  - 근거: 1,605 는 smoke EXPLAIN 에서 랭킹 1회가 건드린 버퍼 수다.
    2분 동안 수천 번 조회하면서 shared_buffers 밖에서 읽은 블록이 랭킹 1회분을 넘으면 유의미로 본다
  - smoke 관측치: 최대 166 (run1 한 번만 — 회차 시작 때 한 번 생기는 읽기로 보인다)
- K3: M3 > 13.1MB (= 1,605 × 8,192 B) → 실제 블록 장치 읽기가 유의미하다
- K4: M4 < 180% (한도의 90%) → "병목은 집계 CPU" 부분이 지지되지 않는다.
  K1~K3 의 I/O 판정과는 별개로 적는다

### 판정 (세 회차를 모은다)

| 결과 | 판정 |
|---|---|
| 세 회차 모두 K1 · K2 · K3 해당 없음 | **H1 지지** — 1학기 전제(버퍼 초과 → 디스크 I/O)는 이 상태에서 성립하지 않는다 |
| 어느 회차든 K1 · K2 · K3 중 하나라도 해당 | **H1 기각** — 1학기 전제가 유지된다 |

- 기각이면 어느 조건(K1 · K2 · K3)이 어느 회차에서 걸렸는지 notes.md 에 적는다.
  특히 "K1 · K2 는 있으나 K3 는 없음"(shared_buffers 미스를 OS 페이지 캐시가 받음)인지 구분해 적는다 — E2 브리핑의 근거다
- K4 는 위 판정과 따로 "CPU 병목: 지지 / 지지 안 됨"으로 적는다
- 보조 근거 (판정에 쓰지 않고 방향만 대조):
  - `explain.txt` 의 Buffers shared hit/read · votes 접근 경로 (smoke: Parallel Index Scan using idx_votes_game)
  - `run<n>/wait_events.csv` 의 `wait_event_type = IO` · `wait_event = DataFileRead` 행 수
- 이 판정은 E0 유효성과 별개다. 결과는 E2 브리핑의 근거이고, E0 는 E2 설계를 정하지 않는다

## 재현성 (완료 기준)

- 편차 = (최대 − 최소) / 중앙값 ≤ 10%, 세 회차 기준
  - read: 랭킹 RPS(`k6_summary.json` `http_reqs.rate`) · p50(`http_req_duration.med`)
  - mixed: 투표 p50(`vote.med`) · 랭킹 p50(`ranking.med`). 도착률 고정이라 RPS 는 편차 대상이 아니다
  - p95 · p99 는 기록만 한다 (값이 작아 상대 편차가 커진다 — 보정 smoke 투표 p95 약 5ms)
- 10% 를 넘으면 원인부터 찾는다 (experiment-protocol §1). 재측정은 새 스탬프 폴더에 하고, 무효 폴더도 남긴다

## 유효성 조건 (하나라도 어긋나면 그 실행은 무효 → 재측정)

공통 (read · mixed 각 manifest.json):

- 기준 · 적용 · 커밋 · 카드:
  - `base = "E0"` · `applies = []` · `pg_conf = "base"` · `git.dirty = false`
  - `card.checked = true` · `card.sha256` 이 커밋된 이 카드의 sha256
- `show`:
  - `shared_buffers` = 128MB (sourcefile `/etc/postgresql/exp/base.conf`)
  - `pg_stat_statements.track` = all · `shared_preload_libraries` = pg_stat_statements (둘 다 base.conf)
  - 나머지 기본값: `work_mem` 4MB · `effective_cache_size` 4GB · `random_page_cost` 4 · `max_parallel_workers_per_gather` 2 · `jit` on · `max_connections` 100
- 재시작 · 설정 파일 상태: `pending_restart_count = 0` · `file_settings_error_count = 0`
- votes 인덱스 (`votes_indexes` · 회차별 `runs[].votes_indexes`) = 템플릿 그대로 네 개:
  - `idx_votes_game` btree (game_id)
  - `idx_votes_player` btree (player_id)
  - `uidx_user_game` UNIQUE btree (user_id, game_id)
  - `votes_pkey` UNIQUE btree (vote_id)
- 자원 제한 (`resources.inspect`):
  - kbo-postgres nano_cpus 2e9 · memory = memory_swap = 2147483648
  - kbo-app-1 · kbo-app-2 · kbo-redis 각 nano_cpus 1e9 · memory = memory_swap = 536870912
- 실행 환경:
  - `redis_enabled.requested = false` · `app_env` app-1 · app-2 모두 "false" · `redis_flushall = "OK"`
  - `k6_version` 이 v2.3.0
  - `running_containers` 에 kbo-* 외 없음 · `monitoring_stopped` = [prometheus, grafana]
- 회차: 세 회차 모두 `runs[].valid = true` (health 전후 ok · k6 exit 0 · `ranking_failed_rate` ≤ 0.01)

read:
- `votes_1561_after_reset = 200000`
- 세 회차의 `runs[].postmaster_start_time` 이 같다 (회차 사이 재시작 없음)

mixed:
- 회차마다 `runs[].votes_1561_start = 200000`
- 회차마다 `runs[].vote_failed_rate` ≤ 0.01
- 회차마다 `vote_dropped_iterations = 0` · `ranking_dropped_iterations = 0`

H1 전제 (깨지면 측정은 유효해도 H1 판정 불가):
- read 회차마다 `pgss.csv` 에 랭킹 행이 정확히 하나
- 그 행의 `calls` 와 같은 회차 `k6_summary.json` `http_reqs.count` 의 차이가 count 의 1% 이내
  (read 는 랭킹 요청만 있다 — smoke 는 세 회차 모두 같았다. 회차 끝에 k6 가 끊은 요청은 서버에서 실행돼도 count 에 안 잡힐 수 있어 1% 를 둔다)

## 기록 (판정에 쓰지 않는다 — notes.md 에 출처와 함께)

- read
  - 랭킹 RPS · p50/p95/p99 · 실패율, postgres · app-1 · app-2 CPU / 메모리(회차 평균 · 최대)
  - M1~M4 회차별 값과 autovacuum reads, `explain.txt`, `runs[].lock_wait`, `docker_stats_ms`
- mixed
  - 투표 p50/p95/p99 · 실패율 · `vote_status` · `vote_fail_codes`
  - 랭킹 p50/p95/p99 · 실패율
  - 반영 지연 `lag_request_ms`(주값) · `first_poll / samples` · `resolution_ms` · 미반영 수
  - 락 대기 `runs[].lock_wait`, postgres CPU / 메모리, `votes_1561_consistent`, `vus_peak`, 랭킹 행 적중률
- 블룸 필터 조건부 검토의 기준값 (계획서 §9): mixed `pgss.csv` 에서 중복 확인 쿼리
  (`SELECT EXISTS( SELECT … FROM votes WHERE game_id = $1 AND user_id = $2 )`)의 `total_exec_time` 이
  kbo_db 전체 `total_exec_time` 에서 차지하는 비중 (회차별)
- votes 테이블 · 인덱스 크기 — read 측정 직후 · mixed 전에 읽기 전용 조회. `perf/results/` 에는 손으로 notes.md 만 쓸 수 있으므로
  조회 SQL 과 출력 · 조회 시각을 notes.md 에 그대로 옮겨 출처로 삼는다 (mixed 는 회차마다 리셋해 그 뒤 크기는 기준이 아니다)

## 해석 주의

- 1학기 수치(랭킹 p50 2,034ms 등)와 직접 비교하지 않는다 — 절차 · 데이터 · 자원 제한이 다르다 (`perf/README.md` §2)
- read 는 closed 400 VU 다. postgres CPU 가 포화면 p50 은 대기열 시간이 지배하고 RPS 와 독립이 아니다 (p50 ≈ VU / RPS)
- `shared_blks_read` · `pg_stat_io.reads` 는 "shared_buffers 미스"이지 디스크 읽기가 아니다 (OS 페이지 캐시일 수 있다) — 그래서 BlockIO 를 따로 본다
- 로컬 BlockIO ≈ 0 은 환경 의존일 수 있다 — postgres 를 재생성해도 Docker Desktop(WSL2) VM 의 페이지 캐시는 남는다. 클라우드 재측정에서 다를 수 있다
- `pg_stat_io` · BlockIO 는 랭킹만 따로 떼어 보지 못한다. `pg_stat_io` 는 클러스터 전체라 샘플러 · 덤프 쿼리가 섞인다. 랭킹 귀속은 M1(pgss) 로만 한다
- mixed: 고정 읽기 + 고정 쓰기 부하다.
  - 혼합 랭킹 수치는 read 와 비교하지 않는다
  - 랭킹 pgss 행에는 측정 VU 의 `limit=22` 조회가, 투표 쿼리에는 측정 투표가 섞인다
  - DB live 경로라 반영 지연 ≈ 0 이 기대값이다 — 측정기 자체 검증이지 E0 의 성과가 아니다
  - 락 대기는 1초 샘플이라 0 은 "경합 없음"과 "샘플이 놓침"을 구분하지 못한다
  - manifest 최상위 준비 값은 마지막 회차 것이다
- pgss · pg_stat_io 는 회차 전체(초기화 · 덤프 시점), docker stats · wait_events 는 k6 부하 구간이다

## 누적 기준

- E0 는 변경이 없으므로 다음 실험(E2)의 기준 상태 = E0(빈 목록) 그대로다. 새 기준 목록 파일을 만들지 않는다

## 데이터 전제

- 1561 은 상위 13명이 9,092표 동점이다 — 랭킹 응답의 선수 구성 · 순서는 판정에 쓰지 않는다
- 반영 지연 측정 선수 P = 806 (9,088표, 동점 13명 밖)
