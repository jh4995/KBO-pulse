# E2 — 메모리 설정: shared_buffers 128MB → 512MB (read)

- 기준 상태: E0 — `perf/bases/E0.list` 빈 목록. 누적된 변경 없음
  - 비교 기준 = E0 read `perf/results/E0/20261118T013340Z/`
- 바꾸는 변수: shared_buffers 하나 (128MB → 512MB)
  - effective_cache_size 는 기본값(4GB) 그대로 둔다. 플래너 비용 추정이 바뀌어 실행 계획이 달라지면 결과가 섞인다(실험 원칙 1, 2026-11-18 사용자 결정)
  - 중간보고서 표 2("effective_cache_size 조정")와 다른 점은 notes "계획 변경"에 적는다
  - shared_buffers 를 바꾸면 따라 움직이는 것은 아래 "함께 바뀌는 것"에 적는다
- 적용물: `perf/pg/E2.conf` — `shared_buffers = 512MB` 한 항목. 머리말 주석에 출처(이 카드 · 계획서 §5 E2)와 이유를 쓴다
  - `perf/sql/experiments/E2.sql` 은 만들지 않는다. 코드 변경 없음
- 실행 (사용자 승인 후):
  1. smoke: `SMOKE_VUS=400 SMOKE_DURATION=30s SMOKE_WARMUP=30s bash perf/scripts/run_experiment.sh E2 --base E0 --smoke`
  2. 본 측정: `bash perf/scripts/run_experiment.sh E2 --base E0`
  - `REDIS_ENABLED=false`(기본값). 부하 env 는 모두 기본값이고, `STAGGER_MS` · `CONN_ERROR_SLEEP_MS` 를 셸에 남기지 않는다
- 테스트: read 만 — `perf/k6/ranking.js`, VU 400(closed) · 2분 × 3 · 워밍업 30초, `GET /api/vote/1561/ranking?limit=5`
  - 표 4 E2 의 "쓰기 영향"은 "-"이므로 mixed 는 재지 않는다
- 확인 수치 (db-tuning-plan.md 표 3 E2 행): E0 대비 랭킹 RPS · p50/p95, 버퍼 적중률 변화, 디스크 읽기 블록 수 감소량, DB 메모리 사용량

## 가설 H(E2)

- 가설: shared_buffers 512MB 는 랭킹 읽기 성능을 바꾸지 않는다
  - 이유: 랭킹이 건드리는 범위가 이미 128MB 안에 있다. 1561 heap 1,275블록(≈ 10MB) + `idx_votes_game` 6.3MB ≈ 16MB 이고, votes 전체도 114MB < 128MB 다(`E0/notes.md` votes 크기 조회)
  - E0 에서 랭킹 queryid `shared_blks_read` 는 0 × 3 이었다. 줄일 미스가 없다
  - 병목은 집계 CPU 였다(E0 M4 = 199.5–200.4%)
  - shared_buffers 는 플래너 비용 입력이 아니어서 실행 계획도 같을 것으로 본다
- 1학기 원인 가설과의 관계: 그 가설에 따른 튜닝(shared_buffers 증설)을 그대로 적용해 본다
  - 결과는 E0(전제 점검)와 묶어 "메모리 튜닝으로는 집계 CPU 한계를 넘지 못한다"를 판정하는 근거다

### 판정 지표 (M1~M4 는 E0 카드 정의 그대로)

| 기호 | 지표 | 계산 | 출처 |
|---|---|---|---|
| R1 | 랭킹 RPS | `http_reqs.rate` | `run<n>/k6_summary.json` |
| R2 | 랭킹 평균 | `http_req_duration.avg` | 〃 |
| R3 | 랭킹 p50 | `http_req_duration.med` | 〃 |
| M1 | 랭킹 버퍼 적중률 | 랭킹 행(`GROUP BY p.player_id, p.name, p.team_short`)의 hit / (hit + read) | `run<n>/pgss.csv` |
| M2 | shared_buffers 밖 읽기 블록 | `object = relation` · `backend_type ∈ {client backend, background worker}` 의 `reads` 합. autovacuum 은 따로 기록 | `run<n>/pg_stat_io.csv` |
| M3 | postgres BlockIO 읽기 증가 | kbo-postgres `block_io` 앞 값, 마지막 − 첫 샘플 (10진 단위) | `run<n>/docker_stats.csv` |
| M4 | postgres CPU 회차 평균 | kbo-postgres `cpu_perc` 평균 | 〃 |
| M5 | postgres 메모리 회차 평균 · 최대 | kbo-postgres `mem_usage` 앞 값 | 〃 |

### 예측 (회차마다)

- M1 ≥ 99% (E0 와 같은 100% 기대), M2 ≤ 1,605, M3 ≤ 13.1MB — 기준값은 E0 카드 K1~K3 과 같다
- M4 ≥ 180% (한도 200% 에 붙은 상태 유지)
- R1 · R2 · R3: E0 와 "실질적으로 같다" — 아래 효과 기준에 들지 않는다
- M5: E0(150.1MiB)와 크게 다르지 않다
  - 이유: docker stats 는 실제로 건드린 공유 메모리 페이지만 잡는다
  - 판정에 쓰지 않고 기록한다. 다르면 그대로 적는다

### 효과 기준 (카드가 protocol §4 기본 기준을 좁힌다)

지표 R1 · R2 · R3 마다 E0 `013340Z` 와 비교한다. 아래 둘을 모두 만족할 때만 그 지표에 "효과 있음"(방향 함께)으로 적는다.

- (a) 3회 범위 [최소, 최대] 가 겹치지 않는다
- (b) 중앙값 차이 |E2 − E0| / E0 ≥ 5%

5% 의 근거 (E0 원본 `perf/results/E0/<스탬프>/run<n>/k6_summary.json` 에서 잰 값 — 같은 설정을 두 번 잰 실행 `010836Z` · `013340Z`):
- 실행 사이 중앙값 차이: RPS 58.55 대 58.79 → 0.4%, 평균 6,549.1 대 6,519.5ms → 0.5%
- 회차 하나가 상대 실행 중앙값에서 벗어난 최대: RPS 56.26(`010836Z` run1) 대 58.79 → −4.3%
- 회차 간 편차 최대: RPS 4.03% (무효 실행 `010836Z`, (58.62 − 56.26) / 58.55)
- 5% 는 같은 설정에서 생긴 이 흔들림보다 크다. E0 RPS 범위 폭이 0.70% 로 좁아서, (a) 만 쓰면 1% 미만 차이도 "효과"가 된다
- p50 은 같은 설정에서 회차 하나가 13% 벗어났다(`010836Z` run2 5,817.0ms — nginx round robin 쏠림). 그래서 H 판정에 쓰지 않는다(아래)

### 판정 (위 행부터 먼저 적용)

| 결과 | 판정 |
|---|---|
| 어느 회차든 M1 < 99% 또는 M2 > 1,605 또는 M3 > 13.1MB, 또는 "H 전제"(아래 유효성 절)가 깨짐 | **판정 불가 (전제 깨짐)** — E0 에 없던 미스 또는 다른 실행 계획이다. 원인(워밍업 · 재시작 직후 · 계획 변화)을 notes 에 찾는다 |
| R1 · R2 가 둘 다 "효과 있음"이고 같은 방향 (RPS ↑ · 평균 ↓ = 개선, RPS ↓ · 평균 ↑ = 악화) | **H 기각** — 방향을 함께 적는다 |
| R1 · R2 중 하나만 "효과 있음", 또는 둘의 방향이 서로 맞지 않음 | **판정 불가** — 평균 ≈ 400/RPS 라 둘이 갈리는 것 자체가 이상이다. 원인을 notes 에 적는다 |
| 그 밖 (R1 · R2 둘 다 "효과 있음"이 아님) | **H 지지** — shared_buffers 증설은 랭킹 읽기 성능을 바꾸지 않았다 |

- R3(p50)은 H 판정에 쓰지 않고 R1 · R2 와 함께 "효과 있음 / 없음"을 적는다
  - R3 만 "효과 있음"이면 read p50 쏠림 가능성을 notes 에 적는다 — nginx 로그로 app 별 요청 수 · p50 을 남긴다
- H 기각이면 적중률 · 블록 읽기가 E0 와 같은데도 성능이 바뀐 이유를 notes 에서 찾는다
  - 볼 것: 실행 계획, `wait_events.csv` 의 parallel worker 수, 메모리
- M4 < 180% 는 "CPU 병목 유지: 지지 안 됨"으로 따로 적는다. H 판정과 별개다

## 유효성 조건 (하나라도 어긋나면 그 실행은 무효 → 재측정)

`manifest.json` 으로 확인한다.

기준 · 적용 · 커밋 · 카드:
- `base = "E0"` · `pg_conf = "E2"` · `git.dirty = false`
- `applies` = `[{"path": "pg/E2.conf", "kind": "conf", "source": "id", …}]` 하나
- `card.checked = true` · `card.sha256` = 커밋된 이 카드

`show`:
- `shared_buffers` = 512MB, sourcefile `/etc/postgresql/exp/E2.conf`
- `pg_stat_statements.track` = all · `shared_preload_libraries` = pg_stat_statements
  - sourcefile 은 `/etc/postgresql/base.conf` 다. E0 의 `/etc/postgresql/exp/base.conf` 와 경로가 다른 것이 정상이다
    (`perf/docker-compose.perf.yml` 은 base.conf 를 늘 `/etc/postgresql/base.conf` 에, `PG_CONF` 파일을 `/etc/postgresql/exp/` 에 마운트한다 — E0 는 `PG_CONF=base` 라 base.conf 가 두 번 읽혔다)
- 나머지는 E0 와 같다: `effective_cache_size` 4GB(source default) · `work_mem` 4MB · `random_page_cost` 4 · `max_parallel_workers_per_gather` 2 · `jit` on · `max_connections` 100
- `nondefault_settings` 의 이름 집합이 E0 와 같다 (값이 다른 것은 shared_buffers 하나, sourcefile 이 다른 것은 base.conf 항목들)

설정 파일 · 인덱스 · 데이터:
- `pending_restart_count = 0` · `file_settings_error_count = 0`
- votes 인덱스가 E0 와 같은 4개(`idx_votes_game` · `idx_votes_player` · `uidx_user_game` · `votes_pkey`)이고 크기가 같다
- `votes_1561_after_reset = 200000`

자원 · 실행 환경:
- 자원 제한: postgres 2e9 / 2GiB, app-1 · app-2 · redis 1e9 / 512MiB, swap = memory
- `redis_enabled.requested = false` · app_env 둘 다 "false" · `redis_flushall = "OK"`
- `k6_version` v2.3.0
- `running_containers` 에 kbo-* 만 · `monitoring_stopped` = [prometheus, grafana]

회차:
- 세 회차 모두 `runs[].valid = true` (health 전후 ok · k6 exit 0 · `ranking_failed_rate` ≤ 0.01)
- 세 회차의 `postmaster_start_time` 이 같다
- 회차마다 `k6_summary.json` `stagger_ms = 10` · `conn_error_sleep_ms = 100` (수동 확인). `conn_failed.count` 는 기록한다
- 재현성: RPS · p50 · 평균 각각 (최대 − 최소) / 중앙값 ≤ 10%. p95 · p99 는 기록만 한다
  - p50 이 10% 를 넘으면 재측정한다. nginx 재생성 전에 `docker logs -t kbo-nginx` 로 app 별 요청 수 · p50 을 notes "무효 실행"에 남긴다

H 전제 (깨지면 측정은 유효해도 H 판정 불가):
- `explain.txt` 의 계획 모양이 E0 와 같다:
  - Limit → Sort(top-N heapsort) → Finalize GroupAggregate → Gather Merge(Workers Planned 1) → Sort → Partial HashAggregate → Hash Join → `Parallel Index Scan using idx_votes_game` + Hash ← Seq Scan players
  - Buffers 는 shared hit 만, read 0
  - Workers Launched · Execution Time 은 기록만 한다
- 회차마다 pgss 랭킹 행이 정확히 하나이고, `calls` 와 `http_reqs.count` 의 차이가 count 의 1% 이내다

## 함께 바뀌는 것 (변수 하나 원칙 점검 — 기록)

- `wal_buffers`: 자동값(-1 = shared_buffers 의 1/32, 상한 16MB)이라 4MB → 16MB 로 따라 바뀐다
  - manifest `show` · `nondefault_settings` 에 안 잡힌다(동적 기본값)
  - 측정 직후 postgres 가 E2 상태로 남아 있을 때 `SHOW wal_buffers` 를 notes 에 SQL · 출력 · 시각과 함께 옮긴다
  - read 부하는 SELECT 만이라 WAL 기록이 사실상 없다. 판정 영향은 없다고 본다
- 대량 읽기 링 버퍼 임계(relation > shared_buffers/4): 32MB → 128MB
  - 순차 스캔에만 쓰인다. E0 계획의 votes 접근은 인덱스 스캔이라 해당 없다 — "H 전제"의 EXPLAIN 동일 조건이 이를 보장한다
- 공유 메모리 크기: 2GiB 한도 안이다(512MB = 한도의 25%)
- 재생성 · 워밍업 절차는 E0 와 같다

## 기록 (판정에 쓰지 않는다 — notes.md 에 출처와 함께)

- R1~R3, p95 · p99, 실패율, M1~M5 회차별 값, autovacuum reads, hit/call, pgss `mean_exec_time`
- app-1 · app-2 CPU · 메모리, `runs[].lock_wait`, `docker_stats_ms`
- `wait_events.csv` 의 parallel worker 수(평균 · 최대) · IO 대기 행 — E0 와 나란히
- `explain.txt` 를 E0 explain 과 나란히: shared hit/read, 읽은 블록 수
- `SHOW wal_buffers` (위)

## 해석 주의

- 1학기 수치와 직접 비교하지 않는다 (`perf/README.md` §2)
- `shared_blks_read` · `pg_stat_io.reads` 는 shared_buffers 미스이지 디스크 읽기가 아니다
  - 디스크 쪽은 M3(BlockIO)로 본다. 로컬 BlockIO 0 은 WSL2 VM 페이지 캐시 영향일 수 있다
- read 는 closed 400 VU · CPU 포화 상태라 평균 ≈ 400/RPS 다. R1 과 R2 는 정보가 겹친다
- read RPS 분모에 첫 연결 시차(약 4초) · 종료 구간이 들어간다. E0 와 같은 정의라 비교에는 중립이다
- 400 VU 30초 smoke 수치는 본 측정과 비교하지 않는다 (시차 구간이 회차의 약 13%)
- 동시 active 랭킹 쿼리 상한은 40(앱 풀 20 × 2)이다. RPS 는 DB CPU 와 풀 상한이 함께 정한다 — 버퍼로는 둘 다 바뀌지 않는다
- 메모리(M5)가 E0 와 같아도 "512MB 가 안 쓰였다"는 뜻일 뿐, 설정이 반영되지 않았다는 뜻은 아니다. 반영은 SHOW 로 본다

## 누적 기준

- H 지지(효과 없음)이면 누적하지 않는다. E4 의 기준 상태 = E0(빈 목록) 그대로이고, `perf/bases/E2.list` 를 만들지 않는다
- H 기각이어도 이 세션은 `perf/bases/E2.list` 를 만들지 않는다. 보고서 `[오케] 결정 요청`으로 올린다 — 누적 여부와 그 기준 상태의 mixed 측정은 E4 브리핑에서 정한다

## 데이터 전제

- 1561 은 상위 13명이 9,092표 동점이다 — 랭킹 응답의 선수 구성 · 순서는 판정에 쓰지 않는다

## notes.md 에 남길 E2 고유 항목

- 표 3 E2 행의 값
- "계획 변경": effective_cache_size 를 바꾸지 않은 것, read 만 잰 것
- `perf/results/SUMMARY.md` E2 행: 쓰기 영향 "-", 실시간 반영 "즉시"(구조상 — 측정하지 않음)
- 1학기 가설에 대한 결론 문장: E0(전제) + E2(튜닝 결과)를 묶는다
