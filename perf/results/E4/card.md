# E4 — 인덱스: votes (game_id, player_id) 커버링 인덱스 추가 (read + mixed)

- 기준 상태: E0 — `perf/bases/E0.list` 빈 목록. 누적된 변경 없음 (E2 는 누적하지 않았다 — `perf/results/E2/notes.md` 누적 결정)
  - 비교 기준 = E0 read `perf/results/E0/20261118T013340Z/` · E0 mixed `perf/results/E0/20261118T011708Z/`
- 바꾸는 변수: votes 인덱스 하나 추가 — `(game_id, player_id)` btree
  - 기존 4개(`idx_votes_game` · `idx_votes_player` · `uidx_user_game` · `votes_pkey`)는 그대로 둔다. 비교는 "인덱스 없음 → 있음"이 아니라 "game_id 단일 인덱스(힙 접근) → 커버링 인덱스(Index Only Scan)"다 (계획서 §3)
  - 어떤 인덱스를 쓸지는 플래너가 정한다. 힌트 · PG 설정 변경 · VACUUM · ANALYZE 는 없다
  - 이 DDL 하나에서 따라 바뀌는 것은 아래 "함께 바뀌는 것"에 적는다
- 적용물: `perf/sql/experiments/E4.sql` — `CREATE INDEX idx_votes_game_player ON votes (game_id, player_id);` 한 문장. 머리말 주석에 출처(이 카드 · 계획서 §5 E4)와 이유를 쓴다
  - `perf/pg/E4.conf` 는 만들지 않는다 (`pg_conf = base`). 코드 변경 없음
  - run_experiment 가 리셋 뒤 · postgres 재생성 전에 적용한다. read 는 실험 시작 때 한 번, mixed 는 회차마다 다시 적용한다
- 실행 (사용자 승인 후, 순서대로):
  1. read smoke: `SMOKE_VUS=400 SMOKE_DURATION=30s SMOKE_WARMUP=30s bash perf/scripts/run_experiment.sh E4 --base E0 --smoke`
  2. mixed smoke: `bash perf/scripts/run_experiment.sh E4 --base E0 --test mixed --smoke`
  3. 본 측정 read: `bash perf/scripts/run_experiment.sh E4 --base E0`
  4. 측정 뒤 수동 조회 (아래 "동등성 · 상태 기록"). mixed 리셋 전에 한다
  5. 본 측정 mixed: `bash perf/scripts/run_experiment.sh E4 --base E0 --test mixed`
  - `REDIS_ENABLED=false`(기본값). 부하 env 는 모두 기본값이고, `STAGGER_MS` · `CONN_ERROR_SLEEP_MS` 를 셸에 남기지 않는다
- 테스트:
  - read: `perf/k6/ranking.js`, VU 400(closed) · 2분 × 3 · 워밍업 30초, `GET /api/vote/1561/ranking?limit=5`
  - mixed: `perf/k6/mixed_1561.js`, 투표 200/s + 랭킹 30/s(limit=5) + 측정 VU 1개(P = 806), 2분 × 3, 회차마다 리셋 → DDL → 재생성 → 워밍업 30초(랭킹만)
- 확인 수치 (db-tuning-plan.md 표 3 E4 행): Index Only Scan 전환 여부, 읽은 블록 수, 랭킹 RPS · p50/p95, 혼합 테스트 시 투표 p95 변화(쓰기 비용), 인덱스 크기

## 측정 전 근거 (사전 등록 시점의 사실)

- E0 read `explain.txt`:
  - `Parallel Index Scan using idx_votes_game` (Workers Planned 1 · Launched 1)
  - votes 노드 Buffers shared hit 1,575 · actual 0.012..6.402ms (loops 2). 전체 shared hit 1,608, Execution Time 25.2ms
- E0 read 1561 heap 블록 1,275개 · `idx_votes_game` 6,479,872 B · votes 합계 114MB (`E0/notes.md` votes 크기 조회)
- E0 read 회차별 값 (`E0/notes.md` · `E2/notes.md` 결과 표):
  - 랭킹 hit/call 1,454.5 / 1,454.6 / 1,454.5 · mean_exec 632.6 / 625.7 / 634.9ms
  - postgres CPU 200.4 / 199.5 / 200.4%, 요청당 DB CPU-ms 중앙값 34.09
  - 부하 중 parallel worker 평균 약 5 (최대 7)
- E0 mixed (`011708Z`, `run<n>/k6_summary.json` · `run<n>/pgss.csv`):
  - 투표 p50 3.182 / 3.243 / 3.194ms · p95 4.880 / 19.978 / 4.850ms
  - `INSERT INTO votes` hit/call 29.34 / 30.09 / 29.42 · mean_exec 0.139 / 0.207 / 0.180ms (calls 24,121 × 3)
  - 중복 확인 `SELECT EXISTS(…)` hit/call 3.0 × 3 · mean_exec 0.034 / 0.036 / 0.035ms
  - 랭킹 p50 20.614 / 21.084 / 20.867ms · postgres CPU 평균 121.0 / 130.0 / 121.4%
- 2026-11-18 읽기 전용 조회 (`kbo_db`, E2 측정 뒤 리셋 상태 — E4 브리핑): votes relpages 6,370 = relallvisible 6,370, reltuples 1,000,000
  - relallvisible 은 pg_class 통계값이다. 가시성 맵의 실제 상태는 아래 H 전제의 `Heap Fetches: 0` 으로 확인한다

### 사전 확인 — 임시 DB (판정에 쓰지 않는다)

2026-11-18T02:55Z, `CREATE DATABASE kbo_e4_sizecheck TEMPLATE kbo_perf_template` → `CREATE INDEX idx_votes_game_player ON votes (game_id, player_id)` → 조회 → `DROP DATABASE`. kbo_db · 템플릿은 건드리지 않았다.
- 새 인덱스 크기 **7,004,160 B** (생성 275ms). 기존 4개 크기는 E0 manifest 와 같다 (`idx_votes_game` 6,479,872 · `idx_votes_player` 6,619,136 · `uidx_user_game` 31,473,664 · `votes_pkey` 22,487,040)
- votes relpages 6,370 = relallvisible 6,370 (템플릿 복제 직후)
- 간이 랭킹 쿼리(`SELECT p.player_id, COUNT(*) … WHERE v.game_id = 1561 GROUP BY p.player_id ORDER BY 2 DESC LIMIT 5` — 측정 SQL 과 SELECT 열이 다르다) EXPLAIN (ANALYZE, BUFFERS) 1회:
  - `Parallel Index Only Scan using idx_votes_game_player` · `Heap Fetches: 0` · votes 노드 Buffers hit 2 + read 172 = 174 (E0 1,575) · actual 0.037..5.023ms (loops 2)
  - 나머지 계획 모양(Gather Merge · Workers Planned 1 · Partial HashAggregate · Hash Join)은 E0 와 같다. Execution Time 23.1ms (첫 조회라 read 172 포함)
- 이 값은 계획이 바뀔 것이라는 예측의 근거일 뿐이다. 판정은 본 측정 `explain.txt` · pgss 로 한다

## 가설 H(E4 읽기)

- 가설: 커버링 인덱스는 랭킹 쿼리가 읽는 블록과 요청당 DB 시간을 줄여 read RPS 를 올리고 평균을 낮춘다
  - 이유: 지금은 1561 행 20만 개를 `idx_votes_game` 으로 찾은 뒤 heap 에서 player_id 를 읽는다. 전 페이지가 all-visible 이면 Index Only Scan 은 heap 을 읽지 않는다
- 크기 예측: 블록은 크게 줄지만, 20만 행 조인 · 집계는 그대로다
  - E0 EXPLAIN 에서 votes 접근은 실행 25ms 중 worker 당 약 6.4ms 다. 사전 확인에서 그 노드는 약 5.0ms 였다. 그래서 처리량 개선은 블록 감소율보다 훨씬 작을 것이다
  - 결과가 작으면 그것이 "집계 구조의 한계 → E7" 의 근거다. 효과 크기를 미리 단정하지 않는다

## 가설 H(E4 쓰기)

- 가설: INSERT 마다 인덱스 하나를 더 갱신하므로 mixed 투표 지연(p95)이 늘어난다. 크기는 작을 것으로 예측한다
- 주의: mixed 에서 같은 인덱스가 랭킹 CPU 를 줄이면 투표 경합도 줄어든다. 투표 p50 · p95 는 쓰기 비용과 경합 감소의 **순효과**다
  - 쓰기 비용의 직접 지표는 경합에 덜 흔들리는 INSERT 호출당 버퍼 수(W4)다

### 판정 지표

| 기호 | 지표 | 계산 | 출처 |
|---|---|---|---|
| R1 | 랭킹 RPS | `http_reqs.rate` | read `run<n>/k6_summary.json` |
| R2 | 랭킹 평균 | `http_req_duration.avg` | 〃 |
| R3 | 랭킹 p50 | `http_req_duration.med` | 〃 |
| B1 | 랭킹 hit/call | 랭킹 행(`GROUP BY p.player_id, p.name, p.team_short`)의 `shared_blks_hit / calls` | read `run<n>/pgss.csv` |
| B2 | votes 접근 노드 | 노드 이름 · 사용 인덱스 · `Heap Fetches` · Buffers | read `explain.txt` |
| M1 | 랭킹 버퍼 적중률 | 랭킹 행 hit / (hit + read) | read `run<n>/pgss.csv` |
| M2 | shared_buffers 밖 읽기 | `object = relation` · `backend_type ∈ {client backend, background worker}` 의 `reads` 합 | read `run<n>/pg_stat_io.csv` |
| M3 | postgres BlockIO 읽기 증가 | kbo-postgres `block_io` 앞 값, 마지막 − 첫 샘플 | read `run<n>/docker_stats.csv` |
| M4 | postgres CPU 회차 평균 | kbo-postgres `cpu_perc` 평균 | 〃 |
| C1 | 랭킹 mean_exec | 랭킹 행 `mean_exec_time` | read `run<n>/pgss.csv` |
| C2 | 요청당 DB CPU-ms | M4 × 10 / R1 | `docker_stats.csv` · `k6_summary.json` |
| W1 | 투표 p50 | `vote.med` | mixed `run<n>/k6_summary.json` |
| W2 | 투표 p95 | `vote.p(95)` | 〃 |
| W3 | INSERT mean_exec | `INSERT INTO votes (game_id, player_id, user_id)` 행 `mean_exec_time` | mixed `run<n>/pgss.csv` |
| W4 | INSERT hit/call | 같은 행 `shared_blks_hit / calls` | 〃 |
| X1 | 혼합 랭킹 p50 | `ranking.med` | mixed `run<n>/k6_summary.json` |

### 예측

- read:
  - B2: votes 접근이 `Index Only Scan` 또는 `Parallel Index Only Scan` 이고 `idx_votes_game_player` 를 쓴다. `Heap Fetches: 0`
  - B1 < 727.3 (E0 1,454.5 의 절반) — 회차마다. H 판정에 쓰지 않는다. 빗나가면 "블록 감소 예측 빗나감"으로 적는다
  - R1 ↑ · R2 ↓ (아래 효과 기준), C1 ↓ · C2 ↓
  - 크기 예측: R1 증가율 < B1 감소율
  - M4 는 한도 근처(≥ 180%) 유지
- mixed:
  - W4 > 30.09 (E0 최대) — 회차마다
  - W1 · W2 는 문턱 아래일 가능성이 크다. X1 ↓, postgres CPU ↓

### 효과 기준 (protocol §4 기본 기준을 좁힌다)

지표마다 E0 와 비교해, 아래 둘을 모두 만족할 때만 "효과 있음"(방향 함께)으로 적는다.

- (a) 3회 범위 [최소, 최대] 가 겹치지 않는다
- (b) 중앙값 차이 |E4 − E0| / E0 ≥ 5%

5% 의 근거 (E2 카드와 같은 E0 원본):
- 같은 설정의 두 실행 `010836Z` · `013340Z` 의 중앙값 차이: RPS 0.4% · 평균 0.5%
- 한 회차가 상대 실행 중앙값에서 벗어난 최대: −4.3% (`010836Z` run1)
- 계획 · 접근 블록이 E0 와 같았던 E2 도 RPS −5.47% · 평균 +5.87% (E0 와 약 51분 떨어진 단일 실행, 원인 미확정 — `E2/notes.md`) — 시점 차이만으로 5% 근처가 나올 수 있다

문턱 근처: 중앙값 차이가 5% 이상 7% 미만이면 판정은 그대로 적고 "문턱 근처"로 표시한다.
- 7% 는 E2 의 5.47% · 5.87% 를 넘는 값으로 둔 제안값이다 (실측 분포 근거는 없다)
- 로컬 재측정은 하지 않는다 (계획서 §12 E2 선례). 재현 확인은 ③ 클라우드 E4 카드에 등록한다

### H(E4 읽기) 판정 (위 행부터 적용)

| 결과 | 판정 |
|---|---|
| H 전제(아래 유효성 절)가 깨짐 | **판정 불가 (전제 깨짐)** — 나온 계획을 그대로 기록한다 |
| R1 · R2 둘 다 효과 있음, 개선 방향 (RPS ↑ · 평균 ↓) | **H 지지** (5–7% 면 "문턱 근처") |
| R1 · R2 둘 다 효과 있음, 악화 방향 | **H 기각 (악화)** |
| R1 · R2 중 하나만 효과 있음, 또는 방향이 서로 맞지 않음 | **판정 불가** — 평균 ≈ 400/RPS 라 이상이다. 원인을 notes 에 적는다 |
| R1 · R2 둘 다 효과 없음 | **H 기각 (효과 없음)** — 블록 감소가 처리량으로 이어지지 않았다 |

- R3 은 효과 있음 / 없음만 적는다. R3 만 효과 있음이면 p50 쏠림 가능성을 적는다
- H 지지면 크기 예측(R1 증가율 < B1 감소율)의 맞음 / 틀림을 따로 적는다
- M4 < 180% 이면 "CPU 병목 유지: 지지 안 됨"으로 따로 적는다. 앱 풀 상한(20 × 2) · app CPU 를 함께 본다

### H(E4 쓰기) 판정 (위 행부터 적용)

W2 는 E0 범위가 [4.850, 19.978] 로 넓다(run2 꼬리). 그래서 (a) 를 만족하려면 증가 쪽은 사실상 E4 세 회차 모두 19.978 을 넘어야 한다 — 알고 쓰는 한계다.

| 결과 | 판정 |
|---|---|
| 어느 회차든 W4 ≤ 30.09 | **판정 불가** — 새 인덱스 갱신의 흔적이 없다. `runs[].votes_indexes` 를 확인한다 |
| W1 · W2 중 하나는 효과 있음(증가), 다른 하나는 효과 있음(감소) | **판정 불가** |
| W1 또는 W2 효과 있음 (증가) | **H(쓰기) 지지** — 쓰기 비용이 투표 지연에 드러났다 |
| W1 또는 W2 효과 있음 (감소) | **H(쓰기) 기각 (반대 방향)** — 랭킹 CPU 감소가 쓰기 비용을 덮었을 가능성. postgres CPU · X1 과 함께 적는다 |
| 그 밖 | **문턱 아래** — 쓰기 비용은 서버 쪽(W4)에서만 관측됐고, 투표 지연 변화는 문턱에 못 미쳤다 |

- W2 는 회차별로 E0 와 나란히 적는다
- 꼬리 회차 = 그 실험의 vote p95 가 세 회차 중앙값의 2배를 넘는 회차 (E0 는 run2). 꼬리 회차를 뺀 비교는 기록만 하고 판정에 쓰지 않는다
- W3 는 기록한다 (경합의 영향을 받는다)

## 유효성 조건 (하나라도 어긋나면 그 실행은 무효 → 재측정)

공통 (read · mixed 각 `manifest.json`):

기준 · 적용 · 커밋 · 카드:
- `base = "E0"` · `pg_conf = "base"` · `git.dirty = false`
- `applies` = `[{"path": "sql/experiments/E4.sql", "kind": "sql", "source": "id", …}]` 하나
- `card.checked = true` · `card.sha256` = 커밋된 이 카드

`show`:
- `shared_buffers` 128MB · `pg_stat_statements.track` all · `shared_preload_libraries` pg_stat_statements — 셋 다 sourcefile `/etc/postgresql/exp/base.conf` (conf 실험이 아니므로 E0 와 같다)
- 나머지는 E0 와 같다: `effective_cache_size` 4GB · `work_mem` 4MB · `random_page_cost` 4 · `max_parallel_workers_per_gather` 2 · `jit` on · `max_connections` 100
- `nondefault_settings` 가 E0 `013340Z` 와 이름 · 값 · sourcefile 모두 같다

설정 · 인덱스 · 데이터:
- `pending_restart_count = 0` · `file_settings_error_count = 0`
- votes 인덱스 = E0 의 4개(정의 · 크기 E0 와 같음) + `idx_votes_game_player` 정의 `CREATE INDEX idx_votes_game_player ON public.votes USING btree (game_id, player_id)` · 크기 7,004,160 B (사전 확인 값)
  - read: 최상위와 `runs[].votes_indexes` 세 회차가 위와 같다
  - mixed: 회차마다 `runs[].votes_indexes` 에 5개가 있다. 크기는 회차 끝 값이라 기록만 한다. 최상위 = 마지막 회차 준비 직후 값 (위 크기와 같아야 한다)

자원 · 실행 환경:
- 자원 제한: postgres 2e9 / 2GiB, app-1 · app-2 · redis 1e9 / 512MiB, swap = memory
- `redis_enabled.requested = false` · app_env 둘 다 "false" · `redis_flushall = "OK"`
- `k6_version` v2.3.0
- `running_containers` 에 kbo-* 만 · `monitoring_stopped` = [prometheus, grafana]

회차:
- 세 회차 모두 `runs[].valid = true`

read:
- `votes_1561_after_reset = 200000` · 세 회차 `postmaster_start_time` 같음
- 회차마다 `k6_summary.json` `stagger_ms = 10` · `conn_error_sleep_ms = 100` (수동). `conn_failed.count` 는 기록한다
- 편차 ≤ 10%: RPS · p50 · 평균. p95 · p99 는 기록만 한다
  - p50 이 넘으면 재측정한다. nginx 재생성 전에 `docker logs -t kbo-nginx` 로 app 별 요청 수 · p50 을 notes "무효 실행"에 남긴다

mixed:
- 회차마다 `runs[].votes_1561_start = 200000` · `vote_failed_rate` ≤ 0.01
- 회차마다 `vote_dropped_iterations = 0` · `ranking_dropped_iterations = 0`
- 편차 ≤ 10%: 투표 p50 · 랭킹 p50

H 전제 (read — 깨지면 측정은 유효해도 H(읽기) 판정 불가):
- read `explain.txt` 의 votes 접근 노드가 `Index Only Scan using idx_votes_game_player` 또는 `Parallel Index Only Scan using idx_votes_game_player` 다
  - `Heap Fetches: 0`, Buffers read 0
  - 그 밖의 노드(조인 방식 · 집계 방식 · Workers)는 바뀌어도 전제를 깨지 않는다. E0 와 나란히 기록한다
- 회차마다 M1 ≥ 99% · M2 ≤ 1,605 · M3 ≤ 13.1MB (E0 카드 K1~K3 기준)
- 회차마다 pgss 랭킹 행이 정확히 하나이고, `calls` 와 `http_reqs.count` 의 차이가 count 의 1% 이내

## 함께 바뀌는 것 (변수 하나 원칙 점검 — 기록)

- 랭킹 실행 계획 전체: votes 접근 노드 말고도 조인 · 집계 방식 · 병렬도가 바뀔 수 있다. 인덱스 하나에서 나오는 결과로 보고 기록한다
- INSERT 1건이 갱신하는 인덱스가 4 → 5개 — mixed 에서 재는 쓰기 비용 자체다
- 다른 쿼리의 계획: 중복 확인 `SELECT EXISTS(… WHERE game_id = $1 AND user_id = $2)` 는 `uidx_user_game` 이 계속 맞다고 본다
  - 결과 폴더에 이 쿼리의 계획은 없다. mixed pgss 의 mean_exec · hit/call 을 E0(3.0 × 3)와 나란히 적어 간접 확인한다
- mixed 의 가시성 맵: 회차 중 새 투표가 들어간 페이지는 all-visible 이 풀린다. 실서비스의 쓰기 영향이라 그대로 잰다
  - 회차 끝 Heap Fetches 는 mixed `explain.txt`(3회차 뒤, 1561 = 약 224,121)에 남는다
  - autovacuum 은 PG16 기본 임계 미달이 예상된다 (회차당 약 24,121행). `wait_events.csv` · `pg_stat_io.csv` 의 autovacuum 행으로 확인만 한다
- mixed 의 랭킹 CPU 감소 → 투표 경합 감소: 투표 지연의 순효과에 섞인다 (H(쓰기) 주의)
- 준비 시간: 인덱스 생성(사전 확인 275ms)이 리셋 뒤 · postgres 재생성 전에 더해진다 (read 1회, mixed 3회). 회차 집계 구간 밖이다
  - manifest 에 생성 시간 값은 없다 — 판정에 쓰지 않는다
- 저장 공간: votes 합계 114MB 에 새 인덱스 약 6.7MiB 가 더해진다. 랭킹 작업 범위는 오히려 줄어든다. M1~M3 로 확인한다

## 동등성 · 상태 기록 (read 측정 직후, mixed 전 — 읽기 전용 조회, SQL · 출력 · 시각을 notes 에 그대로 옮긴다)

- 동등성: 측정 대상 SQL 은 바뀌지 않았다. 그래도 Index Only Scan 결과를 확인한다
  - 랭킹 SQL(limit 22)의 `vote_count` 별 선수 수 = {9092: 13, 9091: 2, 9090: 2, 9089: 2, 9088: 3} (시드 분포, 계획서 §10)
  - 같은 조회의 EXPLAIN 이 Index Only Scan 인지 함께 남긴다
- votes `relpages` · `relallvisible`, 새 인덱스 크기, `\d votes`

## 기록 (판정에 쓰지 않는다 — notes.md 에 출처와 함께)

- read
  - R1~R3, p95 · p99, 실패율, M1~M4, B1, C1, C2, autovacuum reads
  - app-1 · app-2 CPU (풀 상한 · 앱 CPU 가 다음 한계인지)
  - `wait_events.csv` 의 parallel worker 수(평균 · 최대) · client backend active 수 · 대기 분포
  - `explain.txt` 를 E0 와 나란히 (노드별 Buffers · 시간)
- mixed
  - W1~W4 · X1, 투표 p99 · 랭킹 p95/p99, `vote_status` · `vote_fail_codes`, `vus_peak`
  - INSERT `shared_blks_dirtied` / call, 중복 확인 쿼리 mean_exec · hit/call
  - 반영 지연 `lag_request_ms`(DB live 경로 — ≈ 0 기대, 측정기 자체 검증), `runs[].lock_wait`, postgres CPU / 메모리
  - 회차 끝 새 인덱스 크기(`runs[].votes_indexes`), mixed `explain.txt` 의 계획 · Heap Fetches

## 해석 주의

- 1학기 수치와 직접 비교하지 않는다. 특히 Index Only Scan 의 heap fetch 는 1학기 테이블 상태와 비교하지 않는다 (`perf/README.md` §2)
- `explain.txt` 는 측정 뒤 무부하 1회다. 부하 중 계획은 B1(pgss hit/call)로 방향을 대조한다
- read 는 closed 400 VU · CPU 포화라 평균 ≈ 400/RPS 다. R1 과 R2 는 정보가 겹친다
- E0 와 측정 시점이 다르다. 문턱 근처 결과는 호스트 변동을 배제하지 못한다 (E2 선례)
- mixed 랭킹 수치는 read 와 비교하지 않는다. pgss 랭킹 행에는 측정 VU 의 limit=22 조회가 섞인다
- BlockIO 0B 는 WSL2 VM 페이지 캐시 영향일 수 있다

## 누적 기준

- H(읽기) 지지(R1 · R2 개선 효과, 문턱 근처 포함)이면 **누적 후보**로 보고서 6절에 올린다
- 투표 지연 증가(H(쓰기) 지지)는 표 4 "쓰기 영향"에 기록만 하고 누적을 막지 않는다
- 그 밖의 판정이면 누적 후보가 아니다. 보고서 `[오케] 결정 요청`으로 올린다
- 이 세션은 `perf/bases/E4.list` 를 만들지 않는다. 최종 누적과 기준 목록은 E4 수용 때 오케스트레이션 세션이 정한다

## 데이터 전제

- 1561 은 상위 13명이 9,092표 동점이다 — 랭킹 응답의 선수 구성 · 순서는 판정에 쓰지 않는다
- 반영 지연 측정 선수 P = 806 (9,088표, 동점 13명 밖)

## notes.md 에 남길 E4 고유 항목

- 표 3 E4 행: Index Only Scan 전환 · Heap Fetches, 읽은 블록 수(EXPLAIN · B1), 랭킹 RPS · p50/p95 · 평균, 혼합 투표 p50/p95 변화, 새 인덱스 크기
- mixed 회차 뒤 인덱스 크기 · Heap Fetches 변화
- `perf/results/SUMMARY.md` E4 행
- 결론 문장 후보: "읽는 블록을 줄이는 튜닝으로 얻는 것과 남는 것(집계 CPU)"
