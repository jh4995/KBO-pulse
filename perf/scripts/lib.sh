#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-3 · PREP-4 · PREP-5 — perf 스크립트 · 인수 검사 공용 함수 (source 전용)
#
# 사용법:  source "<저장소>/perf/scripts/lib.sh"
#          (호출하는 스크립트가 set -euo pipefail 을 건다 — 이 파일은 셸 옵션을 바꾸지 않는다)
# 사용처:  PREP-3 이후의 새 스크립트(build_template.sh · reset_db.sh · run_experiment.sh)와
#          새 인수 검사(perf/checks/prep3_*.sh · prep4_*.sh · prep5_*.sh)만.
#          이미 수용된 perf/checks/prep0~2_*.sh 는 이 파일을 쓰지 않는다 (PREP-3 오케스트레이션 결정).
# 환경변수 (기본값):
#   PG_USER=kbo_user                컨테이너 안 psql 사용자
#   APP_URL=http://localhost        nginx 주소 (/check/db)
#   APP_WAIT=60                     wait_apps 가 기다리는 최대 시간(초)
#   TEMPLATE_DB=kbo_perf_template   리셋 원본 템플릿 DB
#   SNAPSHOT_DB=kbo_s1_snapshot     1학기 kbo_db 복제본
# 호출자가 정하는 변수:
#   WORK_DIR   rc_of · err_of 가 읽는 <이름>.rc / <이름>.err 의 임시 디렉터리 (인수 검사)
#
# 함수:
#   pass / fail / FAILED_ROWS        인수 검사 행 판정 출력
#   rc_of / err_of                   인수 검사가 남긴 실행 결과 파일 읽기
#   psql_q <db> <sql>                컨테이너 안 psql — 결과만, 실패하면 "ERR:<메시지>"
#   db_exists <name>                 pg_database 에 있으면 1, 없으면 0
#   wait_apps / check_db_6           두 앱 인스턴스의 /check/db 대기 · 6회 확인
#   require_no_lock                  측정 lock 이 있으면 exit 2
#   psql_do <db> <sql>               psql_q + 실패 시 stderr · 반환 1
#   compose_do <인자...>             저장소 루트에서 compose.sh 실행 (환경변수 그대로)
#   stop_apps / start_apps / verify_apps   app-1 · app-2 정지 · 시작(+ nginx 재시작) · /check/db 확인 (override 구성)
#   wait_apps_listen                 nginx 를 거치기 전에 두 앱 컨테이너가 listen 할 때까지 대기
#   restart_stopped_apps             실패 정리 — 이 실행이 멈춘 앱을 다시 띄우고 nginx 를 재시작한다 (판정 없음)
#   ensure_snapshot                  1학기 스냅샷 확보 (없을 때만 kbo_db 복제)
#   reset_from_template              kbo_db 를 템플릿에서 재생성 (시드 실행 없음)
#   expand_seed / print_fingerprints seed_perf.sql include 펼침 · 템플릿 지문 출력
#   build_template_db                시드로 템플릿 DB 생성 (이미 있으면 거부)
#   drop_unfinished_template         빌드 실패 시 이번 빌드가 만든 미완성 템플릿만 정리
#   (PREP-4 측정 실행 — run_experiment.sh)
#   valid_id <이름>                  실험 · 기준 ID 이름 규칙 (compose.sh 의 PG_CONF 규칙과 같다)
#   acquire_lock / release_lock      측정 lock 원자 생성 · 이 실행이 만든 lock 만 삭제
#   resolve_applies <기준ID> <ID>    기준 목록 + 이번 ID 적용물 풀기 (위치 · 존재 · 이중 적용 · conf 수 · env 수 · env 내용 검사)
#   check_env_apply <env 경로>       앱 환경 적용물 perf/<경로> 내용 검사 (허용 키 · 값 · 중복 키) — E7-CODE
#   env_apply_get <env 경로> <키>    앱 환경 적용물의 값 (없으면 빈 출력) — E7-CODE
#   watch_status                     감시 경로의 커밋 안 된 변경 (git status --porcelain)
#   make_stamp_dir <상위 디렉터리>   UTC 스탬프 폴더를 -p 없이 만든다 (이미 있으면 거부)
#   psql_stdin <db> [psql 옵션...]   stdin 의 SQL 을 컨테이너 psql 한 세션으로 실행
#   apps_db_direct                   두 앱 컨테이너 안에서 /check/db 직접 확인 ("ok" | "ng:…")
#   start_samplers / stop_samplers   wait_event 1초 · docker stats 샘플러 (시작 신호 · 정지 플래그 파일 방식)
#   go_samplers / signal_samplers    샘플러 시작 신호 · 정지 플래그만 만든다 (회차 시작 · 끝 시각에 맞춘다 — FIX-MIXED-READRATE)
#   kill_sampler_sessions            남은 샘플러 세션(application_name=perf_sampler) 정리
#   now_iso / now_ms                 UTC 시각 (밀리초, ISO 8601) · epoch 밀리초
#   ms_iso <epoch 밀리초> / ms_to_s <밀리초>   epoch 밀리초 → now_iso 형식 · 밀리초 → 초(소수 3자리)
#   json_str / json_str_or_null / json_lines   JSON 문자열 · 빈 값이면 null · 문자열 배열 (jq 없이)
#   json_inner_or <JSON 객체> <대체>   객체의 바깥 {} 를 벗긴 키 목록 (비어 있으면 대체 문자열)
#   (PREP-5 혼합 측정 — run_experiment.sh)
#   k6_block_of <요약> <블록>          k6 요약 JSON 의 최상위 객체 블록 하나 (없거나 비었으면 빈 출력)
#   k6_value_of <요약> <블록|-> <키>   k6 요약 JSON 의 숫자 하나 (없으면 빈 출력)
#   k6_rate_of <요약 경로> <지표 이름>   k6 요약 JSON 에서 그 지표 블록의 rate (없으면 빈 출력)
#   lock_wait_summary <wait_events.csv>  Lock 대기 집계 JSON 한 줄 (샘플 수 · Lock 세션 합 · wait_event 별)
#   foreign_containers               stdin 의 컨테이너 이름 중 kbo- 로 시작하지 않는 것
#   card_state <저장소 루트> <ID>    perf/results/<ID>/card.md 상태 (missing | untracked | modified | clean)
#   refresh_nginx                    두 앱 listen 대기 → nginx 재시작 (앱 IP 가 바뀐 뒤 고정 upstream 갱신)
#   (FIX-MIXED-CALIB k6 버전 고정 — run_experiment.sh)
#   K6_VERSION_PIN                   측정에 쓰는 k6 고정 버전 (저장소의 유일한 정의 — 환경변수로 바꾸지 않는다)
#   k6_version_ok <k6 version 첫 줄>   그 줄의 버전이 K6_VERSION_PIN 과 정확히 같으면 0, 아니면 1 (출력 없음)
# ──────────────────────────────────────────────

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  echo "lib.sh 는 source 전용이다: source perf/scripts/lib.sh" >&2
  exit 1
fi

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$LIB_DIR/../.." && pwd)"
LOCK_FILE="$ROOT_DIR/perf/.experiment.lock"
COMPOSE_SH="$ROOT_DIR/perf/scripts/compose.sh"

PG_USER="${PG_USER:-kbo_user}"
APP_URL="${APP_URL:-http://localhost}"
APP_WAIT="${APP_WAIT:-60}"
TEMPLATE_DB="${TEMPLATE_DB:-kbo_perf_template}"
SNAPSHOT_DB="${SNAPSHOT_DB:-kbo_s1_snapshot}"

# 측정 DB — 리셋 대상. 앱이 붙는 DB(.env DB_NAME, server/src/config/db.js 기본값)와 같아야 한다
MEASURE_DB="kbo_db"
# app-1 · app-2 의 컨테이너 이름 (docker-compose.yml container_name)
APP_CONTAINERS=(kbo-app-1 kbo-app-2)

# 인수 검사가 스크립트를 부르기 전에 지우는 환경변수 (PG_CONF + 자원 제한 6개)
CLEAR_VARS=(PG_CONF PG_CPUS PG_MEM APP_CPUS APP_MEM REDIS_CPUS REDIS_MEM)
# run_experiment.sh --test mixed 가 perf/k6/mixed_1561.js 에 -e 로 넘기는 환경변수 (perf/README.md §1-4) — 호출 환경에 값이 있을 때만 넘긴다.
#   회차 부하와 혼합 워밍업(랭킹만)에 같은 값을 넘긴다 — 워밍업 랭킹 도착률 = 회차 랭킹 도착률 (FIX-MIXED-READRATE).
#   랭킹만 모드 RANKING_ONLY 는 여기 없다 — run_experiment 가 워밍업에만 넘긴다
MIXED_ENV=(VOTE_RATE RANKING_RATE RANKING_PRE_VUS RANKING_MAX_VUS PROBE_INTERVAL POLL_INTERVAL PROBE_TIMEOUT PROBE_PLAYER
           LOAD_USER_START LOAD_USER_END PROBE_USER_START PROBE_USER_END FAULT_VOTE_PLAYER FAULT_POLL_URL VOTE_PRE_VUS VOTE_MAX_VUS)
# 측정에 쓰는 k6 고정 버전 (FIX-MIXED-CALIB) — 저장소에서 이 줄 한 곳에만 둔다. 호출 환경의 값으로 덮어쓰지 않는다
K6_VERSION_PIN="2.3.0"

# ──────────────────────────────────────────────
# 인수 검사 판정 — 출처: perf/checks/prep2_pg_runtime.sh
# ──────────────────────────────────────────────
FAILED_ROWS=()

# pass <행> <요약>
pass() { echo "[행 $1] 통과 — $2"; }

# fail <행> <동작> <기대> <실제> — FAILED_ROWS 에 행을 더한다
fail() {
  echo "[행 $1] 실패 — $2"
  echo "        기대: $3"
  echo "        실제: $4"
  FAILED_ROWS+=("$1")
}

# ──────────────────────────────────────────────
# 인수 검사의 실행 결과 파일 — 출처: perf/checks/prep2_pg_runtime.sh
# (검사가 WORK_DIR 에 <이름>.rc / <이름>.err 를 남기고 읽는다)
# ──────────────────────────────────────────────

# rc_of <이름> — 검사가 남긴 <이름>.rc (종료 코드)
rc_of() { cat "${WORK_DIR:?WORK_DIR 가 정해지지 않았다}/$1.rc"; }

# err_of <이름> — 검사가 남긴 <이름>.err 의 마지막 5줄 (한 줄, 240자)
err_of() { tr -d '\r' <"${WORK_DIR:?WORK_DIR 가 정해지지 않았다}/$1.err" | tail -5 | tr '\n' ' ' | cut -c1-240; }

# ──────────────────────────────────────────────
# psql — 출처: perf/checks/prep0_test_infra.sh (DB 인자) + perf/checks/prep2_pg_runtime.sh (ERR: 처리)
# ──────────────────────────────────────────────

# psql_q <db> <sql> — 컨테이너 안 psql. 결과만 (열 구분 '|', 줄바꿈 → ';'). 실패하면 "ERR:<메시지>"
psql_q() {
  local out
  if out="$(cd "$ROOT_DIR" && docker compose exec -T postgres \
      psql -v ON_ERROR_STOP=1 -U "$PG_USER" -d "$1" -tA -F '|' -c "$2" 2>&1)"; then
    printf '%s' "$out" | tr -d '\r' | sed '/^$/d' | paste -sd';' -
  else
    printf 'ERR:%s' "$(printf '%s' "$out" | tr -d '\r' | tr '\n' ' ' | cut -c1-160)"
  fi
}

# db_exists <name> — pg_database 에 있으면 1, 없으면 0 (조회 실패면 "ERR:…")
db_exists() {
  psql_q postgres "SELECT COUNT(*) FROM pg_database WHERE datname = '$1'"
}

# ──────────────────────────────────────────────
# 앱 연결 확인 — 출처: perf/checks/prep2_pg_runtime.sh (엔드포인트 server/src/routes/health.js)
# ──────────────────────────────────────────────

# wait_apps — /check/db 에서 app-1 · app-2 둘 다 200 을 볼 때까지 (최대 APP_WAIT 초). 판정은 하지 않는다
wait_apps() {
  local deadline=$((SECONDS + APP_WAIT)) seen1=0 seen2=0 resp status inst
  while [ "$SECONDS" -lt "$deadline" ]; do
    resp="$(curl -s -i --max-time 5 "$APP_URL/check/db" 2>/dev/null | tr -d '\r' || true)"
    status="$(printf '%s\n' "$resp" | head -n 1 | awk '{print $2}' || true)"
    inst="$(printf '%s' "$resp" | grep -oE '"instance":"[^"]*"' | head -n 1 | sed 's/.*:"\(.*\)"/\1/' || true)"
    if [ "$status" = "200" ]; then
      [ "$inst" = "app-1" ] && seen1=1
      [ "$inst" = "app-2" ] && seen2=1
      if [ "$seen1" = "1" ] && [ "$seen2" = "1" ]; then return 0; fi
    fi
    sleep 1
  done
  return 0
}

# check_db_6 — GET /check/db 6회. "통과여부<TAB>요약" 을 출력 (통과여부 = ok | ng)
check_db_6() {
  local statuses=() instances=() okcount=0 resp status inst i
  for i in 1 2 3 4 5 6; do
    resp="$(curl -s -i --max-time 10 "$APP_URL/check/db" 2>/dev/null | tr -d '\r' || true)"
    status="$(printf '%s\n' "$resp" | head -n 1 | awk '{print $2}' || true)"
    inst="$(printf '%s' "$resp" | grep -oE '"instance":"[^"]*"' | head -n 1 | sed 's/.*:"\(.*\)"/\1/' || true)"
    statuses+=("${status:-없음}")
    instances+=("${inst:-없음}")
    printf '%s' "$resp" | grep -qF '"status":"ok"' && okcount=$((okcount + 1))
  done
  local all200=1 s
  for s in "${statuses[@]}"; do [ "$s" = "200" ] || all200=0; done
  local has1=0 has2=0
  printf '%s\n' "${instances[@]}" | grep -qx app-1 && has1=1
  printf '%s\n' "${instances[@]}" | grep -qx app-2 && has2=1
  local verdict=ng
  if [ "$all200" = "1" ] && [ "$okcount" = "6" ] && [ "$has1" = "1" ] && [ "$has2" = "1" ]; then verdict=ok; fi
  printf '%s\tstatus=%s · status ok %s/6 · instance=%s' "$verdict" "${statuses[*]}" "$okcount" "${instances[*]}"
}

# ──────────────────────────────────────────────
# 전제 — 출처: perf/checks/prep2_pg_runtime.sh
# ──────────────────────────────────────────────

# require_no_lock — 측정 lock 이 있으면 stderr 에 알리고 exit 2 (측정 중에는 검사하지 않는다)
require_no_lock() {
  if [ -e "$LOCK_FILE" ]; then
    echo "[전제] 측정 lock 이 있습니다 ($LOCK_FILE) — 측정 중에는 검사하지 않는다" >&2
    exit 2
  fi
}

# ──────────────────────────────────────────────
# 스냅샷 · 리셋 · 빌드 (PREP-3)
# - 아래 함수는 실패를 0 이 아닌 반환값으로 알린다 (호출하는 쪽이 if/|| 로 받아도 빠짐없이 멈추도록
#   명령마다 결과를 직접 확인한다 — 그 문맥에서는 set -e 가 함수 안에 걸리지 않는다)
# - 앱 정지 여부는 APPS_STOPPED 로 남긴다 — 스크립트의 trap 이 실패 시 앱을 다시 띄우는 데 쓴다
# ──────────────────────────────────────────────
APPS_STOPPED=0
# 이번 빌드가 TEMPLATE_DB 를 만들었고 아직 IS_TEMPLATE 까지 가지 못했으면 1
BUILD_UNFINISHED=0

# psql_do <db> <sql> — psql_q 로 실행하고 결과를 출력한다. 실패하면 stderr 에 메시지를 내고 1
psql_do() {
  local out
  out="$(psql_q "$1" "$2")"
  case "$out" in
    ERR:*)
      echo "psql 실패 (db=$1): ${out#ERR:}" >&2
      return 1
      ;;
  esac
  printf '%s' "$out"
}

# compose_do <compose.sh 인자...> — 저장소 루트에서 override 구성 compose.sh 를 실행한다 (출력은 stderr).
#   PG_CONF · 자원 제한 · REDIS_ENABLED 는 호출한 셸의 환경 그대로 넘어간다
compose_do() {
  (cd "$ROOT_DIR" && bash "$COMPOSE_SH" "$@") >&2
}

# compose_app <하위 명령> — override 구성으로 app-1 · app-2 에 stop / start 를 실행한다 (출력은 stderr)
compose_app() {
  compose_do "$1" app-1 app-2
}

# stop_apps — app-1 · app-2 를 멈춘다 (측정 DB 연결을 끊기 위해). 이미 멈췄으면 아무것도 하지 않는다
stop_apps() {
  if [ "$APPS_STOPPED" = "1" ]; then
    return 0
  fi
  echo "[앱] app-1 · app-2 정지"
  APPS_STOPPED=1
  if ! compose_app stop; then
    echo "app-1 · app-2 정지 실패" >&2
    return 1
  fi
}

# start_apps — app-1 · app-2 를 시작하고, 두 앱이 listen 하면 nginx 를 재시작한 뒤(다시 시작한 앱의 IP 가 바뀌었을 수 있다)
#   nginx 경유 /check/db 로 두 인스턴스가 ok 인지 확인한다
start_apps() {
  echo "[앱] app-1 · app-2 시작"
  if ! compose_app start; then
    echo "app-1 · app-2 시작 실패" >&2
    return 1
  fi
  APPS_STOPPED=0
  if ! refresh_nginx; then
    echo "nginx 재시작 실패" >&2
    return 1
  fi
  verify_apps
}

# wait_apps_listen — 두 앱 컨테이너 안에서 /health 가 응답할 때까지 기다린다 (최대 APP_WAIT 초, 판정 없음).
#   nginx 를 거쳐 먼저 폴링하면 아직 listen 전인 앱이 connection refused 를 내고, nginx 가 그 앱을
#   fail_timeout(기본 10초) 동안 빼 버려 /check/db 가 그만큼 502 를 낸다 (리셋 시간의 대부분이었다)
#   wget 출력은 `-O -` 로 받아 호스트에서 버린다 — 인자에 /dev/null 을 넘기면 Git Bash(MSYS)가 `nul` 로 바꿔 컨테이너 /app(= ./server)에 server/nul 을 만든다
wait_apps_listen() {
  local deadline=$((SECONDS + APP_WAIT)) c
  for c in "${APP_CONTAINERS[@]}"; do
    until docker exec "$c" wget -q -O - http://127.0.0.1:3000/health >/dev/null 2>&1; do
      [ "$SECONDS" -lt "$deadline" ] || return 0
      sleep 0.2
    done
  done
}

# restart_stopped_apps — 실패로 끝날 때 이 실행이 멈춘 app-1 · app-2 를 다시 띄우고, listen 하면 nginx 를 재시작한다
#   (스크립트 trap 용, 판정 없음)
restart_stopped_apps() {
  if [ "$APPS_STOPPED" != "1" ]; then
    return 0
  fi
  echo "[정리] 실패 — app-1 · app-2 를 다시 시작한다" >&2
  compose_app start || true
  refresh_nginx || echo "nginx 재시작 실패" >&2
}

# verify_apps — /check/db 6회가 200 · ok · app-1 · app-2 인지 확인한다 (아니면 1)
verify_apps() {
  local verdict summary
  wait_apps
  IFS=$'\t' read -r verdict summary <<<"$(check_db_6)"
  if [ "$verdict" != "ok" ]; then
    echo "/check/db 확인 실패 — $summary" >&2
    return 1
  fi
  echo "[앱] /check/db — $summary"
}

# terminate_db_backends <db> — <db> 에 붙은 다른 세션을 끊는다
terminate_db_backends() {
  psql_do postgres "SELECT COUNT(pg_terminate_backend(pid)) FROM pg_stat_activity
                     WHERE datname = '$1' AND pid <> pg_backend_pid()" >/dev/null
}

# ensure_snapshot — SNAPSHOT_DB 가 없으면 app-1 · app-2 를 멈추고 MEASURE_DB 의 남은 연결을 끊은 뒤
#                   CREATE DATABASE <SNAPSHOT_DB> TEMPLATE <MEASURE_DB> 로 복제한다. 있으면 건너뛴다.
#                   앱을 멈췄으면 다시 띄우지 않는다 (APPS_STOPPED=1) — 호출하는 쪽이 끝에서 start_apps 를 부른다
ensure_snapshot() {
  local ex
  ex="$(db_exists "$SNAPSHOT_DB")"
  if [ "$ex" = "1" ]; then
    echo "[스냅샷] $SNAPSHOT_DB 가 이미 있다 — 건너뜀"
    return 0
  fi
  if [ "$ex" != "0" ]; then
    echo "스냅샷 DB '$SNAPSHOT_DB' 조회 실패 — $ex" >&2
    return 1
  fi
  echo "[스냅샷] $SNAPSHOT_DB 가 없다 — 현재 $MEASURE_DB 를 복제한다"
  stop_apps || return 1
  terminate_db_backends "$MEASURE_DB" || return 1
  psql_do postgres "CREATE DATABASE $SNAPSHOT_DB TEMPLATE $MEASURE_DB" >/dev/null || return 1
  echo "[스냅샷] $SNAPSHOT_DB 생성"
}

# reset_from_template — TEMPLATE_DB 가 템플릿으로 있는지 맨 먼저 확인하고(없으면 아무것도 건드리지 않고 1),
#                       스냅샷 확보 → app-1 · app-2 정지 → MEASURE_DB 강제 삭제(남은 연결 정리) →
#                       CREATE DATABASE <MEASURE_DB> TEMPLATE <TEMPLATE_DB> → 앱 시작 · /check/db 확인.
#                       postgres 컨테이너는 재생성하지 않는다
reset_from_template() {
  local tpl
  tpl="$(psql_q postgres "SELECT COUNT(*) FROM pg_database WHERE datname = '$TEMPLATE_DB' AND datistemplate")"
  if [ "$tpl" != "1" ]; then
    echo "reset: 템플릿 DB '$TEMPLATE_DB' 가 없다 (IS_TEMPLATE 인 DB 로 조회=$tpl) — $MEASURE_DB 를 건드리지 않고 멈춘다" >&2
    echo "reset: 먼저 bash perf/scripts/build_template.sh 로 템플릿을 만든다" >&2
    return 1
  fi
  ensure_snapshot || return 1
  stop_apps || return 1
  echo "[리셋] $MEASURE_DB 삭제 (WITH FORCE — 남은 연결을 끊는다) → $TEMPLATE_DB 에서 다시 생성"
  psql_do postgres "DROP DATABASE IF EXISTS $MEASURE_DB WITH (FORCE)" >/dev/null || return 1
  psql_do postgres "CREATE DATABASE $MEASURE_DB TEMPLATE $TEMPLATE_DB" >/dev/null || return 1
  start_apps || return 1
}

# expand_seed — perf/sql/seed_perf.sql 의 "-- @include <저장소 기준 경로>" 줄을 그 파일 내용으로 펼쳐 stdout 으로 낸다
#               (CR 제거). 표지가 가리키는 파일이 없으면 1
expand_seed() {
  local seed="$ROOT_DIR/perf/sql/seed_perf.sql" inc
  if [ ! -f "$seed" ]; then
    echo "시드 파일이 없다: perf/sql/seed_perf.sql" >&2
    return 1
  fi
  # 대상이 없으면 awk 가 exit 1 — 호출하는 쪽이 출력 전체를 변수로 받으므로 일부만 펼친 SQL 은 쓰이지 않는다
  tr -d '\r' <"$seed" | awk -v root="$ROOT_DIR" '
    /^-- @include [^[:space:]]+[[:space:]]*$/ {
      f = root "/" $3
      if ((getline line < f) < 0) { print "seed_perf.sql 의 include 대상이 없다: " $3 > "/dev/stderr"; exit 1 }
      print "-- ── include " $3 " 시작"
      do { sub(/\r$/, "", line); print line } while ((getline line < f) > 0)
      close(f)
      print ""
      print "-- ── include " $3 " 끝"
      next
    }
    { print }'
}

# print_fingerprints <db> — 1557~1560 · 1561 · users 지문(md5)을 출력한다
#   식은 perf/checks/prep3_template_repro.sh 헤더의 지문 식과 같다
print_fingerprints() {
  local ts="COALESCE(to_char(voted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS.US'), '-')"
  local row fp1557 fp1561 fpusers
  row="$(psql_do "$1" "SELECT
      (SELECT md5(string_agg(game_id || ':' || user_id || ':' || player_id || ':' || $ts, ',' ORDER BY game_id, user_id)) FROM votes WHERE game_id BETWEEN 1557 AND 1560),
      (SELECT md5(string_agg(user_id || ':' || player_id || ':' || $ts, ',' ORDER BY user_id)) FROM votes WHERE game_id = 1561),
      (SELECT md5(string_agg(user_id || ':' || username, ',' ORDER BY user_id)) FROM users)")" || return 1
  IFS='|' read -r fp1557 fp1561 fpusers <<<"$row"
  echo "[지문] 1557~1560 = $fp1557"
  echo "[지문] 1561      = $fp1561"
  echo "[지문] users     = $fpusers"
}

# build_template_db — TEMPLATE_DB 가 이미 있으면 아무것도 하지 않고 1 (덮어쓰지 않는다, --force 없음).
#                     스냅샷 확보 → CREATE DATABASE <TEMPLATE_DB> TEMPLATE <SNAPSHOT_DB> →
#                     perf/sql/seed_perf.sql(include 펼침)을 psql 단일 세션 stdin 으로 실행 →
#                     IS_TEMPLATE true → 지문 출력 → 앱이 멈춰 있으면 시작 · /check/db 확인.
#                     MEASURE_DB 는 바꾸지 않는다. 진행 상태는 BUILD_UNFINISHED 에 남긴다
build_template_db() {
  local ex seed_sql
  ex="$(db_exists "$TEMPLATE_DB")"
  if [ "$ex" != "0" ]; then
    echo "build: 템플릿 DB '$TEMPLATE_DB' 가 이미 있다 (조회=$ex) — 덮어쓰지 않는다. 다시 만들려면 사용자가 직접 지운 뒤 실행한다" >&2
    return 1
  fi
  # DB 를 만들기 전에 시드를 펼친다 — include 대상이 없으면 아무것도 만들지 않고 멈춘다
  seed_sql="$(expand_seed)" || return 1
  ensure_snapshot || return 1
  echo "[빌드] $TEMPLATE_DB 생성 (TEMPLATE $SNAPSHOT_DB)"
  psql_do postgres "CREATE DATABASE $TEMPLATE_DB TEMPLATE $SNAPSHOT_DB" >/dev/null || return 1
  BUILD_UNFINISHED=1

  echo "[빌드] perf/sql/seed_perf.sql 실행 (단일 psql 세션)"
  if ! printf '%s\n' "$seed_sql" | (cd "$ROOT_DIR" && docker compose exec -T postgres \
      psql -v ON_ERROR_STOP=1 -X -q -U "$PG_USER" -d "$TEMPLATE_DB"); then
    echo "build: seed_perf.sql 실행 실패 (대상 $TEMPLATE_DB)" >&2
    return 1
  fi

  psql_do postgres "ALTER DATABASE $TEMPLATE_DB IS_TEMPLATE true" >/dev/null || return 1
  BUILD_UNFINISHED=0
  echo "[빌드] $TEMPLATE_DB IS_TEMPLATE true"
  print_fingerprints "$TEMPLATE_DB" || return 1

  if [ "$APPS_STOPPED" = "1" ]; then
    start_apps || return 1
  else
    verify_apps || return 1
  fi
}

# drop_unfinished_template — 이번 빌드가 만들었고 IS_TEMPLATE 까지 가지 못한 TEMPLATE_DB 를 지운다
#                            (중간 상태의 DB 가 템플릿 이름으로 남아 리셋 원본이 되지 않게). 그 밖에는 아무것도 지우지 않는다
drop_unfinished_template() {
  if [ "$BUILD_UNFINISHED" = "1" ]; then
    echo "[정리] 빌드가 끝나지 않은 $TEMPLATE_DB 를 지운다" >&2
    psql_q postgres "DROP DATABASE IF EXISTS $TEMPLATE_DB WITH (FORCE)" >/dev/null
  fi
}

# ──────────────────────────────────────────────
# 측정 실행 (PREP-4) — perf/scripts/run_experiment.sh 가 쓴다
# - 거부 사유는 stderr 에 내고 0 이 아닌 값을 돌려준다 (호출하는 쪽이 exit 한다)
# ──────────────────────────────────────────────

# 실험 ID · 기준 ID · 적용물 이름 규칙 (compose.sh 의 PG_CONF 규칙과 같다 — 경로 구분자 · 앞 '.' 금지)
NAME_RE='[A-Za-z0-9_][A-Za-z0-9_.-]*'
ID_RE="^${NAME_RE}\$"
# 기준 목록 항목으로 허용하는 위치 (perf/ 기준 경로)
APPLY_CONF_RE="^pg/${NAME_RE}\\.conf\$"
APPLY_SQL_RE="^sql/experiments/${NAME_RE}\\.sql\$"
# 앱 환경 적용물 (E7-CODE) — app-1 · app-2 재생성에 넘기는 env. 목록 + ID 를 합쳐 하나만
APPLY_ENV_RE="^env/${NAME_RE}\\.env\$"
# 앱 환경 적용물에 쓸 수 있는 키 · RANKING_SOURCE 값 (server/src/services/voteService.js resolveRankingConfig 와 같은 규칙)
APP_ENV_KEYS=(RANKING_SOURCE RANKING_REFRESH_MS)
RANKING_SOURCE_VALUES=(live mv agg)
# RANKING_REFRESH_MS 상한 — setInterval 최대 지연 (넘으면 Node 가 1ms 로 바꾼다. 앱도 같은 값으로 거부한다)
RANKING_REFRESH_MS_MAX=2147483647
# 커밋 안 된 변경이 있으면 본 측정을 거부하는 경로 (PREP-4 오케 결정 3 · E7-CODE perf/env)
WATCH_PATHS=(server perf/k6 perf/pg perf/sql perf/scripts perf/bases perf/env db k6 docker-compose.yml)
# wait_event 샘플러 세션의 application_name — postgres DB 에 붙으므로 pgss 덤프(kbo_db dbid)에서 빠진다
SAMPLER_APP="perf_sampler"
# docker stats 샘플 대상
STATS_CONTAINERS=(kbo-postgres kbo-app-1 kbo-app-2 kbo-redis kbo-nginx)

# 이 실행이 만든 lock 의 내용 (비어 있으면 이 실행은 lock 을 갖고 있지 않다)
LOCK_TOKEN=""
# 샘플러 상태 (stop_samplers 가 정리한다). SAMPLER_DIR 은 이 실행의 임시 디렉터리 —
#   stop(정지 플래그) · docker_stats_ms(docker stats 1회 소요 ms, 줄마다)를 둔다
SAMPLER_DIR=""
SAMPLER_PIDS=()
# 마지막 stop_samplers 가 모은 docker stats 1회 소요 (JSON 또는 null)
DOCKER_STATS_MS_JSON="null"

# valid_id <이름> — 이름 규칙에 맞으면 0
valid_id() { [[ "$1" =~ $ID_RE ]]; }

# acquire_lock <내용> — LOCK_FILE 을 원자적으로 만든다 (noclobber = O_EXCL 생성 — 동시에 시작해도 하나만 성공).
#   이미 있으면 stderr 에 그 내용을 알리고 1. 성공하면 LOCK_TOKEN=<내용> (비어 있지 않아야 한다)
acquire_lock() {
  if ( set -o noclobber; printf '%s\n' "$1" >"$LOCK_FILE" ) 2>/dev/null; then
    LOCK_TOKEN="$1"
    return 0
  fi
  echo "측정 lock perf/.experiment.lock 이 이미 있다 — 다른 측정이 진행 중이거나 남은 lock 이다 (내용: $(tr -d '\r' <"$LOCK_FILE" 2>/dev/null | head -c 200 | tr '\n' ' '))" >&2
  echo "시작하지 않는다. 진행 중인 측정이 없음을 확인한 뒤에만 사용자가 직접 지운다" >&2
  return 1
}

# release_lock — 이 실행이 만든 lock (내용이 LOCK_TOKEN 그대로) 만 지운다. 다른 실행의 lock 은 건드리지 않는다
release_lock() {
  if [ -n "$LOCK_TOKEN" ] && [ -f "$LOCK_FILE" ] \
     && [ "$(tr -d '\r' <"$LOCK_FILE" 2>/dev/null)" = "$LOCK_TOKEN" ]; then
    rm -f -- "$LOCK_FILE"
  fi
  LOCK_TOKEN=""
}

# env_apply_lines <env 경로> — perf/<경로> 의 주석 · 빈 줄이 아닌 줄 (CR · 앞뒤 공백 제거)
env_apply_lines() {
  local line
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line//$'\r'/}"
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [ -n "$line" ] || continue
    [ "${line:0:1}" != "#" ] || continue
    printf '%s\n' "$line"
  done <"$ROOT_DIR/perf/$1"
}

# check_env_apply <env 경로> — 앱 환경 적용물 perf/<경로>(perf/ 기준, env/<이름>.env)의 내용을 검사한다.
#   줄마다 KEY=VALUE, 빈 줄 · '#' 주석 줄 허용. 거부(stderr 에 파일 · 키 이름, 1):
#   KEY=VALUE 형식이 아닌 줄 · 허용 밖 키(APP_ENV_KEYS 밖) · 같은 키 두 번 · RANKING_SOURCE 값이 live | mv | agg 밖 ·
#   mv 인데 RANKING_REFRESH_MS 가 없거나 양의 정수(RANKING_REFRESH_MS_MAX 이하)가 아님 · mv 가 아닌데 RANKING_REFRESH_MS 가 있음.
#   RANKING_SOURCE 가 없으면 live 로 본다
check_env_apply() {
  local f="perf/$1" line key val k ok source="" has_source=0 refresh="" has_refresh=0
  local -A seen=()
  while IFS= read -r line; do
    if [[ ! "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
      echo "앱 환경 적용물 $f 의 줄 '$line' 은 KEY=VALUE 형식이 아니다" >&2
      return 1
    fi
    key="${BASH_REMATCH[1]}"
    val="${BASH_REMATCH[2]}"
    ok=0
    for k in "${APP_ENV_KEYS[@]}"; do [ "$k" = "$key" ] && ok=1; done
    if [ "$ok" != "1" ]; then
      echo "앱 환경 적용물 $f 의 키 '$key' 는 쓸 수 없다 (허용 키: ${APP_ENV_KEYS[*]})" >&2
      return 1
    fi
    if [ -n "${seen[$key]:-}" ]; then
      echo "앱 환경 적용물 $f 에 키 $key 가 두 번 있다" >&2
      return 1
    fi
    seen[$key]=1
    case "$key" in
      RANKING_SOURCE) source="$val"; has_source=1 ;;
      RANKING_REFRESH_MS) refresh="$val"; has_refresh=1 ;;
    esac
  done < <(env_apply_lines "$1")

  if [ "$has_source" = "1" ]; then
    ok=0
    for k in "${RANKING_SOURCE_VALUES[@]}"; do [ "$k" = "$source" ] && ok=1; done
    if [ "$ok" != "1" ]; then
      echo "앱 환경 적용물 $f 의 RANKING_SOURCE='$source' 는 쓸 수 없다 (${RANKING_SOURCE_VALUES[*]})" >&2
      return 1
    fi
  else
    source=live
  fi
  if [ "$source" = "mv" ]; then
    if [ "$has_refresh" != "1" ]; then
      echo "앱 환경 적용물 $f 가 RANKING_SOURCE=mv 인데 RANKING_REFRESH_MS 가 없다 (양의 정수 ms)" >&2
      return 1
    fi
    if [[ ! "$refresh" =~ ^[1-9][0-9]*$ ]] || [ "${#refresh}" -gt "${#RANKING_REFRESH_MS_MAX}" ] \
       || { [ "${#refresh}" -eq "${#RANKING_REFRESH_MS_MAX}" ] && [[ "$refresh" > "$RANKING_REFRESH_MS_MAX" ]]; }; then
      echo "앱 환경 적용물 $f 의 RANKING_REFRESH_MS='$refresh' 는 양의 정수(ms, $RANKING_REFRESH_MS_MAX 이하)가 아니다" >&2
      return 1
    fi
  elif [ "$has_refresh" = "1" ]; then
    echo "앱 환경 적용물 $f 가 RANKING_SOURCE=$source 인데 RANKING_REFRESH_MS 가 있다 (mv 일 때만 쓴다)" >&2
    return 1
  fi
}

# env_apply_get <env 경로> <키> — 앱 환경 적용물 perf/<경로> 에서 <키> 의 값 (없으면 빈 출력). check_env_apply 를 통과한 파일에만 쓴다
env_apply_get() {
  local line
  while IFS= read -r line; do
    if [ "${line%%=*}" = "$2" ]; then
      printf '%s' "${line#*=}"
      return 0
    fi
  done < <(env_apply_lines "$1")
}

# resolve_applies <기준ID> <ID> — perf/bases/<기준ID>.list 의 항목(적용 순서) 뒤에 이번 ID 의 적용물
#   (perf/pg/<ID>.conf → perf/sql/experiments/<ID>.sql → perf/env/<ID>.env 중 있는 것)을 붙여
#   "<perf/ 기준 경로>|<conf|sql|env>|<base|id>" 줄로 출력한다.
#   목록은 한 줄에 하나, CR · 앞뒤 공백 · 빈 줄을 무시한다. 거부(stderr, 1): 목록 없음 · 허용 위치 밖 항목 ·
#   항목 파일 없음 · 같은 적용물이 두 번(이중 적용) · conf 가 2개 이상 (PG_CONF 는 하나만 고를 수 있다) ·
#   env 가 2개 이상 (앱 env 는 하나만 — E7-CODE) · env 내용 오류(check_env_apply)
#   호출하는 쪽은 반환값이 0 일 때만 출력을 쓴다 (검사하면서 바로 출력한다)
resolve_applies() {
  local base="$1" id="$2" list="perf/bases/$1.list" line p i kind
  local items=() sources=() confs=() envs=()
  local -A seen=()
  if [ ! -f "$ROOT_DIR/$list" ]; then
    echo "기준 목록 $list 가 없다 — --base $base 를 쓸 수 없다 (빈 파일 = 아무것도 얹지 않은 기준)" >&2
    return 1
  fi
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line//$'\r'/}"
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [ -n "$line" ] || continue
    items+=("$line")
    sources+=(base)
  done <"$ROOT_DIR/$list"
  if [ -f "$ROOT_DIR/perf/pg/$id.conf" ]; then items+=("pg/$id.conf"); sources+=(id); fi
  if [ -f "$ROOT_DIR/perf/sql/experiments/$id.sql" ]; then items+=("sql/experiments/$id.sql"); sources+=(id); fi
  if [ -f "$ROOT_DIR/perf/env/$id.env" ]; then items+=("env/$id.env"); sources+=(id); fi

  for i in "${!items[@]}"; do
    p="${items[$i]}"
    if [[ "$p" =~ $APPLY_CONF_RE ]]; then
      kind=conf
      confs+=("$p")
    elif [[ "$p" =~ $APPLY_SQL_RE ]]; then
      kind=sql
    elif [[ "$p" =~ $APPLY_ENV_RE ]]; then
      kind=env
      envs+=("$p")
    else
      echo "기준 목록 $list 의 항목 '$p' 는 허용 위치 밖이다 (pg/<이름>.conf · sql/experiments/<이름>.sql · env/<이름>.env 만)" >&2
      return 1
    fi
    if [ ! -f "$ROOT_DIR/perf/$p" ]; then
      echo "기준 목록 $list 의 항목 파일 perf/$p 가 없다" >&2
      return 1
    fi
    if [ -n "${seen[$p]:-}" ]; then
      echo "적용물 $p 가 두 번 있다 (이중 적용 — 기준 목록 $list 와 이번 ID $id 의 적용물을 합친 목록)" >&2
      return 1
    fi
    seen[$p]=1
    if [ "$kind" = "env" ]; then
      check_env_apply "$p" || return 1
    fi
    printf '%s|%s|%s\n' "$p" "$kind" "${sources[$i]}"
  done
  if [ "${#confs[@]}" -ge 2 ]; then
    echo "PG 설정(conf)은 하나만 고를 수 있다 — 기준 목록 $list 와 이번 ID $id 를 합쳐 ${#confs[@]}개: ${confs[*]}" >&2
    return 1
  fi
  if [ "${#envs[@]}" -ge 2 ]; then
    echo "앱 환경 적용물(env)은 하나만 고를 수 있다 — 기준 목록 $list 와 이번 ID $id 를 합쳐 ${#envs[@]}개: ${envs[*]}" >&2
    return 1
  fi
}

# watch_status — 감시 경로(WATCH_PATHS)의 git status --porcelain (untracked 는 파일 단위). 깨끗하면 빈 출력
watch_status() {
  git -C "$ROOT_DIR" status --porcelain --untracked-files=all -- "${WATCH_PATHS[@]}" | tr -d '\r'
}

# make_stamp_dir <저장소 기준 상위 디렉터리> — 상위는 만들고(-p), 그 아래 UTC 스탬프(YYYYMMDDTHHMMSSZ) 폴더는
#   -p 없이 만든다 — 이미 있으면 기존 산출물을 덮어쓰지 않도록 stderr 에 알리고 1. 성공하면 저장소 기준 경로를 출력
make_stamp_dir() {
  local parent="$1" stamp
  stamp="$(date -u +%Y%m%dT%H%M%SZ)"
  mkdir -p -- "$ROOT_DIR/$parent" || return 1
  if ! mkdir -- "$ROOT_DIR/$parent/$stamp" 2>/dev/null; then
    echo "결과 폴더 $parent/$stamp 를 만들 수 없다 (이미 있음) — 기존 산출물을 덮어쓰지 않는다. 잠시 뒤 다시 실행한다" >&2
    return 1
  fi
  printf '%s' "$parent/$stamp"
}

# psql_stdin <db> [psql 옵션...] — stdin 의 SQL 을 컨테이너 psql 한 세션으로 실행한다 (ON_ERROR_STOP, psqlrc 무시).
#   결과는 stdout, 오류는 stderr 그대로. 파일 경로를 docker 인자로 넘기지 않는다 (Git Bash 경로 변환 회피)
psql_stdin() {
  local db="$1"
  shift
  (cd "$ROOT_DIR" && docker compose exec -T postgres psql -X -q -v ON_ERROR_STOP=1 -U "$PG_USER" -d "$db" "$@")
}

# apps_db_direct — 두 앱 컨테이너 안에서 /check/db 를 직접 본다 (nginx 라운드로빈에 기대지 않는다).
#   둘 다 "status":"ok" 면 "ok", 아니면 "ng:<앱>=<응답 앞부분> …". wget 출력은 -O - 로 받는다 (wait_apps_listen 참고)
apps_db_direct() {
  local c out bad=""
  for c in "${APP_CONTAINERS[@]}"; do
    out="$(docker exec "$c" wget -q -T 5 -O - http://127.0.0.1:3000/check/db 2>&1 | tr -d '\r\n' | cut -c1-160 || true)"
    case "$out" in
      *'"status":"ok"'*) ;;
      *) bad="$bad ${c#kbo-}=${out:-응답 없음}" ;;
    esac
  done
  if [ -z "$bad" ]; then printf 'ok'; else printf 'ng:%s' "${bad# }"; fi
}

# wait_event 1초 샘플 — 한 줄 SQL (샘플 시각 = 문장 시작 시각, 같은 샘플의 행은 같은 ts)
WAIT_EVENT_HEADER="ts,pid,backend_type,datname,application_name,state,wait_event_type,wait_event,query_id,query"
WAIT_EVENT_SQL="SELECT to_char(statement_timestamp() AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS.MS\"Z\"') AS ts, pid, backend_type, datname, application_name, state, wait_event_type, wait_event, query_id, left(regexp_replace(query, '\\s+', ' ', 'g'), 200) AS query FROM pg_stat_activity WHERE pid <> pg_backend_pid();"
DOCKER_STATS_HEADER="ts,name,cpu_perc,mem_usage,mem_perc,net_io,block_io,pids"

# start_samplers <저장소 기준 회차 디렉터리> — 백그라운드 샘플러 2개를 띄운다 (정지 플래그 파일이 생길 때까지).
#   wait_events.csv : 1초마다 위 SQL 을 psql 한 세션(postgres DB, application_name=SAMPLER_APP)의 stdin 으로 흘린다.
#                     플래그가 생기면 stdin 이 닫혀(EOF) psql 이 끝난다. 결과는 호스트에서 파일로 쓴다
#   docker_stats.csv: docker stats --no-stream 반복, 줄마다 UTC 샘플 시각 (BlockIO 포함)
#   두 루프 모두 샘플 전에 정지 플래그를 본다 (FIX-MIXED-READRATE) — 플래그를 만든 뒤 시작한 샘플은 없다.
#     docker stats 줄의 시각은 플래그를 보기 전에 찍는다 — 플래그 → 회차 끝 시각 순서로 부르면 회차 끝 뒤 시각의 줄이 생기지 않는다.
#     docker stats 호출 도중 플래그가 생기면 그 샘플은 쓰지 않는다 (CPU% 가 호출 뒤 구간 값이라 부하 끝 뒤가 섞인다).
#   샘플러를 띄워 두고(psql 세션 연결까지) 시작 신호(go_samplers)를 기다렸다가 첫 샘플을 한다 —
#     회차 시작 시각 → go_samplers 순서로 부르면 첫 샘플이 그 시각 뒤에 바로 생긴다 (psql 연결 시간이 회차 구간에 들어가지 않는다).
#     시작 신호 없이 정지 플래그가 생기면 샘플 없이(헤더만) 끝난다
#   이전 실행이 남긴 샘플러 세션 정리(kill_sampler_sessions)는 부르는 쪽이 샘플러를 띄우기 전에 한다 — 여기서 띄운 세션까지 끝내지 않게.
#     measure_k6 는 k6 를 띄우기 전에 정리해 두고 k6 를 띄운 바로 뒤에 이 함수를 불러, 샘플러 psql 연결이 k6 VU 초기화 대기와 겹치게 한다
start_samplers() {
  local dir="$ROOT_DIR/$1" flag go ms_log
  SAMPLER_DIR="$(mktemp -d)"
  flag="$SAMPLER_DIR/stop"
  go="$SAMPLER_DIR/go"
  ms_log="$SAMPLER_DIR/docker_stats_ms"
  printf '%s\n' "$WAIT_EVENT_HEADER" >"$dir/wait_events.csv"
  printf '%s\n' "$DOCKER_STATS_HEADER" >"$dir/docker_stats.csv"
  (
    await_go "$go" "$flag"
    while :; do
      [ ! -e "$flag" ] || break
      printf '%s\n' "$WAIT_EVENT_SQL"
      sleep 1
    done
  ) | psql_stdin "dbname=postgres application_name=$SAMPLER_APP" -t --csv \
    | tr -d '\r' | sed '/^$/d' >>"$dir/wait_events.csv" &
  SAMPLER_PIDS+=("$!")
  # docker stats --no-stream 은 한 번에 1~2초 걸린다 — 사이에 1초를 쉬어 측정 중 docker CLI 를 쉬지 않고 띄우지 않는다
  #   1회 소요(ms)는 ms_log 에 줄마다 남긴다 — stop_samplers 가 DOCKER_STATS_MS_JSON 으로 모은다.
  #   소요는 $EPOCHREALTIME(bash 5, µs — 소수점을 빼서 정수로)로 잰다 — date 를 띄우지 않는다
  #   CPU% 는 호출 시각(ts) 뒤 약 1초 구간의 값이다 — 호출 도중 정지 플래그가 생기면(부하가 그 사이에 끝나면) 그 샘플은
  #   부하 끝 뒤 구간이 섞이므로 쓰지 않고 멈춘다 (시각 비교가 아니라 플래그로 가린다 — FIX-MIXED-READRATE)
  (
    await_go "$go" "$flag"
    while :; do
      ts="$(now_iso)"
      [ ! -e "$flag" ] || break
      t0="${EPOCHREALTIME/[.,]/}"
      rows="$(docker stats --no-stream \
        --format '{{.Name}},{{.CPUPerc}},{{.MemUsage}},{{.MemPerc}},{{.NetIO}},{{.BlockIO}},{{.PIDs}}' \
        "${STATS_CONTAINERS[@]}" 2>/dev/null | tr -d '\r' | awk -v ts="$ts" 'NF { print ts "," $0 }' || true)"
      echo "$(( (${EPOCHREALTIME/[.,]/} - t0) / 1000 ))" >>"$ms_log"
      [ ! -e "$flag" ] || break
      [ -z "$rows" ] || printf '%s\n' "$rows"
      sleep 1
    done
  ) >>"$dir/docker_stats.csv" &
  SAMPLER_PIDS+=("$!")
}

# await_go <시작 신호 파일> <정지 플래그 파일> — 둘 중 하나가 생길 때까지 기다린다 (start_samplers 의 두 루프가 첫 샘플 전에 부른다)
await_go() {
  until [ -e "$1" ] || [ -e "$2" ]; do sleep 0.05; done
}

# go_samplers — 띄워 둔 샘플러에 시작 신호를 준다 (회차 시작 시각 뒤에 부른다). 샘플러가 없으면 아무것도 하지 않는다
go_samplers() {
  [ -n "$SAMPLER_DIR" ] || return 0
  : >"$SAMPLER_DIR/go"
}

# signal_samplers — 정지 플래그만 만든다 (기다리지 않는다). 샘플러는 다음 샘플 전에 멈춘다.
#   회차 끝 시각보다 먼저 부른다 — 그 뒤 시각으로 찍힌 docker stats 줄이 없다 (start_samplers 참고). 샘플러가 없으면 아무것도 하지 않는다
signal_samplers() {
  [ -n "$SAMPLER_DIR" ] || return 0
  : >"$SAMPLER_DIR/stop"
}

# stop_samplers — 플래그를 만들고 샘플러가 끝나기를 기다린다 (최대 30초, 넘으면 kill).
#   남은 샘플러 세션은 서버 쪽에서 끝낸다. 샘플러가 없으면 아무것도 하지 않는다 (여러 번 불러도 된다)
#   docker stats 1회 소요를 DOCKER_STATS_MS_JSON 에 남긴다 — {"avg", "max", "count"} (ms), 기록이 없으면 null
stop_samplers() {
  local p deadline ms_log
  [ -n "$SAMPLER_DIR" ] || return 0
  ms_log="$SAMPLER_DIR/docker_stats_ms"
  signal_samplers
  deadline=$((SECONDS + 30))
  for p in ${SAMPLER_PIDS[@]+"${SAMPLER_PIDS[@]}"}; do
    while kill -0 "$p" 2>/dev/null && [ "$SECONDS" -lt "$deadline" ]; do sleep 0.2; done
    kill "$p" 2>/dev/null || true
    wait "$p" 2>/dev/null || true
  done
  SAMPLER_PIDS=()
  kill_sampler_sessions
  DOCKER_STATS_MS_JSON="null"
  if [ -s "$ms_log" ]; then
    DOCKER_STATS_MS_JSON="$(awk '$1 ~ /^[0-9]+$/ { n++; s += $1; if ($1 > m) m = $1 }
      END { if (n) printf "{\"avg\": %.1f, \"max\": %d, \"count\": %d}", s / n, m, n; else printf "null" }' "$ms_log")"
  fi
  rm -rf -- "$SAMPLER_DIR"
  SAMPLER_DIR=""
}

# kill_sampler_sessions — application_name=SAMPLER_APP 인 세션을 서버 쪽에서 끝낸다 (판정 없음)
kill_sampler_sessions() {
  psql_q postgres "SELECT COUNT(pg_terminate_backend(pid)) FROM pg_stat_activity WHERE application_name = '$SAMPLER_APP'" >/dev/null
}

# ms_iso <epoch 밀리초> — UTC ISO 8601 (밀리초) — manifest · docker_stats.csv 의 시각 형식 (형식은 여기 한 곳)
ms_iso() {
  local frac
  printf -v frac '%03d' $(( $1 % 1000 ))
  date -u -d "@$(( $1 / 1000 )).$frac" +%Y-%m-%dT%H:%M:%S.%3NZ
}

# now_iso — 지금 UTC 시각 (ms_iso 형식). 밀리초는 now_ms 와 같은 식 — 서브셸을 띄우지 않으려고 여기서 직접 계산한다
now_iso() {
  local us="${EPOCHREALTIME/[.,]/}"
  ms_iso "$(( us / 1000 ))"
}

# now_ms — 지금 epoch 밀리초 (경과 시간 계산용). $EPOCHREALTIME(bash 5, µs — 소수점을 빼 정수로)에서 — date 를 띄우지 않는다
now_ms() {
  local us="${EPOCHREALTIME/[.,]/}"
  echo "$(( us / 1000 ))"
}

# ms_to_s <밀리초> — 초 (소수 3자리 문자열, 예 1234 → 1.234)
ms_to_s() { awk -v ms="$1" 'BEGIN { printf "%.3f", ms / 1000 }'; }

# json_str <문자열> — JSON 문자열 리터럴 (\ " 줄바꿈 · CR · 탭 이스케이프, 그 밖의 제어 문자 제거)
json_str() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\t'/\\t}"
  s="${s//[$'\001'-$'\037']/}"
  printf '"%s"' "$s"
}

# json_str_or_null <문자열> — 비어 있으면 null, 아니면 json_str
json_str_or_null() {
  if [ -n "$1" ]; then json_str "$1"; else printf 'null'; fi
}

# json_lines — stdin 의 줄(CR 제거, 빈 줄 제외)을 JSON 문자열 배열로
json_lines() {
  local line out="" sep=""
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line//$'\r'/}"
    [ -n "$line" ] || continue
    out="$out$sep$(json_str "$line")"
    sep=","
  done
  printf '[%s]' "$out"
}

# json_inner_or <JSON 객체> <대체> — 객체 텍스트의 바깥 { } 를 벗긴 키 목록을 출력한다 (다른 객체에 키를 이어 붙일 때).
#   객체가 빈 문자열이면(조회 실패 등) <대체>(보통 같은 키를 null 로 둔 목록)를 그대로 출력한다
json_inner_or() {
  local s="$1"
  if [ -z "$s" ]; then
    printf '%s' "$2"
    return 0
  fi
  s="${s#\{}"
  printf '%s' "${s%\}}"
}

# ──────────────────────────────────────────────
# 혼합 측정 (PREP-5) — perf/scripts/run_experiment.sh 가 쓴다
# ──────────────────────────────────────────────

# k6 요약 JSON(JSON.stringify(…, null, 2) 형식 — 최상위 키는 2칸, 블록 안 키는 4칸 들여쓰기)의 최상위 객체 블록 찾기 —
#   k6_block_of · k6_value_of 가 앞에 붙여 쓰는 awk 규칙 (awk 변수 blk = 블록 이름).
#   CR 을 지우고, 2칸 `"<blk>": {` 줄을 만나면 inside=1 (그 줄은 건너뛴다), 블록 안에서 2칸 `}` 줄을 만나면 closed=1 로 끝낸다.
#   여는 줄이 `{}` 로 끝나는 빈 블록이면 값이 없다 — 바로 끝낸다 (다음 블록으로 넘어가 그 키를 읽지 않는다)
K6_BLOCK_AWK='
  { sub(/\r$/, "") }
  !inside && index($0, "  \"" blk "\": {") == 1 {
    if ($0 ~ /\{ *\} *,? *$/) exit
    inside = 1
    next
  }
  inside && /^  \}/ { closed = 1; exit }
'

# k6_block_of <요약 경로> <블록 이름> — k6 요약 JSON 의 최상위 객체 블록을 JSON 텍스트로 출력한다
#   (안쪽 줄은 2칸 더 들여쓴다 — manifest 에 그대로 붙인다). 파일 · 블록이 없거나, 닫히지 않았거나, 빈 블록이면 빈 출력 · 0
k6_block_of() {
  [ -f "$1" ] || return 0
  awk -v blk="$2" "$K6_BLOCK_AWK"'
    inside { buf = buf "\n  " $0 }
    END { if (closed) print "{" buf "\n  }" }
  ' "$1"
}

# k6_value_of <요약 경로> <블록 이름 | -> <키> — k6 요약 JSON 에서 숫자 하나를 출력한다. 블록 이름이 '-' 면 최상위 <키>.
#   파일 · 블록 · 키가 없거나, 빈 블록이거나, 값이 숫자가 아니면(null 등) 빈 출력 · 0
k6_value_of() {
  [ -f "$1" ] || return 0
  awk -v blk="$2" -v key="$3" "$K6_BLOCK_AWK"'
    function emit(line,   v) {
      v = line
      sub(/^ *"[^"]*": */, "", v)
      sub(/ *,? *$/, "", v)
      if (v ~ /^-?[0-9]+(\.[0-9]+)?([eE][-+]?[0-9]+)?$/) print v
      exit
    }
    blk == "-" && index($0, "  \"" key "\":") == 1 { emit($0) }
    inside && index($0, "    \"" key "\":") == 1 { emit($0) }
  ' "$1"
}

# k6_rate_of <요약 경로> <지표 이름> — k6 요약 JSON 에서 <지표 이름> 블록의 rate 를 출력한다.
#   파일 · 블록 · 숫자가 없으면 빈 출력 · 0 (ranking.js · mixed_1561.js 요약 형식 공용)
k6_rate_of() {
  k6_value_of "$1" "$2" rate
}

# lock_wait_summary <wait_events.csv> — stdout 에 JSON 한 줄:
#   {"samples": <서로 다른 ts 수>, "lock_sessions": <wait_event_type = 'Lock' 행 수(세션 · 초)>, "by_event": {<wait_event>: <행 수>}}
#   열은 헤더 이름(ts · wait_event_type · wait_event)으로 찾는다. CSV 따옴표(따옴표 안 쉼표 · "" 이스케이프)를 존중한다.
#   by_event 는 처음 나온 순서. 파일이 없으면 stderr 에 알리고 1
lock_wait_summary() {
  if [ ! -f "$1" ]; then
    echo "lock_wait_summary: 파일이 없다 — $1" >&2
    return 1
  fi
  awk '
    # csv <줄> — f[1..n] 에 칸을 채우고 n 을 돌려준다 (따옴표 안 쉼표 · "" 이스케이프)
    function csv(line,   n, i, c, q, cur) {
      n = 0
      if (index(line, "\"") == 0) { n = split(line, f, ","); return n }
      cur = ""; q = 0
      for (i = 1; i <= length(line); i++) {
        c = substr(line, i, 1)
        if (q) {
          if (c == "\"") {
            if (substr(line, i + 1, 1) == "\"") { cur = cur "\""; i++ } else q = 0
          } else cur = cur c
        } else if (c == "\"") q = 1
        else if (c == ",") { f[++n] = cur; cur = "" }
        else cur = cur c
      }
      f[++n] = cur
      return n
    }
    function jstr(s) { gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s); return "\"" s "\"" }
    { sub(/\r$/, "") }
    NR == 1 {
      csv($0)
      for (i in f) col[f[i]] = i
      if (!("ts" in col) || !("wait_event_type" in col) || !("wait_event" in col)) {
        print "lock_wait_summary: 헤더에 ts · wait_event_type · wait_event 열이 없다" > "/dev/stderr"
        bad = 1; exit 1
      }
      next
    }
    $0 == "" { next }
    {
      delete f
      csv($0)
      ts = f[col["ts"]]
      if (!(ts in seen)) { seen[ts] = 1; samples++ }
      if (f[col["wait_event_type"]] == "Lock") {
        locks++
        ev = f[col["wait_event"]]
        if (!(ev in by)) order[++nev] = ev
        by[ev]++
      }
    }
    END {
      if (bad) exit 1
      out = ""
      for (i = 1; i <= nev; i++) out = out (i > 1 ? ", " : "") jstr(order[i]) ": " by[order[i]]
      printf "{\"samples\": %d, \"lock_sessions\": %d, \"by_event\": {%s}}\n", samples, locks, out
    }
  ' "$1"
}

# foreign_containers — stdin 의 컨테이너 이름(줄마다, CR · 앞뒤 공백 · 빈 줄 무시) 중 kbo- 로 시작하지 않는 것을 줄마다 출력한다.
#   없으면 빈 출력 · 0
foreign_containers() {
  tr -d '\r' | awk '{ sub(/^[ \t]+/, ""); sub(/[ \t]+$/, "") } $0 != "" && index($0, "kbo-") != 1'
}

# card_state <저장소 루트> <ID> — perf/results/<ID>/card.md 의 상태를 출력한다:
#   missing(파일 없음) | untracked(git 이 추적하지 않음 — ignore 포함) | modified(작업 트리 · index 에 커밋 안 된 변경) | clean
card_state() {
  local root="$1" path="perf/results/$2/card.md"
  if [ ! -f "$root/$path" ]; then
    echo missing
  elif ! git -C "$root" ls-files --error-unmatch -- "$path" >/dev/null 2>&1; then
    echo untracked
  elif [ -n "$(git -C "$root" status --porcelain -- "$path" | tr -d '\r')" ]; then
    echo modified
  else
    echo clean
  fi
}

# refresh_nginx — 두 앱이 listen 할 때까지 기다린 뒤(wait_apps_listen) override 구성으로 nginx 를 재시작한다 (compose_do).
#   실패면 0 이 아닌 값 — 실패 문구는 호출하는 쪽이 낸다.
#   앱 컨테이너가 다시 만들어지거나 다시 시작해 IP 가 바뀌면 nginx 고정 upstream(nginx/nginx.conf, resolver 없음 —
#   시작 때 한 번만 이름을 푼다)이 옛 IP 로 502 를 낸다. 앱을 시작 · 재생성한 뒤에 부른다
refresh_nginx() {
  wait_apps_listen
  echo "[nginx] 재시작 (앱 IP 갱신)"
  compose_do restart nginx
}

# ──────────────────────────────────────────────
# k6 버전 고정 (FIX-MIXED-CALIB) — perf/scripts/run_experiment.sh 가 쓴다
# ──────────────────────────────────────────────

# k6_version_ok <k6 version 첫 줄> — 그 줄의 버전이 K6_VERSION_PIN 과 정확히 같으면 0, 아니면 1. 출력 없음.
#   (예: `k6 v<버전> (… linux/amd64)` · `k6.exe v<버전> (… windows/amd64)` + CR)
#   버전 = 줄에서 처음 나오는 `v<숫자>…` 토큰의 v 뒤 (공백 전까지). 줄 끝 CR 은 지운다. 토큰이 없으면(빈 줄 · 오류 메시지) 1
k6_version_ok() {
  local line="${1%$'\r'}"
  [[ "$line" =~ (^|[[:space:]])v([0-9][^[:space:]]*) ]] || return 1
  [ "${BASH_REMATCH[2]}" = "$K6_VERSION_PIN" ]
}
