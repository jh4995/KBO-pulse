#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-0 인수 검사 — server 테스트 기반 (명세표 행 9–15, 17, 18)
#
# 사용법:  bash perf/checks/prep0_test_infra.sh
# 전제:    docker compose 의 postgres · redis 가 떠 있다. perf/.experiment.lock 이 없다.
#          kbo_db 에 부하 · 앱 쓰기가 없다 (행 12 비교 기준).
# 환경변수 (기본값):
#   PREP0_TEST_TIMEOUT=120   npm test 1회 제한 시간(초) — 넘으면 "timeout" (행 11)
#   PG_USER=kbo_user         컨테이너 안 psql 사용자
#   MEASURE_DB=kbo_db        행 12 에서 votes 행 수를 비교할 측정 DB
#   PROBE_DB=kbo_guard_probe 행 13 가드 시험용 DB 이름 (kbo_db 로 시험하지 않는다)
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 주의: kbo_test 를 DROP 한다 (테스트 전용 DB). kbo_db 는 SELECT 만 한다.
#       행 18 은 perf/.experiment.lock 을 임시로 만들고 trap 으로 반드시 지운다.
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
SERVER_DIR="$ROOT_DIR/server"
LOCK_FILE="$ROOT_DIR/perf/.experiment.lock"

PREP0_TEST_TIMEOUT="${PREP0_TEST_TIMEOUT:-120}"
PG_USER="${PG_USER:-kbo_user}"
MEASURE_DB="${MEASURE_DB:-kbo_db}"
PROBE_DB="${PROBE_DB:-kbo_guard_probe}"
TEST_DB="kbo_test"

# 명세표 행 1 · 7 의 테스트 이름 (행 10)
NAME_ROW1="헬스체크가 200 과 status ok 를 돌려준다"
NAME_ROW7="픽스처 헬퍼가 투표에 필요한 최소 행을 넣는다"

# ──────────────────────────────────────────────
# 정리 (trap) — 이 스크립트가 만든 lock 만 지운다
# ──────────────────────────────────────────────
WORK_DIR="$(mktemp -d)"
CREATED_LOCK=0

cleanup() {
  if [ "$CREATED_LOCK" = "1" ]; then
    rm -f "$LOCK_FILE"
  fi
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

# run_npm_test <출력파일> [env 할당...] — 제한 시간 안에 npm test, 종료 코드를 echo
run_npm_test() {
  local out="$1"; shift
  local rc=0
  (cd "$SERVER_DIR" && env "$@" timeout "$PREP0_TEST_TIMEOUT" npm test) >"$out" 2>&1 || rc=$?
  echo "$rc"
}

# ──────────────────────────────────────────────
# 전제
# ──────────────────────────────────────────────
if [ -e "$LOCK_FILE" ]; then
  echo "[전제] 측정 lock 이 있습니다 ($LOCK_FILE) — 측정 중에는 검사하지 않는다" >&2
  exit 2
fi

RUNNING="$(cd "$ROOT_DIR" && docker compose ps --status running --services 2>/dev/null || true)"
for svc in postgres redis; do
  if ! printf '%s\n' "$RUNNING" | grep -qx "$svc"; then
    echo "[전제] compose 서비스 '$svc' 가 실행 중이 아닙니다 (docker compose up -d postgres redis)" >&2
    exit 2
  fi
done

if [ "$(db_exists "$PROBE_DB")" != "0" ]; then
  echo "[전제] pg_database 에 $PROBE_DB 가 이미 있습니다 — 행 13 을 판정할 수 없다" >&2
  exit 2
fi

# 행 12 기준값 — 모든 npm test 실행 전에 잰다
N0="$(psql_q "$MEASURE_DB" "SELECT COUNT(*) FROM votes")"
echo "[준비] $MEASURE_DB votes 행 수 N0=$N0"

# ──────────────────────────────────────────────
# 행 18: 측정 lock 이 있으면 DB 접속 전에 중단한다
# ──────────────────────────────────────────────
psql_q postgres "DROP DATABASE IF EXISTS $TEST_DB WITH (FORCE)" >/dev/null
CREATED_LOCK=1
: >"$LOCK_FILE"
OUT18="$WORK_DIR/row18.log"
RC18="$(run_npm_test "$OUT18")"
rm -f "$LOCK_FILE"
CREATED_LOCK=0
EXISTS18="$(db_exists "$TEST_DB")"
if [ "$RC18" != "0" ] && [ "$RC18" != "124" ] && grep -qF ".experiment.lock" "$OUT18" && [ "$EXISTS18" = "0" ]; then
  pass 18 "lock 존재 시 exit=$RC18 · lock 메시지 출력 · $TEST_DB 미생성"
else
  fail 18 "측정 lock 가드" \
    "exit≠0(timeout 아님) · 출력에 '.experiment.lock' · pg_database 에 $TEST_DB 없음(0)" \
    "exit=$RC18 · lock 메시지 $(grep -qF '.experiment.lock' "$OUT18" && echo 있음 || echo 없음) · $TEST_DB 존재=$EXISTS18"
  sed 's/^/        | /' "$OUT18" | tail -20
fi

# ──────────────────────────────────────────────
# 행 13: DB_NAME 이 kbo_test 가 아니면 DB 접속 전에 중단한다
# - 행 18 이 kbo_test 를 지운 직후라, 가드가 재생성보다 뒤에 있으면 kbo_test 가 생겨서 잡힌다
# ──────────────────────────────────────────────
OUT13="$WORK_DIR/row13.log"
RC13="$(run_npm_test "$OUT13" "DB_NAME=$PROBE_DB")"
EXISTS13="$(db_exists "$PROBE_DB")"
EXISTS13_TEST="$(db_exists "$TEST_DB")"
if [ "$RC13" != "0" ] && [ "$RC13" != "124" ] && grep -qF "DB_NAME=$PROBE_DB" "$OUT13" && [ "$EXISTS13" = "0" ] && [ "$EXISTS13_TEST" = "0" ]; then
  pass 13 "DB_NAME=$PROBE_DB 에서 exit=$RC13 · 가드 메시지 출력 · $PROBE_DB · $TEST_DB 미생성"
else
  fail 13 "DB_NAME 가드" \
    "exit≠0(timeout 아님) · 출력에 'DB_NAME=$PROBE_DB' · pg_database 에 $PROBE_DB 없음(0) · $TEST_DB 없음(0)" \
    "exit=$RC13 · 가드 메시지 $(grep -qF "DB_NAME=$PROBE_DB" "$OUT13" && echo 있음 || echo 없음) · $PROBE_DB 존재=$EXISTS13 · $TEST_DB 존재=$EXISTS13_TEST"
  sed 's/^/        | /' "$OUT13" | tail -20
fi

# ──────────────────────────────────────────────
# 기본 실행 1회 — 행 9 · 10 · 11 · 17 이 이 출력으로 판정한다
# ──────────────────────────────────────────────
OUT9="$WORK_DIR/row9.log"
RC9="$(run_npm_test "$OUT9")"

# 행 11: npm test 는 끝나면 스스로 종료한다
if [ "$RC9" = "124" ]; then
  echo "timeout"
  fail 11 "npm test 자기 종료" "${PREP0_TEST_TIMEOUT}초 안에 종료" "timeout (${PREP0_TEST_TIMEOUT}초 초과, exit=124)"
else
  pass 11 "${PREP0_TEST_TIMEOUT}초 안에 종료 (exit=$RC9)"
fi

# 행 9: npm test 가 초록이다
if [ "$RC9" = "0" ]; then
  pass 9 "npm test exit=0"
else
  fail 9 "npm test 초록" "exit=0" "exit=$RC9"
  grep -E '^ℹ (tests|pass|fail)' "$OUT9" | sed 's/^/        | /' || true
fi

# 행 10: test/ 하위 디렉터리의 *.test.js 도 실행된다
MISSING10=()
grep -qF "$NAME_ROW1" "$OUT9" || MISSING10+=("행1(test/)")
grep -qF "$NAME_ROW7" "$OUT9" || MISSING10+=("행7(test/db/)")
if [ "${#MISSING10[@]}" = "0" ]; then
  pass 10 "test/ · test/db/ 의 테스트 이름이 모두 출력됨"
else
  fail 10 "하위 디렉터리 수집" \
    "출력에 '$NAME_ROW1' · '$NAME_ROW7'" \
    "없음: ${MISSING10[*]}"
fi

# 행 17: test/helpers/ 파일은 테스트로 실행되지 않는다
# spec 리포터의 항목 줄(✔/✖/﹣)과 TAP 의 항목 줄(ok/not ok N -) 모두 본다
HELPER_LINES="$(grep -E '((✔|✖|﹣)|^[[:space:]]*(not )?ok [0-9]+ - ).*helpers' "$OUT9" || true)"
if [ -z "$HELPER_LINES" ]; then
  pass 17 "출력에 helpers 경로의 테스트 항목 없음"
else
  fail 17 "helpers 제외" "helpers 경로가 테스트 항목으로 나오지 않음" "$HELPER_LINES"
fi

# ──────────────────────────────────────────────
# 행 14: kbo_test 가 없어도 npm test 가 만들고 초록이다
# ──────────────────────────────────────────────
psql_q postgres "DROP DATABASE IF EXISTS $TEST_DB WITH (FORCE)" >/dev/null
OUT14="$WORK_DIR/row14.log"
RC14="$(run_npm_test "$OUT14")"
EXISTS14="$(db_exists "$TEST_DB")"
if [ "$RC14" = "0" ] && [ "$EXISTS14" = "1" ]; then
  pass 14 "kbo_test 삭제 후 exit=0 · $TEST_DB 존재"
else
  fail 14 "kbo_test 없을 때 생성 + 초록" "exit=0 · pg_database 에 $TEST_DB 존재(1)" "exit=$RC14 · $TEST_DB 존재=$EXISTS14"
fi

# ──────────────────────────────────────────────
# 행 15: kbo_test 가 있으면 연속 2회 실행이 둘 다 초록이다
# ──────────────────────────────────────────────
RC15A="$(run_npm_test "$WORK_DIR/row15a.log")"
RC15B="$(run_npm_test "$WORK_DIR/row15b.log")"
if [ "$RC15A" = "0" ] && [ "$RC15B" = "0" ]; then
  pass 15 "연속 2회 exit=0 · exit=0"
else
  fail 15 "연속 2회 초록" "1회차 exit=0 · 2회차 exit=0" "1회차 exit=$RC15A · 2회차 exit=$RC15B"
fi

# ──────────────────────────────────────────────
# 행 12: npm test 전후 kbo_db 의 votes 행 수가 같다 (위의 모든 실행 전후 비교)
# ──────────────────────────────────────────────
N1="$(psql_q "$MEASURE_DB" "SELECT COUNT(*) FROM votes")"
if [ "$N0" = "$N1" ]; then
  pass 12 "$MEASURE_DB votes 행 수 $N0 → $N1"
else
  fail 12 "$MEASURE_DB 불변" "votes 행 수 = N0($N0)" "N1=$N1"
fi

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "PREP-0 test infra: 전 행 통과 (9–15, 17, 18)"
  exit 0
fi
echo "PREP-0 test infra: 실패 행 ${FAILED_ROWS[*]}"
exit 1
