#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-3 — perf 스크립트 · 인수 검사 공용 함수 (source 전용)
#
# 사용법:  source "<저장소>/perf/scripts/lib.sh"
#          (호출하는 스크립트가 set -euo pipefail 을 건다 — 이 파일은 셸 옵션을 바꾸지 않는다)
# 사용처:  PREP-3 의 새 스크립트(build_template.sh · reset_db.sh)와 새 인수 검사(perf/checks/prep3_*.sh)만.
#          이미 수용된 perf/checks/prep0~2_*.sh 는 이 파일을 쓰지 않는다 (PREP-3 오케스트레이션 결정).
# 환경변수 (기본값):
#   PG_USER=kbo_user                컨테이너 안 psql 사용자
#   APP_URL=http://localhost        nginx 주소 (/check/db)
#   APP_WAIT=60                     wait_apps 가 기다리는 최대 시간(초)
#   TEMPLATE_DB=kbo_perf_template   리셋 원본 템플릿 DB
#   SNAPSHOT_DB=kbo_s1_snapshot     1학기 kbo_db 복제본
# 호출자가 정하는 변수:
#   WORK_DIR   run_compose_sh · rc_of · err_of 가 <이름>.rc / <이름>.err 를 두는 임시 디렉터리
#
# 함수:
#   pass / fail / FAILED_ROWS        인수 검사 행 판정 출력
#   psql_q <db> <sql>                컨테이너 안 psql — 결과만, 실패하면 "ERR:<메시지>"
#   db_exists <name>                 pg_database 에 있으면 1, 없으면 0
#   run_compose_sh / rc_of / err_of  compose.sh 실행 (자원 제한 · PG_CONF 환경변수 정리)
#   wait_apps / check_db_6           두 앱 인스턴스의 /check/db 대기 · 6회 확인
#   require_no_lock                  측정 lock 이 있으면 exit 2
#   psql_do <db> <sql>               psql_q + 실패 시 stderr · 반환 1
#   stop_apps / start_apps / verify_apps   app-1 · app-2 정지 · 시작 · /check/db 확인 (override 구성)
#   wait_apps_listen                 nginx 를 거치기 전에 두 앱 컨테이너가 listen 할 때까지 대기
#   restart_stopped_apps             실패 정리 — 이 실행이 멈춘 앱을 다시 띄운다 (판정 없음)
#   ensure_snapshot                  1학기 스냅샷 확보 (없을 때만 kbo_db 복제)
#   reset_from_template              kbo_db 를 템플릿에서 재생성 (시드 실행 없음)
#   expand_seed / print_fingerprints seed_perf.sql include 펼침 · 템플릿 지문 출력
#   build_template_db                시드로 템플릿 DB 생성 (이미 있으면 거부)
#   drop_unfinished_template         빌드 실패 시 이번 빌드가 만든 미완성 템플릿만 정리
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

# compose.sh 호출 전에 지우는 환경변수 (PG_CONF + 자원 제한 6개)
CLEAR_VARS=(PG_CONF PG_CPUS PG_MEM APP_CPUS APP_MEM REDIS_CPUS REDIS_MEM)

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
# compose.sh 실행 — 출처: perf/checks/prep2_pg_runtime.sh
# ──────────────────────────────────────────────

# run_compose_sh <이름> [env 할당...] -- <compose.sh 인자...>
#   CLEAR_VARS 를 지운 뒤 할당한 값만 넣어 `bash perf/scripts/compose.sh …` 를 실행한다.
#   stdout+stderr → $WORK_DIR/<이름>.err, 종료 코드 → <이름>.rc (이 함수는 실패를 돌려주지 않는다)
run_compose_sh() {
  local name="$1"; shift
  local assigns=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do assigns+=("$1"); shift; done
  shift
  local unset_args=()
  local v
  for v in "${CLEAR_VARS[@]}"; do unset_args+=("-u" "$v"); done
  local rc=0
  (cd "$ROOT_DIR" && env "${unset_args[@]}" ${assigns[@]+"${assigns[@]}"} bash "$COMPOSE_SH" "$@") \
    >"${WORK_DIR:?WORK_DIR 가 정해지지 않았다}/$name.err" 2>&1 || rc=$?
  echo "$rc" >"$WORK_DIR/$name.rc"
}

# rc_of <이름> — run_compose_sh 의 종료 코드
rc_of() { cat "${WORK_DIR:?WORK_DIR 가 정해지지 않았다}/$1.rc"; }

# err_of <이름> — run_compose_sh 출력의 마지막 5줄 (한 줄, 240자)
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

# compose_app <하위 명령> — override 구성으로 app-1 · app-2 에 stop / start 를 실행한다 (출력은 stderr)
compose_app() {
  (cd "$ROOT_DIR" && bash "$COMPOSE_SH" "$1" app-1 app-2) >&2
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

# start_apps — app-1 · app-2 를 시작하고 /check/db 로 두 인스턴스가 ok 인지 확인한다
start_apps() {
  echo "[앱] app-1 · app-2 시작"
  if ! compose_app start; then
    echo "app-1 · app-2 시작 실패" >&2
    return 1
  fi
  APPS_STOPPED=0
  wait_apps_listen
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

# restart_stopped_apps — 실패로 끝날 때 이 실행이 멈춘 app-1 · app-2 를 다시 띄운다 (스크립트 trap 용, 판정 없음)
restart_stopped_apps() {
  if [ "$APPS_STOPPED" != "1" ]; then
    return 0
  fi
  echo "[정리] 실패 — app-1 · app-2 를 다시 시작한다" >&2
  compose_app start || true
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
