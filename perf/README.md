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

## 2. 측정 기준선 변경 기록 (E0 이전 적용 변경)

1학기 DB 사용 조건과 2학기 E0 사이에 측정 대상 경로(DB 모드 투표 · 랭킹 쿼리, PG 설정, 커넥션 풀, 시드, 자원)를 바꾼 변경을 모두 적는다.
1학기 수치와 E0 를 비교할 때 이 표가 차이의 설명이 된다.

| 변경 | 작업 ID | 영향 경로 | 비교 가능성 영향 |
|---|---|---|---|
| 경쟁 구간의 UNIQUE(`uidx_user_game`) 위반 응답 500 → 409 `DUPLICATE_VOTE` | PREP-1 | DB 모드 투표 | 응답 코드만 바뀜(500→409), 쿼리 수 · SQL 불변. 1학기 DB 모드 혼합 부하 실패율에는 이 500 이 포함되어 있어 실패율은 직접 비교 불가. development 모드의 500 스택 로그 출력도 사라진다 |
| PG 설정 전달 `-c` → 설정 파일(`perf/pg/base.conf`, 값 불변 — `pg_settings` 가 `config_file` 외 동일) · 자원 제한 신설 postgres 2 vCPU/2GiB, app-1·app-2 각 1/512MiB, redis 1/512MiB, 네 컨테이너 스왑 없음(memswap = 메모리) (1학기 무제한) | PREP-2 | PG 설정 · 전체 자원 | 설정값은 비교 가능. 자원 제한으로 RPS·지연은 1학기와 직접 비교 불가 — E0 를 override 구성에서 새로 측정 |
| 새 시드 | PREP-3 | 전체 | 1학기 수치와 직접 비교 불가 — E0 를 새로 측정한다 |

## 3. 중간보고서 서술과 코드의 차이

중간보고서(2026-10-19 제출)의 서술 중 코드 · 실제 DB 와 다른 것을 적는다. 결과보고서를 쓸 때 이 표를 반영한다.

| 보고서 위치 | 보고서 서술 | 코드 사실 | 처리 |
|---|---|---|---|
| 본론 §2.3 인덱스 | votes 에는 UNIQUE(user_id, game_id) 인덱스가 있고, game_id 로 찾는 랭킹 조회에는 활용되기 어렵다 | `idx_votes_game(game_id)` 이 스키마에 있다 (`db/schema/01_tables.sql:307`) | E0 의 EXPLAIN 과 실제 DB `\d votes` 로 확인 후, 결과보고서에서 E4 의 비교를 "단일 인덱스 → 커버링 인덱스"로 서술 |

## 4. 클라우드 재측정 절차

PREP-4 이후 작성한다. 로컬에서 검증한 같은 스크립트를 클라우드 환경에서 그대로 실행하는 절차를 적는다.
