# E7a — 사전 집계: Materialized View + 주기적 REFRESH (read + mixed)

- 기준 상태: E4 — `perf/bases/E4.list` = `sql/experiments/E4.sql` 한 줄. 누적된 변경: votes `(game_id, player_id)` 인덱스 (E2 는 누적 안 함)
  - 비교 기준 = E4 read `perf/results/E4/20261118T032258Z/` · E4 mixed `perf/results/E4/20261118T033155Z/`
- 바꾸는 변수: DB 모드 랭킹 읽기 구조 — 매 요청 GROUP BY(live) → 미리 집계한 `ranking_mv` 조회 + 앱 안 주기 REFRESH
  - REFRESH 는 `CONCURRENTLY` 로, advisory lock(키 7001)을 얻은 앱만, pool 밖 전용 연결에서 한다. 주기는 T = `RANKING_REFRESH_MS`
  - MV · REFRESH · 주기 T 는 계획서 §5 "E7a = MV + 주기적 REFRESH" 라는 설계안 하나라서 나누지 않는다. 함께 바뀌는 것은 아래 절에 적는다
  - **T = 3000ms 로 확정한다** (카드 게이트, 2026-11-18 사용자). 주기는 하나만 잰다 (브리핑 결정 1)
    - smoke REFRESH 는 72–173ms 로 T 의 2–6% 다. 겹침 · 연속 REFRESH 가 생기지 않는다
    - smoke `PROBE_TIMEOUT` 5s 와 본 측정 30s 보다 충분히 짧다 (T + REFRESH 최대 + 조회 간격 ≈ 3.3s)
    - 서비스 관점(경기 중 투표가 수 초 안에 보인다)은 **가정**이다. 저장소에는 랭킹을 주기적으로 읽는 클라이언트 코드가 없다
- 적용물: 코드는 E7-CODE(`bf6b58c`) 수용분이다. 이 실험에서 server · perf 측정 코드와 DDL 은 바꾸지 않는다
  - `perf/sql/experiments/E7a.sql` — `ranking_mv`(votes 전체의 `(game_id, player_id)` 별 `COUNT(*)`) + `uidx_ranking_mv_game_player`. 조회용 인덱스는 없다
  - `perf/env/E7a.env` — `RANKING_SOURCE=mv` · `RANKING_REFRESH_MS=3000` (변경 없음)
  - `perf/pg/E7a.conf` 는 없다 (`pg_conf = base`)
  - sha256 (커밋 `bf6b58c` 의 파일):

    | 파일 | sha256 |
    |---|---|
    | `perf/sql/experiments/E4.sql` | `5c93af47164b5988ee3e4b13a62c3d4da9e4484f9046e2ffc17b989b19a4bf07` |
    | `perf/sql/experiments/E7a.sql` | `abca06a7592a4d323f59cc5369d2979e3e4e43aa804229e7509f2a25c3e736ae` |
    | `perf/env/E7a.env` | `0cfa3e422611f035acd5399e2bc3aa8fd9407041f9f8b8c8a6b845cf8030f797` |
    | `perf/bases/E4.list` | `db0384a3cacdd918917083aeb7d03c95fe3ac05a9b6a8282a87e46bc3ca5009a` |

- 분석물 (측정 경로 밖, 카드 게이트 2026-11-18 사용자 결정):
  - nginx 로그는 `run_experiment.sh` 호출 직후 고정 명령으로 스탬프 폴더에 원본 그대로 저장한다 (손으로 고치지 않는다):
    `docker logs -t --since <manifest.started_at> --until <manifest.ended_at> kbo-nginx 2>&1 | gzip > perf/results/E7a/<스탬프>/nginx_access.log.gz`
  - 분석 스크립트는 `perf/analysis/E7a_refresh_overlap.py` 에 둔다 (새 파일, 측정 경로 아님). 측정 전에 smoke 로그로 동작을 확인해 커밋하고, sha256 은 notes 에 적는다
- 실행 (사용자 승인 후, 순서대로):
  1. read smoke: `SMOKE_VUS=400 SMOKE_DURATION=30s SMOKE_WARMUP=30s bash perf/scripts/run_experiment.sh E7a --base E4 --smoke`
  2. mixed smoke: `PROBE_INTERVAL=3700ms bash perf/scripts/run_experiment.sh E7a --base E4 --test mixed --smoke`
  3. 본 측정 read: `bash perf/scripts/run_experiment.sh E7a --base E4` → 끝나면 바로 nginx 로그를 저장한다
  4. 동등성 · 상태 조회 #1 · #2 (아래). mixed 리셋 전에 한다
  5. 본 측정 mixed: `PROBE_INTERVAL=3700ms bash perf/scripts/run_experiment.sh E7a --base E4 --test mixed` → 끝나면 바로 nginx 로그를 저장한다 → 동등성 조회 #3
  - `REDIS_ENABLED=false`(기본값). `PROBE_INTERVAL` 말고는 부하 env 를 모두 기본값으로 두고, `STAGGER_MS` · `CONN_ERROR_SLEEP_MS` 를 셸에 남기지 않는다
- 테스트:
  - read: `perf/k6/ranking.js`, VU 400(closed) · 2분 × 3 · 워밍업 30초, `GET /api/vote/1561/ranking?limit=5`
    - 브리핑 결정 2 의 "read `limit=10`" 은 사실과 다르다 (`perf/k6/ranking.js:38` · E4 원본 모두 `limit=5`)
  - mixed: `perf/k6/mixed_1561.js`, 투표 200/s + 랭킹 30/s(limit=5) + 측정 VU 1개(P = 806, 조회 limit=22), 2분 × 3, 회차마다 리셋 → DDL → 재생성 → 워밍업 30초(랭킹만)
    - **측정 VU 간격 `PROBE_INTERVAL=3700ms`** (E4 는 기본 1s) — 아래 "반영 지연 측정기" 참고
- 확인 수치 (db-tuning-plan.md 표 3 E7a 행): 랭킹 RPS · p50/p95, 투표 후 랭킹 반영 지연(평균/최대), REFRESH 소요 시간, REFRESH 중 조회 p95
  - 브리핑 결정 3 에 따라 두 앱의 실제 REFRESH 빈도를 더한다

## 측정 전 근거 (smoke — 판정에 쓰지 않는다)

- read smoke `perf/results/_smoke/E7a/20261118T060628Z/` (10 VU · 10s):
  - RPS 1,277.3 / 1,106.0 / 1,289.4 · 평균 7.5 / 8.7 / 7.5ms · `conn_failed` 0
  - 회차 평균 CPU(`docker_stats.csv`, 3샘플): app-1 83.0 / 90.4 / 88.1% · app-2 83.7 / 91.6 / 88.6% · postgres 120.1 / 125.7 / 132.6% · nginx 51.2 / 47.2 / 60.5%
    - E4 read run1 은 postgres 196.9% · app-1 6.9% · app-2 6.6% · nginx 3.0% 였다
  - `explain.txt`: `Seq Scan on ranking_mv` (Rows Removed by Filter 96) → Hash Join players → top-N heapsort. Buffers shared hit 14, Execution 1.627ms
- REFRESH (`run<n>/refresh_log.txt`): read 72–115ms, mixed 90–173ms
  - 주기마다 한 앱만 refreshed 하고 다른 앱은 `skipped_locked` 였다. 두 앱 tick 위상 차는 20–76ms
- mixed smoke `perf/results/_smoke/E7a/20261118T060915Z/` (기본 측정기):
  - `lag_request_ms` 평균 2,735 / 2,624 / 2,498 · 최대 3,036 / 2,929 / 3,017
  - 회차당 표본 3, `first_poll` 0

## 반영 지연 측정기 — 위상 고정과 `PROBE_INTERVAL=3700ms`

- 측정 VU 는 반영을 확인하면 `PROBE_INTERVAL` 까지 기다린 뒤 다음 투표를 한다 (`perf/k6/mixed_1561.js:452-510`)
- 기본 1s 에서는 지연(≈ 수 초)이 간격보다 길어 기다림이 0 이 된다. 그러면 다음 투표가 늘 "직전 REFRESH 가 보인 직후"에 나간다
  - 그 결과 첫 표본 말고는 지연이 거의 주기 T 하나로 고정된다. smoke 평균 2.5–2.7s 가 이 현상이다
  - 이 값은 무작위 시점에 투표한 사용자의 평균이 아니라 최대에 가까운 값이다
- 3,700ms 는 T + 지연 최대(≈ 3.3s)보다 길고 3,000 의 배수가 아니다
  - 투표 시점이 회차마다 REFRESH 위상을 700ms 씩 옮겨 가며 0–3,000ms 를 고르게 지난다 (회차당 약 32표본)
  - 그래서 평균과 최대를 둘 다 실측할 수 있다
- E4 와 달라지는 것은 측정 인자 하나다
  - 측정 투표는 1/s → 0.27/s 로 준다. 부하 투표 200/s 에 비하면 무시할 크기다
  - 측정 VU 의 limit=22 조회 수가 바뀐다. 이 조회는 mixed pgss 의 MV 랭킹 행에 섞인다
  - E4 반영 지연(≈ 0)은 live 경로라 간격과 관계없다

## 판정 지표

| 기호 | 지표 | 계산 | 출처 |
|---|---|---|---|
| R1 · R2 · R3 | 랭킹 RPS · 평균 · p50 | `http_reqs.rate` · `http_req_duration.avg` · `.med` | read `run<n>/k6_summary.json` |
| M4 · A1 · N1 | postgres · app-1/app-2 · nginx CPU 회차 평균 | `cpu_perc` 평균 | `run<n>/docker_stats.csv` |
| P1 | active 랭킹 client backend 수 평균(최대) | `application_name ≠ kbo_ranking_refresh` 인 client backend 중 active | `run<n>/wait_events.csv` |
| C1 · B1 · C2 | MV 랭킹 행 mean_exec · hit/call · 요청당 DB CPU-ms | MV 행(`FROM ranking_mv m`)의 `mean_exec_time` · `shared_blks_hit / calls`. C2 = M4 × 10 / R1 | `run<n>/pgss.csv` · `docker_stats.csv` · `k6_summary.json` |
| F1 | 앱별 refreshed · skipped_locked · skipped_running · error 수 | 회차 구간 줄 수 | `run<n>/refresh_log.txt` |
| F2 | REFRESH 소요 평균 · p95 · 최대 | refreshed 줄의 `ms` (두 앱 합쳐서) | 〃 |
| F3 | REFRESH 간격 평균 · 최대 | 두 앱을 합친 refreshed `start` 를 시각순으로 놓고 이웃 간격 | 〃 |
| G1 | REFRESH 문 calls · total · mean · hit/read, advisory lock 두 행 | `REFRESH MATERIALIZED VIEW CONCURRENTLY ranking_mv` 의 toplevel t 행. 하위 toplevel f 행의 합은 기록만 한다 | `run<n>/pgss.csv` |
| L1 | 반영 지연 | `reflect_lag.lag_request_ms` 평균 · 최대, samples · reflected · unreflected · incomplete · first_poll · resolution | mixed `run<n>/k6_summary.json` |
| W1 · W2 · W3 · W4 | 투표 p50 · p95 · INSERT mean_exec · INSERT hit/call | `vote.med` · `vote.p(95)` · INSERT 행 | mixed `k6_summary.json` · `pgss.csv` |
| X1 | 혼합 랭킹 p50 | `ranking.med` | mixed `k6_summary.json` |
| O1 | REFRESH 중 / 밖 부하 랭킹 n · p50 · p95 · p99 | 아래 "REFRESH 중 조회" | `nginx_access.log.gz` + `refresh_log.txt` |
| O2 | REFRESH 중 / 밖 부하 투표 n · p50 · p95 · p99 (기록) | 〃 (대상만 다르다) | 〃 |

## 가설 H(E7a 읽기)

- 가설: 요청 하나가 votes 20만 행 조인 · 집계 대신 MV 22행 조회가 되므로, read RPS 가 E4 보다 크게 오르고 평균이 크게 준다
- 전제 예측: `explain.txt` 가 `ranking_mv` 를 읽고 `on votes` 가 없다. B1 ≪ 188.3 (E4)
- 효과 기준 (E4 카드와 같다): (a) 3회 범위 [최소, 최대] 가 겹치지 않고, (b) 중앙값 차이 |E7a − E4| / E4 ≥ 5%. 5% 이상 7% 미만이면 "문턱 근처"로 표시한다
- 크기 예측 (판정 밖): R1 ≥ 703.6 (E4 중앙값 70.36 의 10배). smoke 10 VU 가 이미 1,106–1,289 였다. 평균 ≈ 400 / R1

| 결과 (위에서부터 적용) | H(읽기) 판정 |
|---|---|
| H 전제(유효성 절)가 깨짐 | **판정 불가 (전제 깨짐)** |
| R1 · R2 둘 다 효과 있음, 개선 방향 (RPS ↑ · 평균 ↓) | **H 지지** (5–7% 면 "문턱 근처") |
| R1 · R2 둘 다 효과 있음, 악화 방향 | **H 기각 (악화)** |
| R1 · R2 중 하나만 효과 있음, 또는 방향이 서로 맞지 않음 | **판정 불가** — 평균 ≈ 400/RPS 라 이상하다. 원인을 notes 에 적는다 |
| R1 · R2 둘 다 효과 없음 | **H 기각 (효과 없음)** |

- R3 는 효과 있음 / 없음만 적는다. 크기 예측(R1 ≥ 703.6)의 맞음 / 틀림은 따로 적는다

### 병목 이동 판정 (기록 — 위에서부터 적용, 회차 중앙값으로)

- 예측: M4 는 180% 아래로 내려오고, A1 은 두 앱 모두 90% 이상이다 → 다음 병목 = 앱 CPU (앱당 1 vCPU)

| 조건 | 적을 문장 |
|---|---|
| M4 ≥ 180% | DB CPU 병목 유지 |
| M4 < 180%, A1 두 앱 모두 ≥ 90% | 다음 병목 = 앱 CPU |
| M4 < 180%, 한 앱만 ≥ 90% | 앱 CPU (round robin 쏠림 포함). R3 편차와 함께 적는다 |
| M4 < 180%, A1 < 90%, P1 평균 ≥ 36 | 다음 병목 = 앱 풀 상한 (20 × 2) |
| 그 밖 | 앱 밖(nginx · k6 클라이언트 · Windows 포트 포워딩) — 미분리. N1 · `conn_failed` 를 적는다. k6 호스트 CPU 는 수집하지 않는다 |

## 가설 H(E7a 반영)

- 가설: 투표는 그 뒤 처음 시작된 REFRESH 가 끝나야 보인다. 그래서 반영 지연은 REFRESH 간격과 소요 시간으로 정해진다
- 구조식 (투표 시점이 REFRESH 위상에 고르게 퍼진 경우, P = POLL_INTERVAL 100ms):
  - 평균 Ŵ = ΣI² / (2 ΣI) + F2평균 + P/2. I 는 그 회차의 F3 이웃 간격들이다. I 가 모두 T 이면 T/2 + F2평균 + P/2 ≈ 1,660ms
  - 최대 ≈ F3최대 + F2최대 + P
- 예측 (회차마다, `PROBE_INTERVAL=3700ms`):
  - L1 평균 ∈ [Ŵ − 200, Ŵ + 200] (≈ 1,460–1,860ms). ±200 은 위상 표본(약 32개)과 tick 지터의 여유다
  - L1 최대 ≤ F3최대 + F2최대 + 2P
  - unreflected = 0, samples 28–34
- 두 앱이 한 주기에 둘 다 REFRESH 하면(위상 차 > REFRESH 시간) I 가 짧은 간격과 긴 간격으로 갈린다. 그래도 Ŵ 식은 그대로 쓴다. 이 경우는 F1 · F3 와 함께 기록한다

| 결과 (위에서부터 적용) | H(반영) 판정 |
|---|---|
| 어느 회차든 F1 error > 0, 또는 refreshed 합 < ⌊회차 부하 초 / 3⌋ − 2 | **판정 불가** (REFRESH 가 계획대로 돌지 않았다) |
| 어느 회차든 unreflected > 0, 또는 L1 최대 > F3최대 + F2최대 + 2P | **H 기각** — 다음 REFRESH 에 반영되지 않은 표가 있다. 원인을 기록한다 |
| 어느 회차든 L1 평균이 [Ŵ − 200, Ŵ + 200] 밖 | **H 기각** — 구조식이 지연을 설명하지 못한다. F3 와 함께 적는다 |
| 그 밖 | **H 지지** |

- E4 의 지연(`lag_request_ms` 평균 0–0.042 · 최대 1ms)과 나란히 적는다
- 표 4 "실시간 반영" 칸에는 L1 평균 · 최대의 회차 중앙값을 적는다

## H(E7a 쓰기) — 기록만 (판정 · 누적에 쓰지 않는다)

- 예측: REFRESH 가 주기마다 votes 전체(약 100만 행)를 다시 집계하므로, postgres 에 주기적인 부하가 더해진다
- 예측: W4 ≈ E4 32.79 (±3%). 투표 1건이 쓰는 쿼리 · 인덱스는 E4 와 같다
- 예측: X1 ↓ · postgres CPU ↓. 랭킹 30/s 가 MV 조회로 가벼워진다
- 회차별로 E4 와 나란히 적을 것: W1 · W2 · 투표 p99, WALWrite 대기, `lock_wait`, O2
- E4 쓰기 꼬리(투표 p99 · WALWrite)는 "원인 미분리"(계획서 §12)다
  - REFRESH 가 같은 시각에 겹치면 분리는 더 어려워진다. O2 로 겹침만 보이고, 원인이라고 말하지 않는다

## REFRESH 중 조회 (O1 · O2 — 브리핑 결정 2, 기록)

- 대상:
  - O1 = 부하 랭킹 `GET /api/vote/1561/ranking?limit=5` (read · mixed 둘 다)
  - O2 = mixed 부하 투표 `POST /api/vote/1561/<선수>`, 측정 선수 806 은 뺀다
  - 측정 VU 조회(`limit=22`)는 둘 다에서 뺀다
- 구간: nginx 줄의 docker 기록 시각을 t 라 하면 요청 구간은 `[t − response_time, t]` 다
  - 이 구간이 어느 앱이든 refreshed 줄의 `[start, start + ms]` 와 겹치면 "REFRESH 중", 아니면 "밖"이다
- 회차 경계: manifest `runs[n].started_at` · `ended_at` 안에 t 가 든 줄만 쓴다. read 워밍업은 빠진다
- 회차마다 두 집합의 n · p50 · p95 · p99 를 낸다
  - 표 3 "REFRESH 중 조회 p95" 의 주값은 mixed O1 이다
  - read O1 은 앱 대기열(≈ 400/RPS)이 지배해서 REFRESH 영향이 묻힐 수 있다 — 기록만 한다
- 해석 조건 (notes 에도 적는다):
  - k6 클라이언트 지연이 아니라 **nginx upstream 응답 시간**(ms 분해능)이다
  - REFRESH 중 표본 n 은 작다. 주기 대비 REFRESH 가 3–6% 라서, mixed 30/s 기준 회차당 약 100–200 건이다
  - 앱 · nginx 시각은 같은 호스트(Docker VM) 시계다
  - refresh_log `ms` 에는 잠금 · 해제 왕복이 들어 있다
  - nginx upstream 은 IP 로 찍혀서, 앱별 분해에는 쓰지 않는다

## 유효성 조건 (하나라도 어긋나면 그 실행은 무효 → 재측정)

공통 (read · mixed 각 `manifest.json`):

기준 · 적용 · 커밋 · 카드:
- `base = "E4"` · `pg_conf = "base"` · `git.dirty = false` · `card.checked = true` · `card.sha256` = 커밋된 이 카드
- `applies` 가 이 순서이고, sha256 이 위 표와 같다:
  1. `sql/experiments/E4.sql` (sql · base)
  2. `sql/experiments/E7a.sql` (sql · id)
  3. `env/E7a.env` (env · id)
- `app_env = {"RANKING_SOURCE": "mv", "RANKING_REFRESH_MS": "3000"}`

설정 · 인덱스 · 데이터:
- `show` · `nondefault_settings` 가 E4 `032258Z` 와 이름 · 값 · sourcefile 모두 같다 (`shared_buffers` 128MB, sourcefile `/etc/postgresql/exp/base.conf`)
- `pending_restart_count = 0` · `file_settings_error_count = 0`
- votes 인덱스 5개가 E4 와 같다 (정의 · 크기, `idx_votes_game_player` 7,004,160 B 포함)
  - read: 최상위와 세 회차 `runs[].votes_indexes`
  - mixed: 회차마다 5개가 있다. 크기는 회차 끝 값이라 기록만 한다
- `ranking_mv` · `uidx_ranking_mv_game_player` 존재 — manifest 에 칸이 없어서 아래 셋으로 확인한다
  - `explain.txt` 에 `Seq Scan on ranking_mv`(또는 다른 ranking_mv 스캔)가 있다
  - refresh_log 에 refreshed 가 있다 (CONCURRENTLY 는 유니크 인덱스가 없으면 실패한다)
  - 동등성 조회 `\d ranking_mv`

자원 · 실행 환경:
- 자원 제한이 E4 와 같다: postgres 2e9 / 2GiB, app-1 · app-2 · redis 1e9 / 512MiB
- `redis_enabled.requested = false` · app_env 두 앱 모두 REDIS_ENABLED "false" · `redis_flushall = "OK"`
- `k6_version` v2.3.0
- `running_containers` 에 kbo-* 만 · `monitoring_stopped` = [prometheus, grafana]

회차:
- 세 회차 모두 `runs[].valid = true`
- 회차마다 `refresh_log.txt` 가 있고 F1 error = 0 (브리핑 결정 3)
  - 한 주기 2회 REFRESH(위상 차)와 skipped_running 은 무효가 아니다 — 기록 · 해석 대상

read:
- `votes_1561_after_reset = 200000` · 세 회차 `postmaster_start_time` 같음
- 회차마다 `k6_summary.json` 의 `stagger_ms = 10` · `conn_error_sleep_ms = 100` (수동 확인). `conn_failed.count` 는 기록한다
- 편차 ≤ 10%: RPS · p50 · 평균. p95 · p99 는 기록만 한다
  - p50 이 넘으면 재측정한다. 그 전에 nginx 로그를 저장해 notes "무효 실행"에 남긴다

mixed:
- 회차마다 `runs[].votes_1561_start = 200000` · `vote_failed_rate` ≤ 0.01
- 회차마다 `vote_dropped_iterations = 0` · `ranking_dropped_iterations = 0`
- `params.mixed` 가 E4 mixed 와 같고 `probe_interval` 만 3700ms 다
  - 같아야 하는 값: vote_rate 200 · ranking_rate 30 · poll_interval 100ms · probe_timeout 30s · probe_player 806 · 유저 구간
- 편차 ≤ 10%: 투표 p50 · 랭킹 p50
- `unreflected` 는 0 을 예상한다. 0 이 아니어도 무효가 아니다 — 원인과 함께 기록하고 H(반영) 판정에 쓴다

H 전제 (read — 깨지면 측정은 유효해도 H(읽기) 판정 불가):
- `explain.txt` 가 `ranking_mv` 를 읽고 `on votes` 가 없다
- 회차마다 pgss MV 랭킹 행(`FROM ranking_mv m`, toplevel t)이 정확히 하나이고, `calls` 와 `http_reqs.count` 의 차이가 count 의 1% 이내다
- 회차마다 pgss 에 live 랭킹 행(`FROM votes v … GROUP BY p.player_id`)이 없다 — 앱이 live 경로로 새지 않았다

## 함께 바뀌는 것 (변수 하나 원칙 점검 — 기록)

- 랭킹 SQL: live GROUP BY → `ranking_mv` JOIN players. 응답 모양 · `ORDER BY vote_count DESC LIMIT $2` 는 같다
- REFRESH 주기 부하: 3초마다 votes 약 100만 행 집계 + diff
  - smoke pgss 에서 REFRESH 최상위 행 mean 88.8ms, 호출당 shared_blks_read 약 4,978
  - 앱마다 pool 밖 DB 연결이 하나 늘어난다. pool max 20 은 그대로다
- read 에도 REFRESH 는 돈다. 바뀐 행이 없어도 전체 집계와 임시 테이블 생성 · 삭제(카탈로그 쓰기)가 생긴다
- mixed: REFRESH 마다 MV 의 바뀐 행(≤ 22)이 DELETE/INSERT 된다
  - MV 에 dead tuple 이 쌓이고 autovacuum 이 돌 수 있다. `wait_events.csv` · `pg_stat_io.csv` 의 autovacuum 행과 동등성 조회의 `n_dead_tup` 으로 기록한다
- 측정기: `PROBE_INTERVAL=3700ms` (위 절). 측정 투표 · limit=22 조회 빈도가 E4 와 다르다
- pgss: REFRESH 하위 행(toplevel f)이 REFRESH 마다 따로 쌓인다
  - REFRESH 비용은 toplevel t 행 하나로 본다
  - pgss 구간(회차 전체)과 refresh_log 구간(부하 구간)이 달라 횟수가 조금 다르다
- EXPLAIN SQL 은 MV 경로용(`perf/sql/explain_ranking_mv.sql`)이다
- docker stats 샘플 간격(약 3.2s)이 T(3s)와 비슷하다
  - REFRESH CPU 가 샘플에 맞물려 들어가므로 M4 의 REFRESH 몫은 정확하지 않다. REFRESH 의 DB 시간은 G1 total 로 본다

## 동등성 · 상태 기록 (kbo_db 읽기 전용 — SQL · 출력 · 시각을 notes 에 그대로 옮긴다)

| # | 확인 | 시점 | 조회 | 기대 |
|---|---|---|---|---|
| 1 | MV 경로 랭킹 분포가 시드와 같다 | read 직후, mixed 전 | `getRankingFromMv` SQL (1561, limit 22) 의 vote_count 별 선수 수 | {9092: 13, 9091: 2, 9090: 2, 9089: 2, 9088: 3} |
| 2 | MV 전체가 GROUP BY 와 같다 (쓰기 없음) | 〃 | `ranking_mv` ↔ `SELECT game_id, player_id, COUNT(*) FROM votes GROUP BY 1, 2` 양방향 EXCEPT | 양쪽 0행 · MV 118행 |
| 3 | 쓰기 뒤 REFRESH 가 GROUP BY 를 따라잡는다 | mixed 3회차 뒤, 부하 종료 후 7초 이상(2주기 이상) | #2 와 같은 조회 + MV 의 1561 합계 | 양쪽 0행 · 1561 합 = `runs[2].votes_1561_end` |

- 함께 남길 것: `\d ranking_mv`, MV 크기 · relpages, `pg_stat_user_tables` 의 ranking_mv `n_dead_tup` · `last_autovacuum`
- 행 단위 · 동점 집합 동등성은 E7-CODE 테스트(`server/test/db/ranking_source.test.js`)가 수용 때 통과했다. 여기서 다시 하지 않는다

## 기록 (판정에 쓰지 않는다 — notes.md 에 출처와 함께)

- read: R1~R3, p95 · p99, 실패율, `conn_failed`, M4 · A1 · N1, P1, B1, C1, C2, F1~F3, G1, O1, `explain.txt` 를 E4 와 나란히
- mixed: W1~W4 · X1, 투표 p99 · 랭킹 p95/p99, `vote_status` · `vote_fail_codes`, `vus_peak`, L1 전체, F1~F3, G1, O1 · O2, `lock_wait`, postgres CPU
- 요청당 DB CPU-ms 는 read 만 계산한다 (mixed 는 고정 도착률이라 RPS 분모가 의미 없다)

## 해석 주의

- 1학기 수치와 비교하지 않는다. mixed 랭킹 수치와 read(400 VU) 도 서로 비교하지 않는다
- E4 read 이점은 전 페이지 all-visible 상태의 최선값이었다. MV 경로의 요청은 votes 를 읽지 않으므로 이 조건의 영향을 받지 않는다. REFRESH 비용만 그 영향을 받는다
- read 처리량은 로컬에서 앱당 1 vCPU 한도에서 나온 값이다. 이번에는 RPS 가 크게 올라 Windows 포트 포워딩 · k6 클라이언트 한계가 섞일 수 있다. 앱 사양이 다른 클라우드에서는 크기가 달라진다
- read 는 closed 400 VU 라 평균 ≈ 400/RPS 다. R1 과 R2 는 정보가 겹친다
- O1 · O2 는 nginx upstream 응답 시간이다 (위 해석 조건)
- L1 은 측정 VU 한 명의 표본(회차당 약 32개)이다. 평균은 위상이 고르게 퍼졌다는 전제에 기대고 있다

## 누적 기준

- **누적하지 않는다.** E7a 와 E7b 는 서로 대안이다 (계획서 §5). E7b 의 기준은 E4 그대로다
- 이 세션은 `perf/bases/` 를 만들지 않는다

## 데이터 전제

- 1561 은 상위 13명이 9,092표 동점이다 — 랭킹 응답의 선수 구성 · 순서는 판정에 쓰지 않는다
- 반영 지연 측정 선수 P = 806 (9,088표, 동점 13명 밖)

## notes.md 에 남길 E7a 고유 항목

- 표 3 E7a 행:
  - 랭킹 RPS · p50/p95 · 평균
  - 반영 지연 평균 · 최대
  - REFRESH 소요 평균 · p95 · 최대 (read · mixed 따로)
  - REFRESH 중 조회 p95 (mixed O1 주값, read O1 · O2 는 함께)
  - 두 앱의 REFRESH 빈도
- 병목 이동 판정, `perf/results/SUMMARY.md` E7a 행 (표 4 "실시간 반영" = L1)
- 브리핑 정정: read 부하는 `limit=5` 다
- 결론 문장 후보: "읽기를 미리 집계하면 처리량 한계는 DB 밖으로 옮겨 가지만, 그 대가로 주기만큼의 반영 지연이 생긴다 — 지연 0 이 필요하면 E7b(쓰기 비용) 또는 Redis"
