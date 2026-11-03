#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-1 사이클 1 인수 검사 — 테스트 공통 준비 preload (명세표 행 P1, P4)
#
# 사용법:  bash perf/checks/prep1_test_preload.sh
# 전제:    docker compose 의 postgres 가 떠 있다. perf/.experiment.lock 이 없다.
#          pg_database 에 PROBE_DB 가 없다.
# 환경변수 (기본값):
#   PREP1_TEST_TIMEOUT=120   node --test 1회 제한 시간(초) — 넘으면 "timeout"
#   PG_USER=kbo_user         컨테이너 안 psql 사용자
#   PROBE_DB=kbo_guard_probe P4 가드 시험용 DB 이름 (kbo_db 로 시험하지 않는다)
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 주의: DB 를 만들거나 지우지 않는다 (pg_database 조회만).
#       P2 · P3 · P5 는 perf/checks/prep0_test_infra.sh 와 npm test 가 판정한다.
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
SERVER_DIR="$ROOT_DIR/server"
TEST_DIR="$SERVER_DIR/test"
LOCK_FILE="$ROOT_DIR/perf/.experiment.lock"

PREP1_TEST_TIMEOUT="${PREP1_TEST_TIMEOUT:-120}"
PG_USER="${PG_USER:-kbo_user}"
PROBE_DB="${PROBE_DB:-kbo_guard_probe}"

# P4 직접 실행 형식 (server/ 기준 상대 경로 — setup.js · run.js 머리말과 같은 형식)
SETUP_REL="./test/helpers/setup.js"
PROBE_TEST_REL="test/health.test.js"

# ──────────────────────────────────────────────
# 정리 (trap)
# ──────────────────────────────────────────────
WORK_DIR="$(mktemp -d)"

cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# ──────────────────────────────────────────────
# 공용 함수
# ──────────────────────────────────────────────
FAILED_ROWS=()

pass() { echo "[행 $1] 통과 — $2"; }
fail() {
  echo "[행 $1] 실패 — $2"
  echo "        기대: $3"
  echo "        실제: $4"
  FAILED_ROWS+=("$1")
}

# psql_q <db> <sql> — 컨테이너 안 psql, 결과만 (공백 제거)
psql_q() {
  (cd "$ROOT_DIR" && docker compose exec -T postgres \
    psql -v ON_ERROR_STOP=1 -U "$PG_USER" -d "$1" -tAc "$2") | tr -d '[:space:]'
}

# db_exists <name> — pg_database 에 있으면 1, 없으면 0
db_exists() {
  psql_q postgres "SELECT COUNT(*) FROM pg_database WHERE datname = '$1'"
}

# ──────────────────────────────────────────────
# 전제
# ──────────────────────────────────────────────
if [ -e "$LOCK_FILE" ]; then
  echo "[전제] 측정 lock 이 있습니다 ($LOCK_FILE) — 측정 중에는 검사하지 않는다" >&2
  exit 2
fi

RUNNING="$(cd "$ROOT_DIR" && docker compose ps --status running --services 2>/dev/null || true)"
if ! printf '%s\n' "$RUNNING" | grep -qx "postgres"; then
  echo "[전제] compose 서비스 'postgres' 가 실행 중이 아닙니다 (docker compose up -d postgres redis)" >&2
  exit 2
fi

if [ "$(db_exists "$PROBE_DB")" != "0" ]; then
  echo "[전제] pg_database 에 $PROBE_DB 가 이미 있습니다 — P4 를 판정할 수 없다" >&2
  exit 2
fi

# ──────────────────────────────────────────────
# 행 P1: 테스트 파일은 공통 준비를 직접 호출하지 않는다
# ──────────────────────────────────────────────
HITS_P1="$(grep -rnE 'prepareTestEnv\(|closeConnections' --include='*.test.js' "$TEST_DIR" || true)"
if [ -z "$HITS_P1" ]; then
  pass P1 "server/test/**/*.test.js 에 prepareTestEnv( · closeConnections 0건"
else
  fail P1 "테스트 파일의 공통 준비 직접 호출" \
    "prepareTestEnv( · closeConnections 0건" \
    "$(printf '%s\n' "$HITS_P1" | wc -l | tr -d '[:space:]')건"
  printf '%s\n' "$HITS_P1" | sed "s#^$ROOT_DIR/##; s/^/        | /"
fi

# ──────────────────────────────────────────────
# 행 P4: preload 만으로 DB_NAME 가드가 DB 접속 전에 막는다
# ──────────────────────────────────────────────
OUT_P4="$WORK_DIR/p4.log"
RC_P4=0
(cd "$SERVER_DIR" && env DB_NAME="$PROBE_DB" timeout "$PREP1_TEST_TIMEOUT" \
  node --require "$SETUP_REL" --test "$PROBE_TEST_REL") >"$OUT_P4" 2>&1 || RC_P4=$?

# 통과 테스트 수 — spec(ℹ pass N) · TAP(# pass N) 요약 줄을 모두 더한다
# (요약이 여러 번 나와도 하나라도 통과가 있으면 잡는다). 요약이 없으면(러너가 시작 전 중단) 0
PASS_P4="$(grep -E '^(ℹ|#) pass [0-9]+' "$OUT_P4" | grep -oE '[0-9]+$' | awk '{ s += $1 } END { print s + 0 }' || true)"
PASS_P4="${PASS_P4:-0}"
GUARD_MSG_P4="$(grep -qF "DB_NAME=$PROBE_DB" "$OUT_P4" && echo 있음 || echo 없음)"
EXISTS_P4="$(db_exists "$PROBE_DB")"

if [ "$RC_P4" != "0" ] && [ "$RC_P4" != "124" ] && [ "$GUARD_MSG_P4" = "있음" ] \
  && [ "$PASS_P4" = "0" ] && [ "$EXISTS_P4" = "0" ]; then
  pass P4 "DB_NAME=$PROBE_DB 직접 실행에서 exit=$RC_P4 · 가드 메시지 출력 · 통과 0 · $PROBE_DB 미생성"
else
  [ "$RC_P4" = "124" ] && echo "timeout"
  fail P4 "preload DB_NAME 가드" \
    "exit≠0(timeout 아님) · 출력에 'DB_NAME=$PROBE_DB' · 통과 테스트 0 · pg_database 에 $PROBE_DB 없음(0)" \
    "exit=$RC_P4 · 가드 메시지 $GUARD_MSG_P4 · 통과 $PASS_P4 · $PROBE_DB 존재=$EXISTS_P4"
  sed 's/^/        | /' "$OUT_P4" | tail -20
fi

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "PREP-1 test preload: 전 행 통과 (P1, P4)"
  exit 0
fi
echo "PREP-1 test preload: 실패 행 ${FAILED_ROWS[*]}"
exit 1
