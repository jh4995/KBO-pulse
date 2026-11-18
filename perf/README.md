# perf — DB 튜닝 실험 체계

2학기 졸업논문("부하테스트 기반 Redis 분산 제어 패턴 적용에 따른 투표 시스템 성능 비교 분석")의
**DB 사용 → DB 튜닝 → Redis 사용** 3단계 비교를 위한 측정 체계와 결과를 둔다.
선정 실험은 E0(기준), E2(shared_buffers, E1 진단 포함), E4(복합 인덱스), E7a(Materialized View), E7b(집계 테이블 + 트리거)다.

- 1학기 자산(`k6/*.js`, `db/`, `docker-compose.yml`)은 그대로 두고, 2학기 실험용 파일은 전부 이 폴더에 만든다.
- 측정 원본과 실험별 기록은 `perf/results/<실험ID>/` 에 남긴다 — `card.md`(측정 전 사전 등록), `notes.md`(결과와 해석), 나머지는 스크립트 산출물.

## 1. 구성

| 경로 | 내용 | 작업 |
|---|---|---|
| `docker-compose.perf.yml`, `pg/` | 자원 제한, PG 설정 파일 마운트 | PREP-2 |
| `sql/seed_perf.sql`, `scripts/build_template.sh`, `scripts/reset_db.sh` | 결정적 시드, 템플릿 DB, 리셋 | PREP-3 |
| `scripts/run_experiment.sh`, `sql/`, `k6/ranking.js` | 지표 수집, 한 번에 실행하는 측정 | PREP-4 |
| `k6/mixed_1561.js` | 투표 + 랭킹 혼합, 반영 지연, 락 대기 | PREP-5 |
| `checks/` | 위 체계의 인수 검사 | 각 PREP |

사용법과 산출물 형식은 각 작업이 끝날 때 이 문서에 채운다.

### 1-1. override 구성 실행 (PREP-2)

PREP-3 이후의 템플릿 생성 · 리셋 · 측정(smoke 포함)은 모두 override 를 얹은 구성에서 한다.
`docker-compose.yml` 단독 구성(`docker compose up -d`)은 1학기 재현용으로 그대로 남긴다.
override 구성은 `perf/scripts/compose.sh` 로만 띄운다 — 저장소 루트의 `docker-compose.yml` 위에 `perf/docker-compose.perf.yml` 을 얹고
`--project-directory` 를 저장소 루트로 고정하므로 어느 디렉터리에서 실행해도 같다. `COMPOSE_FILE` 은 `.env` 에 넣지 않는다 (기본 구성이 바뀐다).

```bash
bash perf/scripts/compose.sh up -d --wait                       # base 설정 + 기본 자원 제한
PG_CONF=E2 bash perf/scripts/compose.sh up -d --wait --force-recreate postgres   # perf/pg/E2.conf 를 base 위에 얹어 postgres 재생성
bash perf/scripts/compose.sh restart app-1 app-2                # postgres 재생성 뒤 앱 재시작 → GET /check/db 확인
bash perf/scripts/compose.sh config                             # 최종 구성 확인
```

**PG 설정** — postgres 커맨드라인에는 `-c config_file=/etc/postgresql/postgresql.conf` 하나만 남는다.
진입 파일 `pg/entry/postgresql.conf` 가 ① 데이터 디렉터리의 `postgresql.conf`(initdb 값) → ② `pg/base.conf` → ③ `PG_CONF` 로 고른 `pg/<ID>.conf` 순서로 include 하고, 같은 항목은 뒤의 값이 이긴다.

- `PG_CONF=<ID>` (기본 `base`) — `<ID>` 는 영문 · 숫자 · `_` `.` `-` 만 쓴다 (첫 글자는 영문 · 숫자 · `_`). 규칙에 어긋나거나 `perf/pg/<ID>.conf` 가 없으면 compose.sh 가 docker 를 부르기 전에 exit 1 로 거부한다.
  compose.sh 를 거치지 않고 `docker compose -f … -f …` 로 직접 띄우면 이 검증이 없다 — 없는 conf 는 Docker 가 빈 디렉터리로 만들고 postgres 는 base 만으로 뜬다.
- `base.conf` = 1학기 `-c` 4개 값 그대로. 실험 conf 에는 바꾸는 항목만 적는다.
- `shared_buffers` 처럼 재시작이 필요한 항목이 있으므로 설정을 바꿀 때는 reload · `ALTER SYSTEM` 을 쓰지 않고 postgres 를 재생성한 뒤 app-1 · app-2 를 재시작한다.
  재생성에는 항상 `--force-recreate` 를 붙인다 — 단일 파일 bind 는 내용이 바뀌어도 compose 가 변경으로 보지 않아, `PG_CONF` 가 그대로면 `up -d` 만으로는 재생성되지 않고 이전 설정이 남는다.
  postgres 가 재생성될 때 앱의 `pg` Pool 에 idle 연결이 있으면, 끊긴 연결의 `error` 를 처리하지 못해 node 프로세스가 죽는다 (컨테이너는 running 으로 보임) — 앱 재시작을 빼먹지 않는다.

**자원 제한** — 환경변수로 바꾸고, 메모리 한도와 같은 값을 memswap 한도로 걸어 **스왑을 쓰지 않는다** (스왑 별도 변수 없음).
nginx · prometheus · grafana 는 제한하지 않는다. redis 의 `command`(`--maxmemory 256mb` 등)는 1학기 그대로다.

| 환경변수 | 기본값 | 대상 |
|---|---|---|
| `PG_CPUS` · `PG_MEM` | `2` · `2g` | postgres |
| `APP_CPUS` · `APP_MEM` | `1` · `512m` | app-1 · app-2 각각 |
| `REDIS_CPUS` · `REDIS_MEM` | `1` · `512m` | redis |

제한 합계는 5 vCPU 다. 호스트 vCPU 가 `cpus` 값보다 적으면 컨테이너 생성이 거부되므로, 작은 머신에서는 값을 낮춰 실행하고 그 값을 실험 기록에 남긴다
(예: `PG_CPUS=1 APP_CPUS=0.5 REDIS_CPUS=0.5 bash perf/scripts/compose.sh up -d --wait`).

인수 검사: `bash perf/checks/prep2_compose_static.sh`(컨테이너 불변) · `bash perf/checks/prep2_pg_runtime.sh`(컨테이너 재생성, 끝나면 override + base 구성).

### 1-2. 결정적 시드 · 템플릿 DB · 리셋 (PREP-3)

매 실험은 같은 데이터 상태에서 출발한다 — 측정 DB `kbo_db` 를 템플릿 DB `kbo_perf_template` 에서 다시 만든다.
템플릿 생성(약 1분, 처음 한 번)과 리셋(수 초, 실험마다)은 분리되어 있다. 둘 다 override 구성(1-1)이 떠 있는 상태에서 실행한다.

```bash
bash perf/scripts/build_template.sh     # 템플릿 생성 — kbo_perf_template 이 이미 있으면 거부(exit 1), --force 없음
bash perf/scripts/reset_db.sh           # kbo_db 를 템플릿에서 재생성 → app-1 · app-2 재시작 → /check/db 확인
```

| 환경변수 | 기본값 | 뜻 |
|---|---|---|
| `TEMPLATE_DB` | `kbo_perf_template` | 빌드가 만들고 리셋이 원본으로 쓰는 템플릿 DB |
| `SNAPSHOT_DB` | `kbo_s1_snapshot` | 1학기 `kbo_db` 복제본 — 비투표 테이블(teams · players · games · game_batters …)의 출처 |
| `PG_USER` · `APP_URL` · `APP_WAIT` | `kbo_user` · `http://localhost` · `60` | 컨테이너 psql 사용자 · `/check/db` 주소 · 앱 대기 시간(초) |

**1학기 스냅샷** — 두 스크립트 모두 먼저 `kbo_s1_snapshot` 을 확보한다. 없으면 앱을 멈추고 현재 `kbo_db` 를 `CREATE DATABASE kbo_s1_snapshot TEMPLATE kbo_db` 로 복제하고, 있으면 건너뛴다.
리셋은 `kbo_db` 를 덮으므로 1학기 상태(votes 800,000 · users 200,000)는 이 스냅샷에만 남는다. 스냅샷 · 템플릿은 스크립트가 지우지 않는다 — 다시 만들려면 사용자가 직접 지운다.

**빌드** (`build_template.sh`) — `kbo_s1_snapshot` 을 복제한 DB 에 `perf/sql/seed_perf.sql` 을 실행하고 `IS_TEMPLATE true` 로 지정한 뒤, 1557~1560 · 1561 · users 지문(md5)을 출력한다.
컨테이너에는 `db/seed` · `perf/sql` 이 마운트되지 않으므로 스크립트가 `seed_perf.sql` 의 `-- @include <경로>` 표지를 그 파일 내용으로 펼쳐 **psql 한 세션의 stdin** 으로 흘린다
(`ON_ERROR_STOP=1`, `-1` 미사용 — 04 의 `VACUUM`). 실패하면 이번 실행이 만든 미완성 템플릿만 지운다. `kbo_db` 는 바꾸지 않는다.

`seed_perf.sql` 의 순서 (결정적 — 다시 빌드해도 지문이 같다):

1. `SET TimeZone = 'UTC'` → `TRUNCATE votes, users RESTART IDENTITY`
2. 유저 1~200,000 — `db/seed/03_users.sql` 그대로
3. `SELECT setseed(0.2025)` → `db/seed/04_votes.sql` 그대로 → 1557~1560 각 200,000표 (같은 세션이라 04 의 `random()` 이 setseed 를 따른다)
4. 1561 — `k6/vote_iter.js` 의 의도 매핑: 유저 u(1~200,000) → `VU=(u-1)/500+1`, `ITER=(u-1)%500`, `PLAYER_IDS[(VU+ITER)%22]`. 정확히 200,000표, 선수별 9,088~9,092표.
   `voted_at` = 1561 경기일 + (u-1)×72ms (난수 · `now()` 없음)
5. 유저 200,001~300,000 (`'user_' || i`, 투표 없음) → `VACUUM ANALYZE votes`, `users`

결과: users 300,000 · votes 1,000,000 · 시퀀스 votes 1,000,000 / users 300,000. 쏠림 분포는 기본 템플릿에 넣지 않았다 (옵션, 후속).

**리셋** (`reset_db.sh`) — 순서: 템플릿 존재 확인(없으면 앱 · 연결 · `kbo_db` 를 건드리지 않고 exit 1) → 스냅샷 확보 → app-1 · app-2 정지 →
`DROP DATABASE kbo_db WITH (FORCE)`(남은 연결 정리) → `CREATE DATABASE kbo_db TEMPLATE kbo_perf_template` → **app-1 · app-2 시작 → `/check/db` 두 인스턴스 ok 확인**까지가 리셋이다.
앱 Pool 에 `error` 리스너가 없어 끊긴 연결로 node 가 죽을 수 있으므로 앱 재시작을 절차에서 빼지 않는다.
앱을 시작한 뒤에는 두 컨테이너 안에서 `/health` 가 응답할 때까지 기다린 다음에 nginx 로 `/check/db` 를 확인한다 — listen 전에 nginx 로 요청하면 nginx 가 두 앱을 fail_timeout(10초) 동안 빼 버려 그만큼 502 가 난다. postgres 는 재생성하지 않고, 시드를 실행하지 않으며, 측정 lock 은 검사하지 않는다(run_experiment 가 lock 상태에서 호출).
실험 DDL(인덱스 · MV · 집계 테이블)과 데이터 변경은 리셋으로 모두 되돌아간다. `pg_stat_statements` 는 리셋 후 비어 있지 않을 수 있다 — 초기화는 run_experiment(PREP-4)가 한다.

인수 검사: `bash perf/checks/prep3_static.sh`(파일 · git) · `bash perf/checks/prep3_reset.sh`(리셋 2회, 끝나면 kbo_db = 템플릿 상태) ·
`bash perf/checks/prep3_template_repro.sh`(템플릿을 probe 이름으로 한 번 더 빌드해 지문 비교 — 약 1분 더 걸린다).

### 1-3. 측정 실행 (PREP-4)

한 번의 명령으로 리셋 → 설정 · DDL 적용 → 워밍업 → 부하 3회(회차마다 지표) → EXPLAIN 을 같은 조건으로 반복한다.
override 구성(1-1)이 떠 있고 템플릿 DB(1-2)가 있는 상태에서 실행한다.

```bash
bash perf/scripts/run_experiment.sh E0 --base E0 --smoke      # 절차 확인 (10 VU · 10초 × 3, 약 1.5분) → perf/results/_smoke/E0/<스탬프>/
bash perf/scripts/run_experiment.sh <ID> --base <기준ID>      # 본 측정 (400 VU · 2분 × 3, 약 8–9분) → perf/results/<ID>/<스탬프>/
REDIS_ENABLED=true bash perf/scripts/run_experiment.sh <ID> --base <기준ID>   # ④ Redis 사용만 true (E0~E7 은 기본 false)
bash perf/scripts/run_experiment.sh E7a --base E4 --smoke     # 앱 환경 적용물 perf/env/E7a.env (RANKING_SOURCE=mv) — 아래 "앱 환경 적용물"
```

`run_experiment.sh <ID> --base <기준ID> [--test read|mixed] [--smoke]`

| 인자 · 환경변수 | 기본값 | 뜻 |
|---|---|---|
| `<ID>` | — | 실험 ID (영문 · 숫자 · `_` `.` `-`, 첫 글자는 영문 · 숫자 · `_`). 그 적용물 `perf/pg/<ID>.conf` → `perf/sql/experiments/<ID>.sql` → `perf/env/<ID>.env` 중 있는 것을 기준 위에 얹는다 |
| `--base <기준ID>` | (필수) | 기준 상태 = `perf/bases/<기준ID>.list` |
| `--test` | `read` | `read` = `perf/k6/ranking.js`. `--test mixed` = `perf/k6/mixed_1561.js` (투표 + 랭킹 + 반영 지연, 1-4) |
| `--smoke` | — | 짧은 부하, 출력은 `perf/results/_smoke/` 에만. k6 버전 불일치 · 커밋 안 된 변경 · `kbo-*` 외 실행 중 컨테이너가 있어도 경고만, 카드는 확인하지 않는다 |
| `REDIS_ENABLED` | `false` | app-1 · app-2 를 이 값으로 재생성한다 (`true` · `false` 외 거부). `.env` 는 고치지 않는다 |
| `VUS` · `DURATION` · `WARMUP` | `400` · `2m` · `30s` | 본 측정 부하 (회차 3 고정) |
| `SMOKE_VUS` · `SMOKE_DURATION` · `SMOKE_WARMUP` | `10` · `10s` · `5s` | `--smoke` 부하. 워밍업 시간이 0 이면 워밍업을 건너뛴다 |
| `URL` | `http://localhost/api/vote/1561/ranking?limit=5` | 랭킹 URL (기본값은 `ranking.js` 에 있다) |
| `STAGGER_MS` | `10` | (read) 첫 반복 전 VU 별 시차 단위 ms (400 VU → 약 4초). 아래 "처음 연결 시차" 참고 |
| `CONN_ERROR_SLEEP_MS` | `100` | (read) 연결 실패(status 0) 뒤 대기 ms. 아래 "처음 연결 시차" 참고 |
| `*_CPUS` · `*_MEM` | 1-1 과 같다 | compose.sh 에 그대로 넘긴다. `PG_CONF` 는 받지 않는다 — 적용 목록의 conf 로 정한다(없으면 `base`) |
| `RANKING_SOURCE` · `RANKING_REFRESH_MS` | (받지 않는다) | 앱 랭킹 경로 — 적용 목록의 env(아래 "앱 환경 적용물")로 정한다(없으면 `live` · 빈 값). 호출 셸의 값은 쓰지 않는다(`PG_CONF` 와 같다) |

**기준 목록** `perf/bases/<기준ID>.list` — 한 줄에 적용물 하나, 적용 순서대로, `perf/` 기준 경로(`pg/<이름>.conf` · `sql/experiments/<이름>.sql` · `env/<이름>.env` 만).
빈 파일 = 아무것도 얹지 않은 기준(`perf/bases/E0.list`). CR · 앞뒤 공백 · 빈 줄은 무시한다.
목록이 없거나, 허용 위치 밖 항목 · 없는 파일이 있거나, 같은 적용물이 두 번 나오거나(목록에 이번 ID 의 적용물을 또 적은 경우 — 이중 적용),
목록과 이번 ID 를 합쳐 conf 가 둘 이상이거나 env 가 둘 이상이면 시작을 거부한다 (`PG_CONF` · 앱 env 는 하나만 고를 수 있다).
누적 기준 `perf/bases/E4.list` = `sql/experiments/E4.sql` (E7a · E7b 는 `--base E4`).

**앱 환경 적용물** `perf/env/<ID>.env` (E7-CODE) — app-1 · app-2 재생성에 넘기는 env. 줄마다 `KEY=VALUE`, 빈 줄 · `#` 주석 줄 허용.
허용 키는 `RANKING_SOURCE`(`live` | `mv` | `agg`) · `RANKING_REFRESH_MS`(양의 정수 ms, `RANKING_SOURCE=mv` 일 때만 — mv 면 필수) 둘뿐이다.
conf · sql 처럼 기준 목록 항목(`env/<이름>.env`)이나 ID 자동 해석(`perf/env/<ID>.env`, conf → sql → env 순으로 이번 ID 적용물 뒤)으로 붙고, sha256 이 manifest `applies` 에 남는다.
env 가 없으면 `RANKING_SOURCE=live` · `RANKING_REFRESH_MS` 빈 값 — override(`perf/docker-compose.perf.yml`)의 기본값과 같아 E0 ~ E4 는 기준선 그대로다.
실효값은 manifest `app_env` 에 남고, 앱 재생성 뒤 두 컨테이너의 env 와 기동 로그 실효값 줄(`[app-n] RANKING_SOURCE=<v> RANKING_REFRESH_MS=<v|->`)을 확인한다(mixed 는 회차마다).
앱 동작: `live` = 기존 GROUP BY 랭킹 SQL 그대로 · `agg` = 집계 테이블 `ranking_agg`(`perf/sql/experiments/E7b.sql`, 투표 트리거로 즉시 반영) ·
`mv` = Materialized View `ranking_mv`(`perf/sql/experiments/E7a.sql`) — 앱마다 `RANKING_REFRESH_MS` 주기로 advisory lock 을 얻은 쪽만
`REFRESH MATERIALIZED VIEW CONCURRENTLY` 를 한다(pool 밖 전용 연결 — 앱당 DB 연결 +1, `application_name=kbo_ranking_refresh`). 주기마다 앱 로그 한 줄
`[ranking-refresh][<앱>] start=<UTC ISO> ms=<소요> result=<refreshed|skipped_locked|skipped_running|error>` — 회차 구간의 줄은 `run<n>/refresh_log.txt` 로 남는다.
EXPLAIN 은 실효 `RANKING_SOURCE` 의 SQL 로 한다 (아래 산출물 `explain.txt`). 앱은 `REDIS_ENABLED=false` 일 때만 이 경로를 쓴다.

**시작 거부** — 아무 상태도 바꾸지 않고 exit 1: 인자 오류 · 기준 목록 오류 · 앱 환경 적용물 오류(허용 밖 키 · 같은 키 두 번 · `RANKING_SOURCE` 값 ·
mv 인데 `RANKING_REFRESH_MS` 없음 · 양의 정수 아님 · mv 가 아닌데 `RANKING_REFRESH_MS` 있음 — stderr 에 파일 · 키 이름) · `REDIS_ENABLED` 값 · (mixed) `mixed_1561.js` 초기화 거부(1-4) ·
`perf/.experiment.lock` 이 이미 있음(동시에 시작해도 lock 은 원자적으로 하나만 생긴다).
**본 측정에서는** 아래 사유를 모두 모아 사유마다 `거부:` 로 시작하는 stderr 줄 하나(그 줄에 대상)로 내고 거부한다 — `--smoke` 는 앞의 셋을 경고만 하고 카드는 확인하지 않는다:

- k6 버전 — `k6 version` 첫 줄의 버전이 고정 버전 `2.3.0`(`perf/scripts/lib.sh` 의 `K6_VERSION_PIN` 한 곳 — 호출 환경의 값으로 바꿀 수 없다)과 다름 — 줄에 설치된 버전과 고정 버전. `--smoke` 는 stderr 경고만 한다 (manifest `k6_version` 은 첫 줄 그대로)
- 감시 경로(`server perf/k6 perf/pg perf/sql perf/scripts perf/bases perf/env db k6 docker-compose.yml`)에 커밋 안 된 변경(`git status --porcelain`) — 줄에 변경 경로
- `kbo-` 로 시작하지 않는 실행 중 컨테이너(`docker ps`) — 줄에 이름. 정지는 사용자가 직접 한다 (스크립트는 다른 프로젝트 컨테이너를 건드리지 않는다)
- 실험 카드 `perf/results/<ID>/card.md` 가 없음 · git 이 추적하지 않음(untracked) · 커밋 안 된 변경 — 줄에 카드 경로. 카드는 사전 등록이라 측정 전에 커밋한다

**순서** — lock → 결과 폴더 → 준비 → manifest(running) → `pg_stat_statements_reset()` → 워밍업 →
회차 ×3: 두 앱 health → (mixed) 1561 투표 수 → `pg_stat_statements_reset()` · `pg_stat_reset_shared('io')` →
k6 를 일시정지로 시작(`k6 run --paused --address 127.0.0.1:6565`) → VU 초기화가 끝나 부하 직전에 멈추면(REST API `GET /v1/status` 의 `status` 4) 회차 시작 시각 · 샘플러 시작 →
재개(`PATCH /v1/status` `paused=false`) → k6 종료 = 회차 끝 시각 → 샘플러 정지 → pgss · pg_stat_io 덤프 → 두 앱 health →
회차 PG 상태(postmaster 시작 시각 · votes 인덱스 · (mixed) 1561 투표 수) → 락 대기 집계 →
EXPLAIN → manifest(completed).
**회차 집계 구간 = k6 부하 구간** (FIX-MIXED-READRATE, read · mixed) — k6 VU 초기화(시작 구간)와 k6 종료 뒤 샘플러 정지 대기(끝 구간)는 회차 시각 · `wait_events.csv` · `docker_stats.csv` · `lock_wait` 에 들어가지 않는다.
샘플러는 샘플 전에 정지 플래그를 보고, 플래그는 회차 끝 시각보다 먼저 만든다 — 끝 뒤 샘플을 시각으로 거르지 않는다(postgres 시계와 호스트 시계를 섞지 않는다).
k6 가 일시정지에 오지 못하고 끝나면(120초 안에 오지 못하면 끝낸다) 샘플 없이(헤더만 있는 CSV) 그 회차를 무효로 남기고 다음 회차를 계속한다.
워밍업은 집계 구간 밖이라 일시정지 없이 돈다. pgss · pg_stat_io 초기화와 덤프 시점은 그대로다(k6 시작 전 초기화 · k6 종료 뒤 덤프 — VU 초기화 구간은 요청이 없다).
준비 = 리셋(1-2, 앱 시작 뒤 nginx 재시작) → 1561 투표 수 → prometheus · grafana 정지(처음 한 번) → DDL(목록 순) →
postgres 재생성(`up -d --wait --force-recreate --no-deps`, 적용 conf 로 — shared_buffers 를 비운다) →
app-1 · app-2 재생성(`--no-deps`, `REDIS_ENABLED` · `RANKING_SOURCE` · `RANKING_REFRESH_MS`) → nginx 재시작 → 두 앱 컨테이너 안 `/check/db` · env · 기동 로그(`Vote 초기화 완료` · 랭킹 경로 실효값 줄) 확인 → Redis `FLUSHALL`.
`read` 는 준비를 실험 시작 때 **한 번** 하고, `mixed` 는 회차 2 · 3 앞에서 준비 → `pg_stat_statements_reset()` → 워밍업을 **다시** 한다 (1-4).
nginx 는 앱을 다시 시작 · 재생성할 때마다 재시작한다(`lib.sh` `refresh_nginx` — `start_apps` · `restart_stopped_apps` · 앱 재생성 뒤) —
앱이 다른 IP 를 받으면 nginx(고정 upstream, 시작 때 한 번만 이름을 푼다)가 옛 IP 로 보내 502 가 난다. 모니터링은 리셋 뒤에 멈춘다(PREP-4 순서 그대로).
회차 전후 health 가 ok 가 아니거나 k6 exit ≠ 0 이거나 랭킹 응답 실패율(그 회차 `k6_summary.json` 의 `ranking_failed.rate`)이 — mixed 는 투표 실패율(`vote_failed.rate`)도 —
`MAX_FAIL_RATE`(0.01 — experiment-protocol §4 "실패율 ≤ 1%")를 넘으면 — 요약이 없거나 값이 없어도 — 그 회차를 `runs[].valid=false` 로 남기고 다음 회차를 계속한다.
무효 회차가 있어도 exit 0 이고, 끝에 stderr 로 `무효 회차` 경고를 출력한다 (k6 스크립트에 thresholds 가 없어 응답이 전부 실패해도 k6 는 exit 0 이다).

**끝나거나 실패하면** (trap) 샘플러 정리 → (실패면) 리셋 중 멈춘 앱 시작 · manifest `status=failed`(+ `failed_step`) → 멈춘 prometheus · grafana 다시 시작 → **이 실행이 만든** lock 만 삭제.
측정 중에는 `perf/.experiment.lock` 이 있다 — 그동안 인수 검사 · `npm test` 를 돌리지 않는다.

**종료 후 상태** — app-1 · app-2(지정한 `REDIS_ENABLED` · 적용 env 의 `RANKING_SOURCE`) · postgres(적용 conf)는 **측정 상태 그대로 둔다**. 스크립트가 끝에 상태와 아래 되돌리는 명령을 출력한다
(셸에 `RANKING_SOURCE` · `RANKING_REFRESH_MS` 가 없으면 앱은 기본 `live` 로 돌아간다):

```bash
bash perf/scripts/compose.sh up -d --wait --force-recreate --no-deps postgres    # base 설정
bash perf/scripts/compose.sh up -d --force-recreate --no-deps app-1 app-2         # .env 의 REDIS_ENABLED
bash perf/scripts/compose.sh restart nginx
```

측정 뒤 다른 인수 검사(`prep2_pg_runtime.sh` · `prep3_*.sh`)나 1학기 구성 작업을 하기 전에 이 세 명령을 먼저 실행한다 —
측정 상태(앱 `REDIS_ENABLED` 가 `.env` 와 다름)에서 다른 스크립트가 `compose.sh up` 으로 앱을 다시 만들면, nginx 가 옛 IP 를 가리킨 채 남아 한 앱으로만 보내거나 502 를 낸다.

**산출물** — 결과 폴더 `perf/results/<ID>/<UTC 스탬프 YYYYMMDDTHHMMSSZ>/`(smoke 는 `perf/results/_smoke/<ID>/<스탬프>/`).
스탬프 폴더는 `-p` 없이 만들어 이미 있으면 거부한다 — 같은 ID 를 다시 측정하면 새 스탬프 폴더가 생기고 기존 산출물은 바뀌지 않는다.
`card.md` · `notes.md` 는 `perf/results/<ID>/` 바로 아래에 사람이 둔다. `perf/results/_smoke/` 와 lock 은 gitignore 대상이다.

| 파일 | 형식 | 내용 |
|---|---|---|
| `manifest.json` | JSON | 아래 키 |
| `explain.txt` | psql 텍스트 | 측정 대상 랭킹 SQL 의 `EXPLAIN (ANALYZE, BUFFERS)` (1561, 5), 회차 3 뒤 — 실효 `RANKING_SOURCE` 로 고른다: `live` = `perf/sql/explain_ranking.sql` · `mv` = `perf/sql/explain_ranking_mv.sql` · `agg` = `perf/sql/explain_ranking_agg.sql` |
| `run<n>/refresh_log.txt` | 텍스트 | (`RANKING_SOURCE=mv` 일 때만 — 아니면 만들지 않는다) 회차 집계 구간(`docker logs --since <회차 시작> --until <회차 끝>`) 두 앱 로그의 `[ranking-refresh]` 줄, 줄 앞에 앱 이름(`app-1 <원래 줄>` · `app-2 <원래 줄>`). 줄이 없어도 파일은 만든다 |
| `run<n>/k6_summary.json` | JSON | 실효 `vus` · `duration` · `url`, `http_reqs`(count, rate), `http_req_duration`(avg, min, med, max, p(90), p(95), p(99)), `http_req_failed`(rate), `ranking_failed`(rate · passes = 실패 수 · fails = 성공 수), `iterations`, `test_run_duration_ms`, 실효 `stagger_ms` · `conn_error_sleep_ms`, `conn_failed`(count = 연결 실패(status 0) 수 — 없으면 0. `ranking_failed` 실패에도 들어 있다) |
| `run<n>/pgss.csv` | CSV (헤더) | `perf/sql/snapshot_stats.sql` — kbo_db(dbid = current_database())의 `pg_stat_statements`: queryid · calls · total/mean/min/max/stddev_exec_time · rows · shared_blks_hit/read/dirtied/written · temp_blks · blk_read/write_time · plans · query. 회차 시작 때 초기화 |
| `run<n>/pg_stat_io.csv` | CSV (헤더) | `pg_stat_io`(PG16) 전체 행 — backend_type · object · context · reads · hits · writes · extends · evictions … · stats_reset. 회차 시작 때 `pg_stat_reset_shared('io')` |
| `run<n>/wait_events.csv` | CSV (헤더) | 회차 집계 구간(k6 부하 구간)에 1초마다 `pg_stat_activity`(샘플러 자신 제외): ts(UTC, postgres 시계) · pid · backend_type · datname · application_name · state · wait_event_type · wait_event · query_id · query(200자). 샘플러는 `postgres` DB 에 `application_name=perf_sampler` 로 붙어 pgss 덤프에서 빠진다 |
| `run<n>/docker_stats.csv` | CSV (헤더) | 회차 집계 구간(k6 부하 구간)에 `docker stats --no-stream` 반복(약 3초 간격): ts(UTC, 호스트 시계 — 그 샘플을 시작한 시각. CPU% 는 그 뒤 약 1초 구간의 값이라, 호출 도중 k6 가 끝난 샘플은 남기지 않는다) · name · cpu_perc · mem_usage · mem_perc · net_io · block_io · pids — kbo-postgres · app-1 · app-2 · redis · nginx |

`manifest.json` 키 — 실행: `id` · `base` · `test` · `smoke` · `status`(running · completed · failed) · `failed_step` · `started_at` · `ended_at` · `output_dir` · `params{vus, duration, warmup, url, runs, mixed}`(`mixed` 는 1-4, read 는 null) /
git: `git{commit, commit_time, status(감시 경로 porcelain 줄 배열), dirty}` · `card{path(perf/results/<ID>/card.md), checked(본 측정 true · smoke false — 확인 안 함), sha256(본 측정 카드 sha256 · smoke null)}` /
적용 · 설정: `applies[{path, kind(conf|sql|env), source(base|id), sha256}]`(적용 순서) · `app_env{RANKING_SOURCE, RANKING_REFRESH_MS}`(앱 랭킹 경로 실효값, 문자열 — env 가 없으면 `live` · `""`) · `pg_conf` · `show{이름: {setting(SHOW 형태), source, sourcefile}}`(shared_buffers · effective_cache_size · work_mem · maintenance_work_mem · random_page_cost · max_connections · jit · max_parallel_workers_per_gather · shared_preload_libraries · pg_stat_statements.track) · `nondefault_settings` · `pending_restart_count` · `file_settings_error_count` · `postmaster_start_time` · `server_version` /
데이터: `votes_indexes[{name, definition, size_bytes}]`(DDL 적용 뒤) · `votes_1561_after_reset` · `reset{template, strategy:"WAL_LOG", seconds}` /
환경: `images{postgres, redis, nginx, app-1, app-2: {ref, id, repo_digests}}` · `resources{PG_CPUS … REDIS_MEM(null = compose 기본값), inspect{컨테이너: nano_cpus, memory, memory_swap}}` · `k6_version` ·
`redis_enabled{requested, app_env{app-1, app-2}, init_log{app-1, app-2: 'Vote 초기화 완료' 횟수}}` · `redis_flushall` · `apps_started_at` · `postgres_started_at` · `running_containers`(측정 직전 `docker ps`) · `monitoring_stopped` /
회차: `runs[{n, started_at, ended_at, excluded_start_s, excluded_end_s, k6_exit, ranking_failed_rate, health_before, health_after, valid, postmaster_start_time, votes_indexes, lock_wait, docker_stats_ms}]`
(+ mixed 키는 1-4) (`started_at` ~ `ended_at` = 회차 집계 구간 = **k6 부하 구간** — 시작 = 일시정지한 k6 를 재개하기 직전, 끝 = k6 종료 (FIX-MIXED-READRATE);
`excluded_start_s` = k6 를 부른 뒤 회차 시작(일시정지 확인 직후 · 재개 직전)까지 뺀 시간(초 — VU 초기화) · `excluded_end_s` = k6 종료 뒤 샘플러가 멈출 때까지 뺀 시간(초);
health = 두 앱 컨테이너 안 `/check/db`, "ok" 또는 "ng:…";
`ranking_failed_rate` = 그 회차 k6 요약의 `ranking_failed.rate`, 요약 · 값이 없으면 null;
`valid` = health 전후 ok · `k6_exit` 0 · `ranking_failed_rate` ≤ 0.01 — null 이면 false;
`postmaster_start_time` = 그 회차의 `pg_postmaster_start_time()` (read 는 세 회차가 같다) · `votes_indexes` = 그 회차의 votes 인덱스;
`lock_wait{samples, lock_sessions, by_event{wait_event: 수}}` = 그 회차 `wait_events.csv` 의 락 대기 — 서로 다른 샘플 시각 수 ·
`wait_event_type = 'Lock'` 행 수(1초 샘플의 세션 수 합 = 세션 · 초) · wait_event 별 행 수 (`lib.sh` `lock_wait_summary`. 1초보다 짧은 대기는 빠질 수 있다);
`docker_stats_ms{avg, max, count}` = 그 회차 docker stats 샘플러 1회 소요(ms) — k6 와 같은 호스트에서 도는 샘플러의 부담).

`perf/k6/ranking.js` 를 직접 돌릴 때: `k6 run -e SMOKE=1 [-e VUS=… -e DURATION=… -e URL=… -e STAGGER_MS=… -e CONN_ERROR_SLEEP_MS=… -e SUMMARY_PATH=<저장소 기준 상대 경로>] perf/k6/ranking.js`
(`SMOKE=1` 이면 기본값이 10 VU · 10초). 응답 검사: HTTP 200 · `success=true` · `data` 가 비어 있지 않은 배열이고 URL 의 limit 이하 ·
행마다 `player_id` 와 숫자 `vote_count` · `vote_count` 숫자 내림차순 — 하나라도 어긋나면 `ranking_failed` 실패. 1561 은 상위 13명 동점이라 선수 구성 · 순서는 보지 않는다.
**처음 연결 시차** (FIX-READ-CONNBURST) — 정상 응답 경로에는 sleep 이 없다(반복 사이 sleep 없음, 1학기와 같다). 쉬는 곳은 둘뿐이다:
첫 반복 전에만 VU 마다 `(__VU − 1) × STAGGER_MS` ms(두 번째 반복부터는 쉬지 않는다), 응답 status 0(연결 실패) 뒤 `CONN_ERROR_SLEEP_MS` ms
(그 요청은 그대로 `ranking_failed` 실패, HTTP 500 등 status ≠ 0 실패에는 쉬지 않는다). 둘 다 0 이상의 정수만 받고 그 밖은 k6 초기화에서 거부한다.
`run_experiment.sh` 는 두 값을 넘기지도 검증 · 기록하지도 않는다 — k6 가 시스템 환경변수를 `__ENV` 로 읽으므로 호출 셸에 남은 값이 그대로 들어간다.
실효값은 회차 요약 `stagger_ms` · `conn_error_sleep_ms` 에 남으니 본 측정 뒤 확인한다. read 워밍업 · 회차 모두 같은 동작이다.
시차 구간은 `--paused` 재개 뒤 첫 반복에서 생기므로 회차 집계 구간 안에 들어가고 빼지 않는다 (2분 회차의 약 3%).

소요 시간 (로컬 실측): smoke 1회 약 95초 (리셋 ~7초 · postgres `up --wait` ~11초 · 앱 재생성 · nginx 재시작 · 워밍업 5초 · 회차 3 × 약 15초).
본 측정은 워밍업 30초 + 3 × (2분 + 덤프) + 준비 약 1분 ≈ 8–9분 (예상).

인수 검사: `bash perf/checks/prep4_static.sh`(파일 · git · k6 inspect) · `bash perf/checks/prep4_run.sh`(거부 · 동시 실행 · smoke 2회 · 실패 실행 — 컨테이너와 kbo_db 를 바꾼다).

### 1-4. 혼합 측정 — 투표 + 랭킹 + 반영 지연 + 락 대기 (PREP-5)

쓰기 영향(투표 p95 · 락 대기)과 실시간 반영 지연을 같은 실행에서 잰다. 실행은 1-3 과 같고 `--test mixed` 만 붙인다.

```bash
bash perf/scripts/run_experiment.sh E0 --base E0 --test mixed --smoke   # 절차 확인 (투표 20/s · 랭킹 3/s · 10초 × 3)
bash perf/scripts/run_experiment.sh <ID> --base <기준ID> --test mixed   # 본 측정 (투표 200/s · 랭킹 30/s · 2분 × 3)
```

`perf/k6/mixed_1561.js` 시나리오 — 모두 1561 경기, 시드에 있는 선수 · 유저만 쓴다. 혼합 측정은 **고정 읽기 + 고정 쓰기** 부하다 —
모든 실험에 같은 읽기 · 쓰기량을 걸고 지연 · 경합 · 반영 지연을 비교한다 (랭킹 처리량은 read 테스트가 맡는다):

- `vote` — 투표 고정 도착률(`constant-arrival-rate`, open, `preAllocatedVUs` = `VOTE_PRE_VUS` · `maxVUs` = `VOTE_MAX_VUS` — 기본 둘 다 `VOTE_RATE` × 5, 아래 표). 유저 = 부하 구간 시작 + 시나리오 고유 반복 번호(회차 안에서 겹치지 않는다), 선수 = 측정 선수 P 를 뺀 21명 순환. **201 만 성공** — 유저가 겹치지 않으므로 409 도 실패다
- `ranking` — 랭킹 고정 도착률(`constant-arrival-rate`, open, `preAllocatedVUs` = `RANKING_PRE_VUS` · `maxVUs` = `RANKING_MAX_VUS` — 기본 둘 다 `RANKING_RATE` × 5), `limit=5`, 응답 검사는 `ranking.js` 와 같다.
  혼합 랭킹 지표는 처리량이 아니라 지연(p50 · p95 · p99) · 실패율 · dropped 다
- `probe` — 반영 지연 측정 VU 1개. `PROBE_INTERVAL` 마다 P 에 투표(측정 구간 유저)하고 `limit=22` 랭킹을 반복 조회한다
- `RANKING_ONLY=1` 이면 `ranking` 하나뿐이다 (투표 · 측정 없음) — run_experiment 가 혼합 워밍업에만 쓴다

| 환경변수 | 기본값 | `--smoke`(SMOKE=1) 기본값 | 뜻 |
|---|---|---|---|
| `VOTE_RATE` | `200` | `20` | 투표 도착률 (회/초) |
| `VOTE_PRE_VUS` | `1000` (= `VOTE_MAX_VUS`) | `100` (= `VOTE_MAX_VUS`) | 투표 시나리오 `preAllocatedVUs` — 시작 전에 미리 만드는 VU. 기본 = 상한이라 부하 중에 k6 가 VU 를 즉석 생성하지 않는다 (`VOTE_MAX_VUS` 만 주면 그 값) |
| `VOTE_MAX_VUS` | `1000` (`VOTE_RATE` × 5) | `100` (`VOTE_RATE` × 5) | 투표 시나리오 `maxVUs` — 쓰기가 막혀 투표가 밀려도 도착률을 지킬 VU 상한 (투표 지연 5초까지). 넘으면 `dropped_iterations` |
| `RANKING_RATE` | `30` (보정 확정 — 아래 랭킹 도착률 보정) | `3` (max(1, ⌈R/10⌉)) | 랭킹 도착률 (회/초) — R. 혼합 워밍업도 이 도착률 |
| `RANKING_PRE_VUS` | `150` (= `RANKING_MAX_VUS`) | `15` (= `RANKING_MAX_VUS`) | 랭킹 시나리오 `preAllocatedVUs` (`RANKING_MAX_VUS` 만 주면 그 값) |
| `RANKING_MAX_VUS` | `150` (`RANKING_RATE` × 5) | `15` (`RANKING_RATE` × 5) | 랭킹 시나리오 `maxVUs` — 넘으면 랭킹 `dropped_iterations` |
| `DURATION` · `SMOKE_DURATION` | `2m` | `10s` | 세 시나리오 공통 부하 시간 (1-3 과 같은 변수) |
| `WARMUP` · `SMOKE_WARMUP` | `30s` | `5s` | 회차마다 하는 워밍업 — `mixed_1561.js` 랭킹만 모드(`RANKING_ONLY=1`, 회차와 같은 랭킹 도착률 · VU), 투표 없음 (회차 시작 1561 = 200,000 유지) |
| `PROBE_INTERVAL` | `1s` | `1s` | 측정 투표 간격 |
| `POLL_INTERVAL` | `100ms` | `100ms` | 반영 확인 조회 간격 (첫 조회는 201 직후) |
| `PROBE_TIMEOUT` | `30s` | `5s` | 반영 대기 상한 — 넘으면 실패가 아니라 미반영(`unreflected`). E7a 는 카드에서 REFRESH 주기보다 길게 정한다 |
| `PROBE_PLAYER` | `806` | `806` | 측정 전용 선수 P (9,088표, 상위 13명 동점 밖). 부하 투표는 나머지 21명에게만 |
| `LOAD_USER_START` · `LOAD_USER_END` | `200001` · `299000` | 같음 | 부하 투표 유저 구간 |
| `PROBE_USER_START` · `PROBE_USER_END` | `299001` · `300000` | 같음 | 측정 투표 유저 구간 |
| `FAULT_VOTE_PLAYER` | (없음) | (없음) | 검사용 — 부하 투표를 모두 이 선수 id 로 보낸다 (없는 id 면 500 `23503`) |
| `FAULT_POLL_URL` | (없음) | (없음) | 검사용 — 반영 확인 조회를 이 URL 로 보낸다 (랭킹이 아니면 반영을 볼 수 없어 미반영) |

위 표의 env(`RANKING_ONLY` 제외)는 호출 환경에 값이 있을 때만 `-e` 로 넘긴다(없으면 위 기본값) — 회차와 혼합 워밍업에 같은 값을 넘긴다. `VUS` · `SMOKE_VUS` · `URL` 은 mixed 에서 쓰지 않는다 (manifest `params.vus` = null).
`RANKING_ONLY` 는 호출 환경 값을 지우고 워밍업에만 `-e RANKING_ONLY=1` 로 넘긴다 (k6 는 시스템 환경변수도 `__ENV` 로 읽는다).
**시작 거부**(`k6 inspect` 로 lock 전에 확인): 구간 시작 < 200,001(유저 1~200,000 은 1561 에 이미 투표 — 409) · 구간 끝 > 300,000 · 부하 · 측정 구간이 겹침 ·
`VOTE_RATE` × 부하 시간 > 부하 구간 크기(기본 99,000 — 825/s × 2분까지) · 측정 투표 상한(부하 시간 ÷ `PROBE_INTERVAL` + 1) > 측정 구간 크기 · P 가 1561 선수가 아님 ·
`VOTE_PRE_VUS` · `VOTE_MAX_VUS` 가 1 이상의 정수가 아님 · `VOTE_PRE_VUS` > `VOTE_MAX_VUS` ·
`RANKING_RATE` · `RANKING_PRE_VUS` · `RANKING_MAX_VUS` 가 1 이상의 정수가 아님 · `RANKING_PRE_VUS` > `RANKING_MAX_VUS` ·
없어진 랭킹 고정 VU `RANKING_VUS` 를 줌 (FIX-MIXED-READRATE 에서 고정 도착률 `RANKING_RATE` 로 바뀌었다 — 호출 환경에 있어도 넘겨 거부한다).

**회차마다 리셋** — mixed 는 회차 2 · 3 앞에서 준비(리셋 → 1561 → DDL → postgres · app 재생성 → nginx → 확인 → FLUSHALL) → pgss 초기화 → 워밍업을 다시 한다.
세 회차 모두 1561 = 200,000 에서 시작하고 같은 유저 구간을 다시 쓴다. 최상위 준비 값(`postgres_started_at` · `apps_started_at` · `show` …)은 마지막 준비의 값이다.

**반영 지연 판정** — P 의 표 수는 측정 투표로만 바뀐다. 처음 조회한 P 의 `vote_count` + 측정 투표 201 수가 목표이고, 목표 이상인 첫 조회가 반영이다 (순위가 아니라 카운트 — 상위 13명 동점).
지연(요청 시작 기준) = 그 조회의 요청 시작 − 201 응답 시각, 응답 기준 = 그 조회의 응답 − 201 응답, 분해능 = 그 조회 요청 시작 − 직전 조회 요청 시작(첫 조회면 201 응답).
부하 중 랭킹 응답이 느리면 응답 기준은 즉시 반영 경로도 지연으로 보이므로 요청 시작 기준을 함께 둔다. DB live 경로(E0 · E4)는 0 근처여야 한다 — 측정기 자체 검증.
타임아웃까지 못 보면 미반영, 부하 시간이 끝나 판정하지 못하면 미완료(표본에서 뺀다).

**회차 유효** — 1-3 의 조건 + `vote_failed.rate` ≤ 0.01 (`within_fail_rate` 한 곳에서 비교). 투표 실패율은 부하 투표만 센다(측정 투표는 `reflect_lag` 에 따로).
투표 · 랭킹 시나리오 dropped(`vote_dropped_iterations` · `ranking_dropped_iterations`) > 0 · `load_out_of_range` > 0 · 1561 등식 불일치는 유효 판정에 넣지 않고 회차마다 stderr 경고만 한다
— 두 dropped 는 따로 경고한다 (실험 카드 유효성 조건에 mixed `dropped_iterations` = 0 — 투표 · 랭킹 모두 — 을 둔다).
1학기 혼합 부하와 부하 모델 · 대상 · 실패 정의가 달라 수치를 직접 비교하지 않는다 (§2 PREP-5 행). 혼합 랭킹은 고정 도착률(open)이라 read(400 VU closed)와 부하 모델이 달라 혼합 랭킹 수치도 read 와 비교하지 않는다.

`run<n>/k6_summary.json`(mixed, 2칸 들여쓴 JSON): `config`(실효 구성) · `http_reqs{count, rate}`(모든 요청 = 부하 투표 + 부하 랭킹 + 측정 투표 + 측정 조회) · `http_req_duration` ·
`vote` · `ranking`(count, rate, avg, min, med, max, p(90), p(95), p(99) — 부하만) · `vote_failed` · `ranking_failed`(rate · passes = 실패 수 · fails = 성공 수) ·
`vote_status{HTTP status: 수}` · `vote_fail_codes{error.code: 수}`(500 원인을 code 별로 — 목록 밖은 `other`, JSON code 가 없으면 `none`. 0 인 키는 없다) ·
`dropped_iterations`(k6 합계) · `vote_dropped_iterations` · `ranking_dropped_iterations`(시나리오별 — 합계 = 둘의 합) ·
`load_out_of_range`(부하 구간 밖이라 요청 없이 버린 투표 반복 — constant-arrival-rate 는 rate × 시간보다 1회 더 시작할 수 있어, 회차 투표 상한이 구간 크기와 같은 경계 구성에서 0 또는 1 — 기본 구성에서는 0) ·
`vus_peak`(k6 `vus` 지표의 max — 세 시나리오를 합친 활성 VU 최댓값. `dropped_iterations` > 0 일 때 `vus_peak` ≥ `vote_max_vus` + `ranking_max_vus` + 1 이면 `maxVUs` 도달로, 그보다 작으면 k6 쪽 VU 확보 문제로 본다) ·
`reflect_lag{player, poll_interval_ms, probe_interval_ms, timeout_ms, samples(= reflected + unreflected), reflected, unreflected, incomplete, first_poll(첫 조회에서 반영된 표본), votes(측정 투표 요청), votes_created(측정 투표 201), polls(측정 조회 요청), lag_request_ms{avg, max}, lag_response_ms{avg, max}, resolution_ms{avg, max}, response_minus_request_ms{min}}`.

`manifest.json`(mixed, 1-3 키에 더해): `params.vus` = null · `params.mixed` = 회차 1 요약의 `config`{vote_rate, vote_pre_vus, vote_max_vus, ranking_rate, ranking_pre_vus, ranking_max_vus, duration, probe_interval, poll_interval, probe_timeout, probe_player, load_users{start, end}, probe_users{start, end}, fault_vote_player, fault_poll_url, ranking_url, poll_url} ·
`runs[]` 에 `vote_failed_rate` · `votes_1561_start`(k6 전 — 통계 초기화 전에 읽는다) · `votes_1561_end`(k6 뒤 — pgss · pg_stat_io 덤프 뒤에 읽는다. 두 COUNT 가 회차 지표에 섞이지 않는다) · `votes_load_created`(요약 `vote_status.201`) · `votes_probe_created`(요약 `reflect_lag.votes_created`) ·
`votes_1561_consistent`(끝 = 시작 + 부하 성공 + 측정 성공) · `dropped_iterations`(k6 합계) · `vote_dropped_iterations` · `ranking_dropped_iterations`(시나리오별 — 0 이 아니면 각각 회차 번호와 함께 stderr 경고, 유효 판정에는 넣지 않는다) · `load_out_of_range`(요약 최상위 `load_out_of_range` — 0 이 아니면 회차 번호와 함께 stderr 경고, 유효 판정에는 넣지 않는다). 락 대기 `runs[].lock_wait` 는 read · mixed 모두 남긴다 (1-3).

소요 시간 (로컬 실측): mixed smoke 1회 약 4분 (회차마다 준비 약 50초 — 리셋 ~20초 · postgres `up --wait` · 앱 재생성 · nginx 재시작 — · 워밍업 5초 · 부하 10초).
본 측정 예상: 3 × (준비 약 50초 + 워밍업 30초 + 2분 + 덤프) ≈ 11–12분.

**기본값 보정 (FIX-MIXED-CALIB, 2026-11-17)** — 투표 도착률 기본값 `200/s` 를 보정 실행으로 확정했다. 결과 폴더 `perf/results/_smoke/E0/20261117T015422Z`
(`_smoke/` 는 git 에 없어 이 머신에만 있다 — 수치를 아래 표에 옮겨 둔다). 조건: 기준 E0(빈 목록) · `REDIS_ENABLED=false` · k6 v2.3.0 · 커밋 `aae8b40`(감시 경로 변경 없음) ·
`kbo-*` 외 실행 중 컨테이너 없음 · `VOTE_RATE=200 RANKING_VUS=20 SMOKE_DURATION=2m SMOKE_WARMUP=30s PROBE_TIMEOUT=30s … --test mixed --smoke`(투표 VU pre = max = 1000. 랭킹 고정 VU `RANKING_VUS` 는 FIX-MIXED-READRATE 전 구성 — 지금은 거부된다).
판정 기준(PREP-5 게이트 1): 세 회차 모두 `dropped_iterations` 0 · 투표 p95 ≤ 1s — 통과해 100/s 재확인은 하지 않았다.

| 회차 | dropped | 투표 201 | 투표 p50 · p95 · max (ms) | `vus_peak` | 랭킹 p50 · p95 (ms) · 초당 | 반영 지연(요청 기준) avg · max (ms) · 첫 조회 반영 | postgres CPU avg · max (2 vCPU = 200%) |
|---|---|---|---|---|---|---|---|
| 1 | 0 | 24,001 | 85.7 · 206.2 · 820.4 | 117 | 398.0 · 780.2 · 46.7 | 0.0 · 1 · 120/120 | 190.0% · 199.6% |
| 2 | 0 | 24,001 | 101.0 · 327.2 · 1,111.5 | 181 | 406.7 · 814.0 · 43.4 | 0.0 · 0 · 119/119 | 193.8% · 204.7% |
| 3 | 0 | 24,000 | 81.1 · 190.5 · 505.7 | 63 | 394.9 · 718.7 · 47.7 | 0.0 · 1 · 120/120 | 195.7% · 209.0% |

세 회차 모두 투표 실패 0(status 201 만 — 500 · 409 · 0 없음) · `load_out_of_range` 0 · 1561 등식 일치 · 회차 `valid=true` · 락 대기 0 이다.
E0 혼합 부하에서 postgres 는 CPU 한도(2 vCPU)에 붙어 있다 — 혼합 랭킹 p50 약 400ms 는 DB CPU 포화 상태의 값이다.
이 표는 랭킹 고정 VU(closed, 20 VU) · 옛 회차 구간(k6 시작 · 끝 구간 포함)의 값이다 — 랭킹 고정 도착률 · k6 부하 구간으로 바꾼 뒤(아래 랭킹 도착률 보정)의 수치와 비교하지 않는다.
쓰기를 4초 막는 경계 실행(`perf/checks/fixcalib_run.sh` #37–#39, R 200 · 30초 회차)에서도 2026-11-17 세 번의 실행(각 세 회차) 모두 dropped 0 · `vus_peak` 781–895(상한 1,021 — 실행마다 달라진다) · 투표 실패 0 이었다
(같은 조건에서 이전 VU 50/400 은 회차당 dropped 약 440–470).
→ FIX-MIXED-READRATE(랭킹 고정 도착률 30/s · k6 부하 구간) 뒤 같은 경계 실행은 2026-11-17 세 번의 실행에서 투표 dropped 회차당 144–283 · `vus_peak` 1,099–1,130 · 투표 실패 0 이었다 —
투표 지연이 5초를 넘어 투표 VU 상한 1,000 에 닿은 것이다. `fixcalib_run.sh` #38 은 투표 dropped 가 투표 VU 상한에 닿은 뒤에만 생겼는지(`vus_peak` ≥ 투표 VU 상한 + 1) 본다.

**랭킹 도착률 보정 (FIX-MIXED-READRATE)** — 혼합 랭킹을 고정 도착률로 바꾸고 기본값 R(`RANKING_RATE`)을 보정 실행으로 정한다.
보정 실행(2026-11-17)으로 기본값 R = `30/s` 를 정했다. 조건: 기준 E0(빈 목록) · `REDIS_ENABLED=false` · 투표 200/s · 커밋된 상태 · `kbo-*` 외 실행 중 컨테이너 없음 ·
`REDIS_ENABLED=false VOTE_RATE=200 RANKING_RATE=<r> SMOKE_DURATION=2m SMOKE_WARMUP=30s PROBE_TIMEOUT=30s bash perf/scripts/run_experiment.sh E0 --base E0 --test mixed --smoke`.
판정 기준(오케 결정 2): 세 회차 모두 투표 · 랭킹 dropped 0 이고 postgres CPU 회차 평균(그 회차 `docker_stats.csv` 의 kbo-postgres `cpu_perc` 평균 — 집계 구간 = k6 부하 구간) ≤ 140%(한도 200% 의 70%)인 값 중
가장 큰 5 단위 값. 5/s 미만이면 멈추고 보고한다.

| 랭킹 도착률 | 판정 | 결과 폴더 | postgres CPU 회차 평균 (회차 1 · 2 · 3) | dropped (투표 · 랭킹) |
|---|---|---|---|---|
| 30/s | 채택 | `perf/results/_smoke/E0/20261117T155301Z` | 120.32% · 117.21% · 117.88% | 세 회차 모두 0 · 0 |
| 35/s | 기각 | `perf/results/_smoke/E0/20261117T160333Z` | 156.24% · 153.93% · 140.10% | 세 회차 모두 0 · 0 |

두 실행 모두 세 회차 `valid=true` · 투표 · 랭킹 실패 0 · `git.dirty` false 다. 35/s 는 세 회차 모두 CPU 평균이 140% 를 넘어 기각했다.

인수 검사: `bash perf/checks/prep5_static.sh`(k6 구성 · lib.sh 함수 · git · README) · `bash perf/checks/prep5_run.sh`(본 측정 거부 · mixed smoke 2회 · 리셋 nginx · read smoke — 컨테이너와 kbo_db 를 바꾼다) ·
`bash perf/checks/fixreadrate_static.sh`(랭킹 고정 도착률 구성 · README · 랭킹 보정 폴더) · `bash perf/checks/fixreadrate_run.sh`(회차 집계 구간 · 랭킹 dropped 경고 · 혼합 워밍업 — 컨테이너와 kbo_db 를 바꾼다).

## 2. 측정 기준선 변경 기록 (E0 이전 적용 변경)

1학기 DB 사용 조건과 2학기 E0 사이에 측정 대상 경로(DB 모드 투표 · 랭킹 쿼리, PG 설정, 커넥션 풀, 시드, 자원)를 바꾼 변경을 모두 적는다.
1학기 수치와 E0 를 비교할 때 이 표가 차이의 설명이 된다.

| 변경 | 작업 ID | 영향 경로 | 비교 가능성 영향 |
|---|---|---|---|
| 경쟁 구간의 UNIQUE(`uidx_user_game`) 위반 응답 500 → 409 `DUPLICATE_VOTE` | PREP-1 | DB 모드 투표 | 응답 코드만 바뀜(500→409), 쿼리 수 · SQL 불변. 1학기 DB 모드 혼합 부하 실패율에는 이 500 이 포함되어 있어 실패율은 직접 비교 불가. development 모드의 500 스택 로그 출력도 사라진다 |
| PG 설정 전달 `-c` → 설정 파일(`perf/pg/base.conf`, 값 불변 — `pg_settings` 가 `config_file` 외 동일) · 자원 제한 신설 postgres 2 vCPU/2GiB, app-1·app-2 각 1/512MiB, redis 1/512MiB, 네 컨테이너 스왑 없음(memswap = 메모리) (1학기 무제한) | PREP-2 | PG 설정 · 전체 자원 | 설정값은 비교 가능. 자원 제한으로 RPS·지연은 1학기와 직접 비교 불가 — E0 를 override 구성에서 새로 측정 |
| 새 결정적 시드 — users 200,000 → 300,000 (200,001~300,000 은 투표 없음), votes → 정확히 1,000,000 (1557~1560 각 200,000 · 1561 200,000). 1557~1560 선수 분포는 `setseed` 로 새로 뽑아 1학기와 다르고, 1561 은 k6 도착 순 실측(196,244) 대신 의도 매핑(선수별 9,088~9,092). votes 를 새로 쓰고 `VACUUM ANALYZE` 해 블록 배치 · visibility map(all-visible) · 1561 행 순서가 1학기 테이블과 다르다 | PREP-3 | 전체 (랭킹 · 투표 쿼리의 데이터 · 테이블 물리 상태) | 1학기 수치와 직접 비교 불가 — E0 를 새로 측정한다. 특히 E4 Index Only Scan 의 heap fetch · E0 버퍼 수치는 1학기 테이블 상태와 비교하지 않는다 |
| 측정 절차 — ① k6 원시 `--out json` → 요약 JSON(`handleSummary`, p(99) 포함) ② 응답 검사 강화(1학기 `status 200` · `success` · 배열 → 비어 있지 않은 배열 · limit 이하 · 행마다 `player_id` · 숫자 `vote_count` · 숫자 내림차순, 실패는 `ranking_failed`) ③ 측정마다 리셋 뒤 postgres 재생성(빈 shared_buffers) + 워밍업 30초 ④ 측정 중 prometheus · grafana 정지 ⑤ `REDIS_ENABLED` 를 명시해 app 재생성(기본 false) + Redis `FLUSHALL`. server 코드 · 랭킹 SQL · PG 설정값 · 시드 · 인덱스는 불변 | PREP-4 | 랭킹 읽기 측정 전체 | 1학기 랭킹 측정은 측정 사이 캐시 상태 · 모니터링 부하 · 응답 판정이 달라 수치를 직접 비교하지 않는다 — E0 를 이 절차로 새로 측정한다 |
| 혼합 측정 신설(`--test mixed`, `perf/k6/mixed_1561.js`) — 1561 투표 고정 도착률(open, 기본 200/s, 유저 200,001~299,000 · P 를 뺀 21명 · 201 만 성공) + 랭킹 고정 VU(closed, 기본 20, limit=5) + 반영 지연 측정 VU 1개(P=806 · 유저 299,001~300,000). 회차마다 리셋부터 워밍업(랭킹만)까지 다시 해 세 회차 모두 1561 = 200,000 에서 시작. 락 대기 집계(`runs[].lock_wait`, read 에도) 추가. 리셋(`start_apps`)이 앱 시작 뒤 nginx 를 재시작한다(read 는 앱 재생성 뒤 nginx 를 다시 재시작하므로 측정 시점 상태는 같다). server 코드 · 랭킹 SQL · 투표 쿼리 수 · pool · PG 설정 · 시드 · 인덱스는 불변 | PREP-5 | 혼합(투표 + 랭킹) 측정 · 리셋 절차 | 1학기 혼합 부하(`k6/test_mixed_vote_ranking.js`: 500 VU closed · 쓰기 30% · 경기 1~1561 · 선수 1~810 · 유저 ≤ 50,000 무작위 · 201/409 모두 성공 · sleep 0~200ms, `k6/test_lock_contention.js`)와 부하 모델 · 대상 · 실패 정의가 달라 1학기 혼합 수치(실패율에는 PREP-1 의 경쟁 구간 500 도 섞여 있다)와 직접 비교하지 않는다. 혼합 랭킹 수치는 VU 가 달라 read(400 VU)와도 비교하지 않는다 |
| 부하 생성기 k6 `v2.0.0-rc1` → `v2.3.0` 고정(`perf/scripts/lib.sh` `K6_VERSION_PIN`, 다르면 `run_experiment.sh` 가 본 측정 거부 · smoke 경고) · 혼합 투표 시나리오 VU `preAllocatedVUs`/`maxVUs` 50/400 → pre = max = `VOTE_RATE` × 5 (기본 1000 · smoke 100, env `VOTE_PRE_VUS` · `VOTE_MAX_VUS`) — 쓰기가 막히지 않으면 도착 일정이 같고, 막히면 k6 가 VU 를 즉석 생성하느라 버리던 반복(dropped) 대신 실제 쓰기량을 유지한다. manifest `runs[].load_out_of_range` · 요약 `vus_peak` 추가. 투표 도착률 기본값 · server 코드 · 랭킹 SQL · 투표 쿼리 수 · pool · PG 설정 · 시드 · 인덱스는 불변 | FIX-MIXED-CALIB | 부하 생성기(read · mixed) · 혼합 투표 시나리오 | E0 측정 전 변경이라 2학기 실험 간 비교에는 영향 없다. 1학기와는 이미 PREP-4 · PREP-5 행에서 직접 비교하지 않는다 — 추가 손실 없음. 투표 VU 를 미리 확보해 k6 메모리가 늘었다 — 회차당 k6 시작 · 정리 부담(회차 시간 − k6 실행 시간)은 약 2–4초로 VU 40–60 인 smoke 와 같은 수준(보정 · 경계 실행 실측). 투표 도착률 기본값 200/s 는 보정 실행으로 확정했다(§1-4 기본값 보정) |
| 혼합 측정 부하 모델 · 회차 집계 구간 — ① 혼합 랭킹 시나리오 고정 VU(closed, 기본 20 VU · smoke 5) → 고정 도착률(open, `constant-arrival-rate`, 기본 30/s · smoke 3/s, VU pre = max = `RANKING_RATE` × 5, env `RANKING_RATE` · `RANKING_PRE_VUS` · `RANKING_MAX_VUS` — 옛 `RANKING_VUS` 는 거부). 혼합 측정 = 고정 읽기 + 고정 쓰기, 혼합 랭킹 지표는 지연 · 실패율 · dropped. 혼합 워밍업도 같은 랭킹 도착률(`mixed_1561.js` 랭킹만 모드, 투표 없음 — `ranking.js` 대신). 시나리오별 dropped(`vote_dropped_iterations` · `ranking_dropped_iterations`) 추가, 랭킹 dropped 도 회차마다 경고(유효 판정 밖). ② 회차 집계 구간(read · mixed) = k6 부하 구간 — k6 를 일시정지로 띄워 VU 초기화 뒤 재개하고 k6 종료에서 끝낸다. `runs[].started_at` ~ `ended_at` · `wait_events.csv` · `docker_stats.csv` · `lock_wait` 에서 k6 시작 · 끝 구간(회차당 약 2–4초, 부하 없음)이 빠지고 뺀 시간을 `runs[].excluded_start_s` · `excluded_end_s` 에 남긴다. mixed `params.vus` = null. pgss · pg_stat_io 초기화 · 덤프 시점 · 투표 도착률 200/s · `ranking.js`(read 400 VU closed) · server 코드 · 랭킹 SQL · 투표 쿼리 수 · pool · PG 설정 · 시드 · 인덱스는 불변 | FIX-MIXED-READRATE | 혼합(투표 + 랭킹) 부하 모델 · 회차 시각 · 샘플(read · mixed) | E0 측정 전 변경이라 2학기 실험 간 비교에는 영향 없다. 이전 혼합 보정 실행(§1-4 기본값 보정 — 랭킹 20 VU closed · 옛 집계 구간)의 postgres CPU(회차 평균 190–196%) · 혼합 랭킹 지연(p50 약 400ms) 수치는 부하 모델과 집계 구간이 달라 새 수치와 비교하지 않는다. 옛 구간에는 부하 없는 샘플이 섞여 회차 평균 CPU 가 낮게 나왔다(샘플 1개당 약 5%p). 랭킹 도착률 기본값 30/s 는 보정 실행으로 정했다(§1-4 랭킹 도착률 보정 — 35/s 는 postgres CPU 회차 평균 140% 초과로 기각) |
| 읽기 부하(read, `perf/k6/ranking.js`) 처음 연결 시차 · 연결 오류 대기 — ① 첫 반복 전에만 VU 마다 `(__VU − 1) × STAGGER_MS` 를 쉰다(기본 10ms, 400 VU → 약 4초에 걸쳐 처음 연결). 두 번째 반복부터는 쉬지 않는다. ② 응답 status 0(연결 실패)일 때만 `CONN_ERROR_SLEEP_MS`(기본 100ms) 쉬고 다음 반복으로 간다 — 그 요청은 그대로 `ranking_failed` 실패이고 실패율 판정 · 1% 기준은 불변. 정상 응답 경로(status ≠ 0)에는 sleep 없음. ③ 요약에 `stagger_ms` · `conn_error_sleep_ms` · `conn_failed.count`(연결 실패 수) 추가. read 워밍업 · 회차가 같은 스크립트 · 같은 동작. 원인: Windows → Docker Desktop 포트 포워딩이 400 VU 동시 연결 몰림을 받지 못해 연결 거부가 회차 내내 이어졌다(E0 read smoke 실패율 33–43%). VU 수 · 실행기(constant-vus, closed) · 부하 시간 · 응답 검사 · 혼합 부하 · server 코드 · 랭킹 SQL · 투표 쿼리 수 · pool · PG 설정 · 시드 · 인덱스는 불변 | FIX-READ-CONNBURST | 읽기 부하(read 워밍업 · 회차) | 회차 시작 약 4초(10ms × 399, 2분 회차의 약 3%) 동안 부하가 덜 찬다 — 회차 집계 구간에서 빼지 않으므로 read RPS · p50 절대값에 약간 들어간다. 모든 실험에 같은 크기로 들어가 2학기 실험 간 비교에는 중립이다. 연결 오류 대기는 연결 실패 뒤에만 쉬므로 실패가 없으면(클라우드 Linux 호스트 — 이 포트 포워딩 경로가 없다) 영향 없다. 클라우드에서도 같은 스크립트를 그대로 쓴다(시차를 끄지 않는다). 1학기 read 와는 이미 직접 비교하지 않으므로 추가 손실 없다 |
| 앱 환경 적용물 · DB 모드 랭킹 경로 선택 — `perf/env/<ID>.env`(허용 키 `RANKING_SOURCE` · `RANKING_REFRESH_MS`)를 기준 목록 · ID 적용물로 받아 app-1 · app-2 재생성에 넘기고 manifest `applies`(kind env) · `app_env` 에 남긴다. override 가 두 키를 앱에 넘긴다(기본 `RANKING_SOURCE=live` · `RANKING_REFRESH_MS` 빈 값 — 호출 셸 값은 쓰지 않는다). `voteService.getRankingDB` 에 경로 분기 1개(`live` = 기존 `getRankingByGame` 그대로 · `mv` = `ranking_mv` · `agg` = `ranking_agg`) · 앱 기동 로그 실효값 줄 1줄 추가 · `mv` 일 때만 앱 안 REFRESH 스케줄러(advisory lock, pool 밖 전용 연결 — 앱당 DB 연결 +1). EXPLAIN 은 실효 경로의 SQL(`explain_ranking_mv.sql` · `explain_ranking_agg.sql`, live 는 `explain_ranking.sql` 그대로), mv 회차는 `run<n>/refresh_log.txt` 추가. 누적 기준 `perf/bases/E4.list` 신설. live 랭킹 SQL · 파라미터 · 쿼리 수 · 투표 쿼리 수(`castVoteDB`) · pool · PG 설정 · 시드 · Redis 경로는 불변 | E7-CODE | DB 모드 랭킹 읽기(`getRankingDB`) · 앱 env · 측정 도구 | 기본이 `live` 라 E0 ~ E4 재측정 결과는 바뀌지 않는다(같은 SQL · 같은 쿼리 수, 기동 로그 1줄만 늘어난다). E7a(`mv`) · E7b(`agg`)의 차이는 적용 목록(env · DDL)으로 manifest 에 기록된다. E7a 의 전용 REFRESH 연결(앱당 +1)과 E7b 의 투표 트리거는 그 실험의 변수다 — 각 카드 · notes 에 적는다 |

## 3. 중간보고서 서술과 코드의 차이

중간보고서(2026-10-19 제출)의 서술 중 코드 · 실제 DB 와 다른 것을 적는다. 결과보고서를 쓸 때 이 표를 반영한다.

| 보고서 위치 | 보고서 서술 | 코드 사실 | 처리 |
|---|---|---|---|
| 본론 §2.3 인덱스 | votes 에는 UNIQUE(user_id, game_id) 인덱스가 있고, game_id 로 찾는 랭킹 조회에는 활용되기 어렵다 | `idx_votes_game(game_id)` 이 스키마에 있다 (`db/schema/01_tables.sql:307`) | E0 의 EXPLAIN 과 실제 DB `\d votes` 로 확인 후, 결과보고서에서 E4 의 비교를 "단일 인덱스 → 커버링 인덱스"로 서술 |
| 중간보고서의 1561 데이터 서술 | 1561 경기에 유저 1~200,000 이 `k6/vote_iter.js` 로 투표 (200,000건) | `k6/vote_iter.js` 는 shared-iterations 라 VU 가 정확히 500회씩 돌지 않아 userId 범위가 겹쳤다 — 1학기 실측 DB 모드 201 196,244 · 409 3,626 · status 0 130 (`results/vote_iter_DB.json`). 1학기 실제 상태는 재현할 수 없다 | 2학기는 의도 매핑 200,000건, 1학기 실측 196,244건과 1.9% 차이 (`perf/sql/seed_perf.sql`, 선수별 9,088~9,092표) |

## 4. 클라우드 재측정 절차

PREP-4 이후 작성한다. 로컬에서 검증한 같은 스크립트를 클라우드 환경에서 그대로 실행하는 절차를 적는다.
