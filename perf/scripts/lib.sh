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
#   ensure_snapshot                  (미구현) 1학기 스냅샷 확보
#   reset_from_template              (미구현) kbo_db 를 템플릿에서 재생성
#   build_template_db                (미구현) 시드로 템플릿 DB 생성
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

# 측정 DB — 앱(.env DB_NAME)이 붙는 DB. 리셋 대상
MEASURE_DB="kbo_db"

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
# 스냅샷 · 리셋 · 빌드 (미구현 — PREP-3 GREEN)
# ──────────────────────────────────────────────

# ensure_snapshot — SNAPSHOT_DB 가 없으면 MEASURE_DB 의 연결을 정리하고 그것을 TEMPLATE 로 복제한다.
#                   있으면 건너뛴다
ensure_snapshot() {
  echo "ensure_snapshot 미구현" >&2
  return 1
}

# reset_from_template — MEASURE_DB 연결을 정리하고 TEMPLATE_DB 로부터 다시 만든 뒤
#                       app-1 · app-2 를 재시작해 /check/db 를 확인한다
reset_from_template() {
  echo "reset_from_template 미구현" >&2
  return 1
}

# build_template_db — SNAPSHOT_DB 를 복제해 perf/sql/seed_perf.sql 로 시드하고 TEMPLATE_DB 로 지정한다.
#                     TEMPLATE_DB 가 이미 있으면 덮어쓰지 않고 실패한다
build_template_db() {
  echo "build_template_db 미구현" >&2
  return 1
}
