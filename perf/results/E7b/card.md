# E7b — 사전 집계: 집계 테이블 + 트리거 (read + mixed 분산 + mixed 집중)

- 기준 상태: E4 — `perf/bases/E4.list` = `sql/experiments/E4.sql` 한 줄. 누적된 변경: votes `(game_id, player_id)` 인덱스 (E2 누적 안 함, E7a 누적 안 함 — 대안)
  - 비교 기준
    - read ①: E4 `perf/results/E4/20261118T032258Z/` · E7a `perf/results/E7a/20261118T073707Z/`
    - mixed 분산 ②: E4 `perf/results/E4/20261118T033155Z/` · E7a `perf/results/E7a/20261118T074527Z/`
    - mixed 집중 ③: 이번 실험의 ②
- 바꾸는 변수: DB 모드 랭킹 구조 — 매 요청 GROUP BY(live) → 투표마다 트리거가 갱신하는 `ranking_agg` 조회
  - 읽기 경로(`RANKING_SOURCE=agg`)와 유지 장치(AFTER INSERT 트리거 upsert)는 계획서 §5 "E7b = 집계 테이블 + 트리거"라는 설계안 하나다. 나누지 않는다
    - 트리거 없는 집계 테이블은 값이 갱신되지 않는다. 읽기 없이 트리거만 있으면 비용만 생긴다
  - ③ 은 같은 적용물에 **부하 조건 하나**(`FAULT_VOTE_PLAYER=244`)만 바꾼 두 번째 측정점이다. ③ 은 ② 와만 비교한다
- 적용물: 코드는 E7-CODE(`bf6b58c`) 수용분이다. 이 실험에서 server · perf 측정 코드 · DDL · env · nginx 설정은 바꾸지 않는다
  - `perf/sql/experiments/E7b.sql` — `ranking_agg`(PK (game_id, player_id), FK 없음) · votes 초기 적재 · `ranking_agg_on_vote_insert()` · `trg_votes_ranking_agg`(AFTER INSERT FOR EACH ROW, `ON CONFLICT DO UPDATE +1`)
    - 적용은 `LOCK TABLE votes IN SHARE ROW EXCLUSIVE MODE` 를 건 트랜잭션 하나에서 한다
  - `perf/env/E7b.env` — `RANKING_SOURCE=agg` 한 줄 (`RANKING_REFRESH_MS` 없음)
  - `perf/pg/E7b.conf` 는 없다 (`pg_conf = base`)
  - sha256 (커밋 `18fc384` 기준 파일 — 작업 트리 clean 에서 계산):

    | 파일 | sha256 |
    |---|---|
    | `perf/sql/experiments/E4.sql` | `5c93af47164b5988ee3e4b13a62c3d4da9e4484f9046e2ffc17b989b19a4bf07` |
    | `perf/sql/experiments/E7b.sql` | `35f1f0836996e92f5587ae78bce15dc41bdac4381d9197eecf7f46a3f038c20c` |
    | `perf/env/E7b.env` | `6934199f988bfead0a3298aee7d0dbcc0dc3b8259b222f193cd65a442b3f09e3` |
    | `perf/bases/E4.list` | `db0384a3cacdd918917083aeb7d03c95fe3ac05a9b6a8282a87e46bc3ca5009a` |

- 분석물 (측정 경로 밖. 측정 전에 smoke 로 동작을 확인해 커밋하고, sha256 은 notes 에 적는다):
  - nginx 로그 (read ① 만) — `run_experiment.sh` 직후 E7a 와 같은 고정 명령으로 저장한다 (손으로 고치지 않는다):
    `docker logs -t --since <manifest.started_at> --until <manifest.ended_at> kbo-nginx 2>&1 | gzip > perf/results/E7b/<스탬프>/nginx_access.log.gz`
  - 소켓 상태 (read ① 만, 사용자 결정 2026-11-18 — 수집 범위는 카드 게이트에서 nginx + 두 앱으로 확정) — 아래 "nginx 상태 교대 — 소켓 상태 확인"
  - 분석 스크립트 `perf/analysis/E7b_*.py` — nginx 로그 파서는 `perf/analysis/E7a_refresh_overlap.py` 를 재사용한다(`iso_ms` · `parse_rt` · `classify`)
- 실행 (사용자 승인 후, 순서대로):
  1. read smoke + 소켓 수집 시험: `SMOKE_VUS=400 SMOKE_DURATION=30s SMOKE_WARMUP=30s bash perf/scripts/run_experiment.sh E7b --base E4 --smoke`
  2. mixed smoke 분산: `bash perf/scripts/run_experiment.sh E7b --base E4 --test mixed --smoke`
  3. mixed smoke 집중: `FAULT_VOTE_PLAYER=244 bash perf/scripts/run_experiment.sh E7b --base E4 --test mixed --smoke`
  4. ① 본 측정 read (소켓 수집과 함께): `bash perf/scripts/run_experiment.sh E7b --base E4` → 바로 nginx 로그 · 소켓 파일 저장 → 동등성 #1 · #2
  5. ② 본 측정 mixed 분산: `bash perf/scripts/run_experiment.sh E7b --base E4 --test mixed` → 바로(다음 리셋 전에) 동등성 · 상태 #3 + WAL 조회
  6. ③ 본 측정 mixed 집중: `FAULT_VOTE_PLAYER=244 bash perf/scripts/run_experiment.sh E7b --base E4 --test mixed` → 바로 동등성 · 상태 #4 + WAL 조회
  - `REDIS_ENABLED=false`(기본값)로 둔다. ③ 의 `FAULT_VOTE_PLAYER` 말고는 부하 env 를 모두 기본값으로 둔다 (`PROBE_INTERVAL` = 기본 1s, E4 와 같음)
  - `STAGGER_MS` · `CONN_ERROR_SLEEP_MS` · `PROBE_INTERVAL` · `FAULT_VOTE_PLAYER` 를 셸에 남기지 않는다 (③ 은 명령 앞 인라인으로만)
- 테스트:
  - read: `perf/k6/ranking.js` — VU 400(closed) · 2분 × 3 · 워밍업 30초, `GET /api/vote/1561/ranking?limit=5`
  - mixed: `perf/k6/mixed_1561.js` — 투표 200/s + 랭킹 30/s(limit=5) + 측정 VU 1개(P = 806, limit=22, `PROBE_INTERVAL` 1s), 2분 × 3
    - 회차마다 리셋 → DDL(E4 · E7b) → 재생성 → 워밍업 30초(랭킹만)
  - ③ 집중: 부하 투표 200/s 를 모두 선수 **244** 에게 보낸다 (`perf/k6/mixed_1561.js:412`). 투표 유저는 그대로 서로 다르다 (UNIQUE 충돌 없음)
    - `FAULT_VOTE_PLAYER` 는 이름이 "검사용"이지만 여기서는 **측정 변수**다 (manifest `params.mixed.fault_vote_player` · k6 요약 `config.fault_vote_player` 에 남는다)
    - 244 = 9,092표 동점 13명(244 · 252 · 261 · 324 · 361 · 384 · 395 · 443 · 451 · 495 · 533 · 683 · 705) 중 id 순 첫 번째 (카드 게이트, 사용자). "인기 선수"라는 뜻만 있다 — DB 쪽에서는 13명 중 누구를 골라도 같다
    - 806(P)은 쓰지 않는다 — k6 는 `FAULT_VOTE_PLAYER` 가 1561 선수인지, P 가 아닌지 검사하지 않는다
- 확인 수치 (db-tuning-plan.md 표 3 E7b 행): 랭킹 RPS · p50/p95, 혼합 테스트 시 투표 p50/p95(E4 대비), 락 대기 발생 횟수, 반영 지연(즉시 반영 여부)
  - "락 대기 발생 횟수"는 정확한 횟수로 얻을 수 없다 (1초 샘플 · `log_lock_waits` 문턱 = `deadlock_timeout` 1s, 설정은 바꾸지 않는다)
  - 대신 세 지표 L1 · U1/U2 · W2/W99 를 나란히 적는다 (오케 결정 4). notes "계획 변경"에 적는다

## 측정 전 근거 (smoke — E7-CODE 시점, 작업 트리 dirty. 판정에 쓰지 않는다)

- read smoke `perf/results/_smoke/E7b/20261118T061446Z/explain.txt`:
  - `Seq Scan on ranking_agg a` (Filter game_id = 1561, Rows Removed 96) → Hash Join players → top-N heapsort
  - ranking_agg Buffers shared hit=1, Execution 0.534ms
  - **집계 테이블 118행 전체가 힙 1페이지 안에 있다**
- mixed smoke `perf/results/_smoke/E7b/20261118T061729Z/run1/pgss.csv` (20/s · 10s):
  - 트리거 upsert 행(`toplevel = f`, `INSERT INTO ranking_agg … ON CONFLICT`) calls 212 = 투표 INSERT calls 212, mean 0.091ms · max 0.473ms
  - 투표 INSERT(toplevel) mean 0.826ms — 콜드 · 저부하 값이다
  - 반영: first_poll 10 / samples 10, `lag_request_ms` 평균 · 최대 0 / 0
  - 세 회차 `lock_wait.lock_sessions = 0`

## 판정 지표

| 기호 | 지표 | 계산 | 출처 |
|---|---|---|---|
| R1 · R2 · R3 | 랭킹 RPS · 평균 · p50 | `http_reqs.rate` · `http_req_duration.avg` · `.med` | read `run<n>/k6_summary.json` |
| M4 · A1 · N1 | postgres · app-1/app-2 · nginx CPU 회차 평균 | `cpu_perc` 평균 | `run<n>/docker_stats.csv` |
| N2 | nginx 고 CPU 샘플 비율 | nginx CPU > 300% 인 샘플 수 / 전체 샘플 수 (E7a notes 의 상태 구분과 같은 문턱). E7a read 도 같은 식으로 다시 계산한다 | 〃 |
| P1 | active client backend 수 평균(최대) | `wait_events.csv` 의 kbo_db client backend 중 active | `run<n>/wait_events.csv` |
| C1 · B1 · C2 | 집계 랭킹 행 mean_exec · hit/call · 요청당 DB CPU-ms | `FROM ranking_agg a` 행. C2 = M4 × 10 / R1 | `pgss.csv` · `docker_stats.csv` · `k6_summary.json` |
| W1 · W2 · W99 | 투표 p50 · p95 · p99 | `vote.med` · `p(95)` · `p(99)` | mixed `k6_summary.json` |
| W3 · W4 | 투표 INSERT(toplevel t) mean_exec · hit/call | 하위 트리거 · FK 검사 시간과 버퍼가 들어 있다 | mixed `pgss.csv` |
| U1 · U2 | 트리거 upsert(toplevel f) mean_exec · max / stddev | `INSERT INTO ranking_agg … ON CONFLICT` 행. calls 도 적는다 | 〃 |
| L1 | 행 잠금 대기 세션·초 | `Lock:transactionid` + `Lock:tuple` 행 수 (`by_event` 로 따로) | `manifest.json` `runs[].lock_wait` · `wait_events.csv` |
| L2 | 대기 종류별 샘플 | `LWLock:*`(BufferContent · WALWrite · MultiXact* 따로) · `IO:*`(WALSync 등), INSERT 세션 기준 | `wait_events.csv` |
| T1 | 커밋 flush 체류 시간 추정 | (INSERT 세션의 `IO:WALSync` + `LWLock:WALWrite` 행 수 / 샘플 수) ÷ 200/s — 리틀의 법칙 | 〃 · `manifest.json` |
| D1 | 투표 · 랭킹 dropped, `vus_peak` | `vote_dropped_iterations` · `ranking_dropped_iterations` | `manifest.json` `runs[]` · `k6_summary.json` |
| X1 | 혼합 랭킹 p50 | `ranking.med` | mixed `k6_summary.json` |
| F | 반영 | `reflect_lag` 의 samples · reflected · unreflected · incomplete · first_poll · `lag_request_ms` 평균 / 최대 | 〃 |
| S1 | TCP 소켓 상태 (nginx · app-1 · app-2) | sockstat `TCP: inuse · orphan · tw · alloc` (2초) | `<read 스탬프>/sockstat_{nginx,app1,app2}.txt` (수동) |

## 가설 H(E7b 읽기)

- 가설: read 에는 쓰기가 없어서 `ranking_agg` 는 정적이다. 요청 하나는 22행 조회 + players 조인이다
  - 따라서 (a) E4 보다 크게 개선된다
  - (b) E7a(같은 크기 조회 + 3초마다 REFRESH)와 같은 수준이다. 둘의 DB 쪽 차이는 REFRESH 몫뿐이다
- 전제 예측: `explain.txt` 가 `ranking_agg` 를 읽고 `on votes` 가 없다. B1 ≈ 11 (E7a 11.00, E4 188.3)
- (a) 효과 기준 (E4 · E7a 카드와 같다): 3회 범위 비겹침 AND 중앙값 차이 ≥ 5%. 5–7% 는 "문턱 근처"로 표시한다
  - 크기 예측 (판정 밖): R1 ≥ 703.6 (E4 70.36 의 10배)
- (b) 대등 기준 (**카드 게이트 확정, 사용자: 10%**): |E7b − E7a| / E7a < 10% (R1 · R2 각각) → "대등"
  - E7a read 회차 편차가 7.67 · 7.72% 라서 5% 는 회차 흔들림 안에 든다

| 결과 (위에서부터 적용) | H(읽기) 판정 |
|---|---|
| H 전제(유효성 절)가 깨짐 | **판정 불가 (전제 깨짐)** |
| (a) R1 · R2 둘 다 개선 방향으로 효과 있음 AND (b) R1 · R2 둘 다 대등 | **H 지지** |
| (a) 지지, (b) 어느 하나라도 차이 ≥ 10% 이고 범위 비겹침 | **(a) 지지 · (b) 기각** — 방향과 N2(E7b vs E7a)를 함께 적는다. 차이가 교대 비율로 설명되는지 본다 |
| (a) 지지, (b) 차이 ≥ 10% 이지만 범위가 겹침 | **(a) 지지 · (b) 판정 불가** |
| (a) R1 · R2 중 하나만 효과 있음, 또는 방향이 서로 맞지 않음 | **판정 불가** — 원인을 적는다 |
| (a) 둘 다 효과 없음 또는 악화 | **H 기각** |

- R3 는 효과 있음 / 없음만 적는다

### 병목 이동 (기록 — E7a 와 같은 표, 회차 중앙값)

| 조건 | 적을 문장 |
|---|---|
| M4 ≥ 180% | DB CPU 병목 유지 |
| M4 < 180%, A1 두 앱 모두 ≥ 90% | 다음 병목 = 앱 CPU |
| M4 < 180%, 한 앱만 ≥ 90% | 앱 CPU (round robin 쏠림 포함) |
| M4 < 180%, A1 < 90%, P1 평균 ≥ 36 | 다음 병목 = 앱 풀 상한 (20 × 2) |
| 그 밖 | 앱 밖(nginx · k6 · Windows 포트 포워딩) — 미분리. N1 · N2 · S1 판정을 함께 적는다 |

## nginx 상태 교대 — 소켓 상태 확인 (read ①, 기록 · 판정)

- 가설 (E7a 이상치 1, 미검증):
  - upstream keepalive 가 없다 (`nginx/nginx.conf:9-12`. `proxy_http_version` 지시어가 없어 HTTP/1.0 · 요청마다 새 연결)
  - 그래서 nginx → 앱 연결의 TIME_WAIT 가 쌓여 출발 포트가 찬다 → nginx CPU ↑ · RPS ↓ → TIME_WAIT 가 풀리면(약 60초) 회복한다
- 수집 위치 (카드 게이트, 사용자): **nginx + app-1 + app-2**
  - HTTP/1.0 · `Connection: close` 에서 Node 가 먼저 닫으면 TIME_WAIT 는 앱 netns 에 남는다. nginx 만 재면 tw ≈ 0 이 "위치가 다름"일 수 있다
- 수집 (측정 경로 밖, 수동)
  - read 시작 전 컨테이너마다 백그라운드로 시작하고, 끝나면 종료한다:
    `MSYS_NO_PATHCONV=1 docker exec <컨테이너> sh -c 'while :; do date -u +%FT%TZ; cat /proc/net/sockstat; sleep 2; done' > <임시 파일>`
  - 끝난 뒤 `perf/results/E7b/<read 스탬프>/sockstat_nginx.txt` · `sockstat_app1.txt` · `sockstat_app2.txt` 로 옮긴다
  - 같은 때 컨테이너마다 한 번만 읽어 `sockstat_sysctl.txt` 에 함께 저장한다: `/proc/sys/net/ipv4/ip_local_port_range` · `tcp_max_tw_buckets` · `tcp_fin_timeout` · `tcp_tw_reuse`
  - 시각 형식(busybox · node 이미지 `date`)은 smoke 1 에서 확인한다
  - 수집 셸 3개 · 2초 간격은 미미한 부하로 미리 등록한다 ("다른 부하" 예외)
- 상한 (N = nginx 의 출발 포트 수, `ip_local_port_range` 에서. E7a 측정 뒤 값 32768–60999 이면 28,232)
  - B_nginx = min(nginx `tcp_max_tw_buckets`, N)
    - **수정 (2026-11-18, smoke 관측 뒤 · 본 측정 전, 사용자 결정)**: 처음 등록은 2 × N(upstream 앱 두 개)이었다
    - read smoke `perf/results/_smoke/E7b/20261118T083433Z/`(소켓 파일은 결과 폴더 밖)에서 nginx tw 가 28,506–29,165 에서 평평해졌다 — N(28,232) 근처이고 2N(56,464)에는 다가가지 않았다
    - 2N 으로 두면 메커니즘이 맞아도 비율이 0.5 근처라 "지지"가 나올 수 없다. 다른 판정 줄(0.9 · 0.5 · 전환 2회 · tw 하강)은 바꾸지 않는다. notes "계획 변경"에 적는다
  - B_app = min(그 앱 `tcp_max_tw_buckets`, N) — 앱 쪽 TIME_WAIT 튜플은 (앱:3000, nginx:출발 포트)
  - sysctl (smoke, 세 컨테이너 같음): `ip_local_port_range` 32768–60999 · `tcp_max_tw_buckets` 65536 · `tcp_fin_timeout` 60 · `tcp_tw_reuse` 2 → B_nginx = B_app = 28,232
- 정렬: S1 의 시각과 nginx 로그 4초 구간 RPS · docker_stats nginx CPU 를 회차 구간(manifest `runs[]`) 안에서 맞춘다

| 결과 (회차마다, 위에서부터) | 판정 |
|---|---|
| 수집 누락 · 구간 공백 > 10초, 또는 회차에 교대가 없다 (N2 = 0 또는 1) | **판정 불가** |
| 고 CPU 구간 시작이 (nginx tw ≥ 0.9 B_nginx 또는 어느 앱 tw ≥ 0.9 B_app) 과 맞고 tw 가 내려간 뒤 저 CPU 로 돌아온다 — 회차 안 전환 2회 이상 | **지지** — 어느 netns 인지 적는다 |
| 교대는 있는데 세 곳 모두 tw 최대 < 0.5 × 각 B | **기각 (TIME_WAIT 포화 아님)** |
| 그 밖 | **판정 불가** — 관측을 적는다 |

- 실험 판정: 세 회차가 같으면 그 판정, 갈리면 **판정 불가**(회차별 판정을 적는다)
- keepalive 변경 여부는 Redis 단계 브리핑에서 정한다. 이 실험은 설정을 바꾸지 않는다

## 가설 H(E7b 반영)

- 가설: 트리거가 투표 INSERT 와 같은 트랜잭션에서 집계를 +1 한다. 그래서 201 응답 전에 커밋되고, 그 뒤 첫 조회에 보인다 (E4 live 와 같은 즉시)
- 예측 (② · ③ 회차마다): unreflected = 0, first_poll = reflected, `lag_request_ms` 평균 ≤ 1ms · 최대 ≤ 1ms
  - E4: 평균 0–0.042 · 최대 1 · first_poll 120/120

| 결과 (위에서부터) | 판정 |
|---|---|
| 어느 회차든 unreflected > 0, 또는 first_poll < reflected | **H 기각** — 원인을 적는다 |
| 그 밖 | **H 지지** |

- ③ 에서도 P(806)는 경합 행이 아니다. 경합 행의 반영은 직접 재지 않는다 (구조상 같은 트랜잭션이라 즉시)
- 표 4 "실시간 반영" 칸은 "즉시"로 적고, F 의 회차 중앙값을 붙인다

## 가설 H(E7b 쓰기 · 분산) — ② 를 E7a mixed 와 비교한다 (E4 는 나란히 기록)

- 가설: 투표 1건에 트리거 upsert 1건(집계 행 갱신 + WAL)이 더해져 투표의 DB 실행 시간이 는다
  - 21명 순환이라 같은 행으로 가는 투표 간격은 약 105ms 다. 행 잠금 보유 시간(수 ms 이하)이 겹칠 일이 거의 없다
- 주지표 (카드 게이트, 사용자): 서버 쪽 W3. 종단 W1 · W2 · W99 는 보조 — 회차 범위 비교와 함께 적는다 (E4 투표 p95 편차 80.7% — 종단 꼬리는 흔들림이 커서 판정에 쓰지 않는다)
- 비교의 뜻
  - E7a 와 비교: live 랭킹 부하가 없다는 점은 같다
    - E7a 쪽에만 REFRESH 부하가 있다
    - `PROBE_INTERVAL` 이 다르다 (E7a 3.7s, ② 1s — 측정 투표 0.27/s vs 1/s)
  - E4 와 비교: "live 랭킹 집계 CPU 경합 제거"의 효과가 섞인다. 기록만 한다
- 예측
  - W3: E7a 0.1271 [0.1242, 0.1295] 보다 크다. 구조식 W3(②) ≈ W3(E7a) + U1(②) (smoke U1 0.091 → +50–80% 규모, 판정 밖)
  - W4: E7a 30.53 보다 크다 (집계 힙 · PK 인덱스 페이지)
  - W1 · W2: E7a(2.835 · 4.076ms) 대비 증가가 5% 아래다 ("작음" — 종단 지연에는 앱 · 네트워크가 지배한다)
  - L1 = 0 (세 회차)

| 결과 (위에서부터) | H(쓰기·분산) 판정 |
|---|---|
| U1 calls ≠ INSERT calls (어느 회차든) | **판정 불가** — 트리거가 모든 투표에 돌지 않았다 |
| W3 효과 있음 (비겹침 AND ≥ 5%), 증가 방향 | **H 지지** — W1 · W2 의 문턱 통과 여부를 함께 적는다 |
| W3 효과 없음 | **H 기각** — 트리거 비용이 DB 실행 시간에 보이지 않는다. 원인을 적는다 |
| W3 감소 방향 효과 | **판정 불가** — 원인을 적는다 |

- 부가 예측: L1 > 0 이 한 회차라도 있으면 "분산에서도 행 잠금 대기 관측"으로 예측 빗나감을 적는다. 위 판정은 바꾸지 않는다
- 기록: W99 · 투표 평균, L2(특히 `LWLock:WALWrite` — E4 27/14/32, E7a 0/0/5), X1, postgres CPU, `vote_status` · `vote_fail_codes`

## 가설 H(E7b 쓰기 · 집중) — ③ 을 ② 와 비교한다

- 가설: 부하 투표가 모두 같은 `(1561, 244)` 집계 행을 갱신한다
  - `ON CONFLICT DO UPDATE` 가 그 행의 잠금을 투표 트랜잭션 커밋(WAL flush)까지 잡는다
  - 뒤 투표는 그 행에서 줄을 선다 → `Lock:transactionid`(대기자가 둘 이상이면 `Lock:tuple`)
  - 대기 시간은 upsert 실행 시간 안에 들어가므로 U1 이 는다
- ③ − ② 의 귀속
  - `ranking_agg` 118행(1561 은 22행)은 ② 에서도 힙 1페이지 · PK 인덱스 1페이지를 함께 쓴다 (smoke explain hit=1)
    - 그래서 페이지 수준 경합(`LWLock:BufferContent`)은 ② 에도 있다. **BufferContent 는 "같은 키 인덱스 페이지 경합"으로 귀속하지 않는다** (오케 결정 1 의 귀속을 카드 게이트에서 정정 — notes "계획 변경"에 적는다)
    - ③ − ② 의 차이는 "같은 행"에서 온다
  - "같은 행"에는 행 잠금 말고도 둘이 섞인다 (아래 "함께 바뀌는 것"):
    - 같은 튜플의 HOT 체인 길이
    - FK 검사가 같은 players 행에 거는 `FOR KEY SHARE`(대기 없음 · multixact)
  - 행 잠금 몫은 L1 로만 따로 본다. 트리거 없는 집중 기준(E4 · E7a 집중)은 재지 않는다 (사용자 — 일정) — 한계로 적는다
- 주지표 (카드 게이트, 사용자): U1(문턱 **20%**) + L1. W2 · W99 · D1 은 보조 (범위 비교와 함께 적는다)
  - 20% 근거: U1 기준값이 약 0.1ms 라 5% 는 마이크로초 차이다 — HOT 체인 같은 작은 효과를 행 잠금으로 오인하지 않는다. 아래 크기 예측(약 +100%)보다 충분히 낮다
- 크기 예측 (판정 밖, 기록)
  - 보유 시간 h ≈ T1(②) + U1(②), 이용률 ρ = 200/s × h
  - 무작위 도착이면 대기 증가 ΔU1 ≈ ρ·h / (2(1 − ρ)) 근처다
  - **k6 constant-arrival-rate 는 반복 시작을 거의 같은 간격(5ms)으로 둔다** — 겹침은 앱 · 네트워크 지터에서만 생긴다. 그래서 실제 대기는 이 값보다 작을 것이다
  - E4 mixed 의 `IO:WALSync` 샘플로 대입하면 T1 ≈ 0.6–0.8ms, ρ ≈ 0.15–0.2 규모다. 측정 뒤 ② 원본으로 다시 계산한다
  - **L1 = 0 으로도 나올 수 있다** (1초 샘플이 짧은 대기를 놓친다)

| 결과 (위에서부터) | H(쓰기·집중) 판정 |
|---|---|
| ③ 의 U1 calls ≠ INSERT calls, 또는 ③ 의 `params.mixed.fault_vote_player` ≠ 244 | **판정 불가** |
| U1 효과 있음 (③ > ②, 비겹침 AND ≥ 20%) AND L1 이 한 회차 이상 > 0 | **H 지지** — 행 잠금 대기가 관측됐다 |
| U1 효과 있음, L1 = 0 (세 회차) | **H 부분 지지** — 같은 행 비용은 늘었지만 행 잠금으로 귀속하지 못한다 (HOT 체인 · 샘플 누락과 분리 불가) |
| U1 효과 없음, L1 > 0 | **판정 불가** — 지표가 서로 맞지 않는다. 원인을 적는다 |
| U1 효과 없음, L1 = 0 | **H 기각 (이 부하에서)** — "200/s 균등 간격에서 행 잠금 경합이 측정 범위 밖"으로만 적는다. 트리거 일반에 경합이 없다는 주장은 하지 않는다 |

- D1: ③ 의 투표 dropped > 0 은 **무효가 아니라 "쓰기량 유지 실패" 결과 지표**다 (계획서 §12 "mixed dropped"). `vus_peak` 가 투표 상한 1,000 에 닿았는지 함께 적는다
- 결과가 기각 · 부분 지지여도 도착률을 올린 추가 측정은 하지 않는다 (브리핑 범위 — 분산 vs 집중 두 점)
- 기록: ③ 의 W1 · W2 · W99 · W3 · W4 (② · E7a · E4 와 나란히), L2(BufferContent · MultiXact* · WALWrite), X1, postgres CPU

## 유효성 조건 (하나라도 어긋나면 그 실행은 무효 → 재측정)

공통 (①②③ 각 `manifest.json`):

기준 · 적용 · 커밋 · 카드:
- `base = "E4"` · `pg_conf = "base"` · `git.dirty = false` · `card.checked = true` · `card.sha256` = 커밋된 이 카드
- `applies` 가 이 순서이고 sha256 이 위 표와 같다:
  1. `sql/experiments/E4.sql` (sql · base)
  2. `sql/experiments/E7b.sql` (sql · id)
  3. `env/E7b.env` (env · id)
- `app_env = {"RANKING_SOURCE": "agg", "RANKING_REFRESH_MS": ""}` (E7b smoke manifest 의 모양)

설정 · 인덱스 · 데이터:
- `show` · `nondefault_settings` 가 E4 `032258Z` 와 이름 · 값 · sourcefile 모두 같다 (`shared_buffers` 128MB, sourcefile `/etc/postgresql/exp/base.conf`)
- `pending_restart_count = 0` · `file_settings_error_count = 0`
- votes 인덱스 5개가 E4 와 같다 (`idx_votes_game_player` 7,004,160 B 포함 — read 는 최상위 + 세 회차, mixed 는 회차마다 5개 · 크기는 기록)
- 회차마다 `refresh_log.txt` 가 없다 (agg 는 스케줄러를 켜지 않는다)
- `ranking_agg` · 트리거 존재 — manifest 에 칸이 없어서 `explain.txt`(아래 H 전제) · pgss upsert 행 · 동등성 조회의 `\d` 로 확인한다

자원 · 실행 환경:
- 자원 제한이 E4 와 같다 (postgres 2e9 / 2GiB, app-1 · app-2 · redis 1e9 / 512MiB)
- `redis_enabled.requested = false` · 두 앱 REDIS_ENABLED "false" · `redis_flushall = "OK"`
- `k6_version` v2.3.0
- `running_containers` 에 kbo-* 만 · `monitoring_stopped` = [prometheus, grafana]

회차:
- 세 회차 모두 `runs[].valid = true` (health · k6 exit · 실패율 ≤ 1% — mixed 는 투표 실패율 포함. ③ 도 같다: 단일 행 upsert 라 교착은 구조적으로 없고 실패는 예상하지 않는다)

read ①:
- `votes_1561_after_reset = 200000` · 세 회차 `postmaster_start_time` 같음
- 회차마다 `stagger_ms = 10` · `conn_error_sleep_ms = 100` (수동). `conn_failed.count` 는 기록한다
- 편차 ≤ 10%: R1 · R3 · R2. p50 이 넘으면 재측정하고, 그 전에 nginx 로그를 저장해 notes "무효 실행"에 남긴다

mixed ② (분산):
- 회차마다 `votes_1561_start = 200000` · `vote_failed_rate` ≤ 0.01
- 회차마다 `vote_dropped_iterations = 0` · `ranking_dropped_iterations = 0`
- `params.mixed` 가 E4 mixed `033155Z` 와 **완전히 같다** (`probe_interval` 1s · `fault_vote_player` null)
- 편차 ≤ 10%: 투표 p50 · 랭킹 p50

mixed ③ (집중):
- 회차마다 `votes_1561_start = 200000` · `vote_failed_rate` ≤ 0.01 · `ranking_dropped_iterations = 0`
- `params.mixed` 가 ② 와 같고 `fault_vote_player` 만 244 다
- 편차 ≤ 10%: 랭킹 p50 만
  - 투표 p50 편차는 **결과로 기록**한다 (경합이 회차마다 다르게 나올 수 있다)
  - 10% 를 넘으면 그 사실을 H(집중) 해석에 적고, 판정은 U1 범위로 한다
- `vote_dropped_iterations` 는 유효성 밖이다 (결과 지표 D1)

H 전제 (깨지면 측정은 유효해도 해당 H 판정 불가):
- read: `explain.txt` 가 `ranking_agg` 를 읽고 `on votes` 가 없다
- read: 회차마다 pgss 집계 랭킹 행(`FROM ranking_agg a`, toplevel t)이 하나이고, calls 와 `http_reqs.count` 차이가 1% 이내다
- read: live 랭킹 행(`FROM votes v … GROUP BY`)과 `ranking_mv` 행이 없다
- mixed: 회차마다 U1 calls = 투표 INSERT calls (트리거가 모든 투표에 돌았다)

## 함께 바뀌는 것 (변수 하나 원칙 점검 — 기록)

E4 대비 (①②③ 공통):
- 랭킹 SQL: live GROUP BY → `ranking_agg` JOIN players. 응답 모양 · `ORDER BY vote_count DESC LIMIT $2` 는 같다
- 투표 쓰기 경로: 투표 1건마다 트리거 upsert 1건이 더해진다
  - 집계 행 잠금 · 집계 힙/PK 페이지 갱신 · WAL 이 는다
  - pgss 에 하위 행(toplevel f)이 생긴다
  - 앱의 투표 쿼리 수 · 순서(`castVoteDB` 2개)는 그대로다
- 리셋 뒤 DDL 적용에 `ranking_agg` 생성 · 초기 적재 · 트리거 생성이 더해진다 (회차 준비 시간 증가, 부하 구간 밖)
- EXPLAIN SQL 은 `perf/sql/explain_ranking_agg.sql` 이다
- 분리안 "트리거만 + live 읽기"는 트리거 쓰기 비용을 깨끗하게 분리하는 대안이지만 재지 않는다 (추가 기준선 없음, 사용자 — 일정). 대신 ② 를 E7a(live 랭킹 없음) mixed 와 비교해 쓰기 비용을 읽는다

E7a 대비: 유지 장치(주기 REFRESH → 트리거), REFRESH 부하 · pool 밖 연결 없음, `PROBE_INTERVAL`(3.7s → 1s)

mixed 에서만:
- 회차당 약 24,000번 갱신이 집계 22행(1페이지)에 몰린다
  - HOT 갱신 · 페이지 정리(prune) · dead tuple · autovacuum 이 생긴다 (임계 50 + 0.2 × 118 ≈ 74)
  - 집계 테이블 크기와 랭킹 hit/call 이 회차 안에서 바뀔 수 있다 → 상태 조회 #3 · #4 로 기록한다

③ 에서만 (② 대비):
- 같은 행 잠금 경합 (측정 대상)
- 같은 튜플의 HOT 체인 길이
- FK 검사 `SELECT 1 FROM players … FOR KEY SHARE` 가 한 players 행에 몰린다 (대기 없음, multixact 생성)
  - games 1561 행에는 ②③ 모두 이미 몰린다
- 랭킹 응답 구성이 바뀐다 (244 가 9,092 + 약 24,000 으로 단독 1위). 쿼리 비용은 같다 (22행)

## 동등성 · 상태 기록 (kbo_db 읽기 전용 — SQL · 출력 · 시각을 notes 에 그대로 옮긴다)

| # | 확인 | 시점 | 조회 | 기대 |
|---|---|---|---|---|
| 1 | 집계 경로 랭킹 분포가 시드와 같다 | ① 직후 | `getRankingFromAgg` SQL (1561, limit 22) 의 vote_count 별 선수 수 | {9092: 13, 9091: 2, 9090: 2, 9089: 2, 9088: 3} |
| 2 | 집계 테이블 = GROUP BY (쓰기 없음) | 〃 | `ranking_agg` ↔ `SELECT game_id, player_id, COUNT(*) FROM votes GROUP BY 1, 2` 양방향 EXCEPT | 양쪽 0행 · 118행 |
| 3 | 분산 쓰기 뒤 트리거가 한 표도 잃지 않았다 | ② 3회차 직후, ③ 리셋 전 | #2 + `ranking_agg` 1561 합계 | 양쪽 0행 · 1561 합 = ② `runs[2].votes_1561_end` |
| 4 | 집중 쓰기 뒤에도 같다 | ③ 3회차 직후 | #3 과 같은 조회 + 244 행 | 양쪽 0행 · 1561 합 = ③ `runs[2].votes_1561_end` · 244 = 그 선수의 GROUP BY 값 |

- 함께 남길 것 (#2 · #3 · #4):
  - `\d ranking_agg` · `\d votes` (트리거 `trg_votes_ranking_agg` 존재)
  - `pg_relation_size` · relpages
  - `pg_stat_user_tables` 의 ranking_agg `n_live_tup` · `n_dead_tup` · `n_tup_upd` · `n_tup_hot_upd` · `last_autovacuum` · `autovacuum_count`
- WAL (#3 · #4, 오케 결정 2): `pg_stat_statements` 에서 투표 INSERT(toplevel t) · 트리거 upsert(toplevel f) 행의 `calls · wal_records · wal_fpi · wal_bytes` 를 조회한다
  - 마지막 회차만이고 E7b 절대값만이다 (비교 대상 없음) — `pgss.csv` 에는 wal 열이 없다
- 행 단위 · 동점 집합 동등성과 같은 선수 동시 투표 N건 = +N 은 E7-CODE 테스트가 수용 때 통과했다. 여기서 다시 하지 않는다
  - `server/test/db/ranking_source.test.js` "agg 응답 모양이 live 와 같다" · "agg: 같은 선수 동시 투표 N건이 정확히 N 늘린다"
- 동등성 · 소켓 · WAL 은 결과 폴더 밖 수동 기록이라 analyst 는 이 부분을 판정 불가로 둔다 — 메인 세션이 notes 에 원본을 옮긴다

## 기록 (판정에 쓰지 않는다 — notes.md 에 출처와 함께)

- read: R1~R3, p95 · p99, 실패율, `conn_failed`, M4 · A1 · N1 · N2, P1, B1, C1, C2, `explain.txt` — E4 · E7a 와 나란히. S1 판정
- mixed ② · ③:
  - W1 · W2 · W99 · 투표 평균 · W3 · W4, U1 · U2(calls · mean · max · stddev), L1(`by_event`), L2, T1, X1 · 랭킹 p95/p99
  - `vote_status` · `vote_fail_codes`, D1 · `vus_peak`, F 전체, postgres · app · nginx CPU
  - ② 는 E4 · E7a 와, ③ 은 ② 와 나란히
- 요청당 DB CPU-ms 는 read 만 계산한다

## 해석 주의

- 1학기 수치와 비교하지 않는다. mixed 랭킹 수치와 read(400 VU)도 서로 비교하지 않는다
- read RPS 가 약 1,500 을 넘으면 nginx 상태 교대가 처리량 · 편차를 정한다 (E7a). E7a ↔ E7b read 비교에는 N2 를 함께 적는다
- read 는 closed 400 VU 라 평균 ≈ 400/R1 이다. R1 과 R2 는 정보가 겹친다
- E4 read 이점은 전 페이지 all-visible 최선값이었다. 집계 경로는 votes 를 읽지 않으므로 이 조건과 관계없다
- E4 쓰기 꼬리(투표 p99 · WALWrite)는 "원인 미분리"(계획서 §12)다. ② 를 E4 와 비교한 차이에는 live 랭킹 부하 제거가 섞인다
- L1 은 1초 샘플의 세션·초다. 0 은 "경합 없음"과 "샘플이 놓침"을 구분하지 못한다
  - U1 은 회차 전체(pgss 구간), L1 은 부하 구간이다
- ③ 은 200/s 균등 간격 한 점이다. 더 높은 도착률 · 실제 사용자 분포에서의 경합 크기는 말하지 않는다
- 집중 효과에서 페이지 경합 몫은 트리거 없는 집중 기준이 없어 대기 이벤트 종류로만 가른다 — 한계로 적는다

## 누적 기준

- **누적하지 않는다.** E7a 와 E7b 는 서로 대안이다 (계획서 §5). E7b 로 DB 튜닝 단계(②)의 로컬 측정이 끝난다
- 이 세션은 `perf/bases/` 를 만들지 않는다

## 데이터 전제

- 1561 은 상위 13명이 9,092표 동점이다 — 랭킹 응답의 선수 구성 · 순서는 판정에 쓰지 않는다
- 반영 지연 측정 선수 P = 806 (9,088표, 동점 13명 밖)
- ③ 집중 선수 = 244. 회차마다 리셋되므로 세 회차 모두 9,092 에서 시작한다

## notes.md 에 남길 E7b 고유 항목

- 표 3 E7b 행:
  - 랭킹 RPS · p50/p95 · 평균
  - 투표 p50/p95/p99 (분산 · 집중, E4 · E7a 대비)
  - 락 대기 세 지표 (L1 · U1/U2 · W2/W99)
  - 반영 지연 (즉시 여부)
  - 집계 테이블 크기
- 소켓 판정 (nginx · 두 앱), `perf/results/SUMMARY.md` E7b 행
- E7a ↔ E7b 대비 한 단락: 반영 지연(E7a)과 쓰기 비용 · 락 대기(E7b)의 맞교환
  - 결론 문장 후보: "사전 집계로 DB 는 랭킹 병목에서 빠지지만, 지연(MV)이나 인기 선수 쓰기 경합(트리거) 중 하나를 대가로 치른다 → Redis 단계의 비교 기준"
- 계획 변경:
  - 표 3 "락 대기 발생 횟수" → 세 지표 (정확한 횟수는 얻을 수 없음)
  - 오케 결정 1 의 BufferContent 귀속 정정 (집계 행이 한 페이지라 ② 에도 페이지 경합이 있다)
  - 소켓 수집 범위 nginx → nginx + 두 앱 (카드 게이트, 사용자)
  - 쓰기 판정 주지표를 종단(p50 · p95 · p99) → 서버 쪽(W3 · U1 + L1)으로 (카드 게이트, 사용자)
