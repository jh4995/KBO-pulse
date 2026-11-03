#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-3 인수 검사 — 템플릿 빌드의 재현성 (명세표 행 T1–T5, 준비 행 T0)
#
# 사용법:  bash perf/checks/prep3_template_repro.sh
# 전제:    perf/.experiment.lock 이 없다. docker 데몬이 응답한다. 저장소 루트에 .env 가 있다. curl 이 있다.
#          override 구성(bash perf/scripts/compose.sh up …)으로 postgres · app-1 · app-2 · nginx 가 실행 중이다.
#          kbo_db 가 있다. probe 템플릿 DB(kbo_prep3_probe_tpl)가 없다.
# 환경변수 (기본값):
#   PG_USER=kbo_user                컨테이너 안 psql 사용자
#   APP_URL=http://localhost        nginx 주소 (/check/db)
#   APP_WAIT=60                     앱이 /check/db 200 을 낼 때까지 기다리는 최대 시간(초)
#   TEMPLATE_DB=kbo_perf_template   기준 템플릿 DB (없으면 T0 에서 빌드)
#   SNAPSHOT_DB=kbo_s1_snapshot     1학기 kbo_db 복제본
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 행:   T0 (준비) 기준 템플릿 · T1 1557~1560 재현 · T2 1561 · users 재현 · T3 빌드가 측정 DB 불변 ·
#       T4 빌드 후 앱 연결 · T5 같은 이름 템플릿 덮어쓰기 거부
#
# 주의: 템플릿을 한 번 더 빌드한다 (오래 걸린다). 순서:
#         T0  기준 템플릿이 없으면 build_template.sh (있으면 건너뛰고 통과).
#             T0 이 실패하면(템플릿 없음) 리셋 · 빌드를 부르지 않고 T1–T5 를 "템플릿 없음으로 판정 불가" 로
#             실패 처리한 뒤 끝낸다
#         기준 reset_db.sh → kbo_db 지문 F_ref, votes 지문 H_before
#         T1–T4  TEMPLATE_DB=kbo_prep3_probe_tpl 로 build_template.sh
#         T5     같은 TEMPLATE_DB 로 한 번 더 (거부되어야 한다). 거부 전후 pg_database 의 datname 집합이 같아야 한다
#       T3 은 기준 리셋 · probe 빌드가 모두 exit 0 이어야 통과한다.
#       build_template.sh · reset_db.sh 는 `bash perf/scripts/…` 로 호출하고, PG_CONF 와 자원 제한 환경변수 6개를
#       지운 뒤 TEMPLATE_DB · SNAPSHOT_DB 만 넣는다. 실패하면 전제 실패가 아니라 그 행의 실패로 적는다.
#       trap 은 이 검사가 만든 probe 템플릿(kbo_prep3_probe_tpl)만 IS_TEMPLATE false 후 지운다.
#       기준 템플릿 · 1학기 스냅샷은 지우지 않는다.
#
# 지문 (build_template.sh 가 출력하는 지문과 같은 식이어야 한다 — 행 T1 이 빌드 출력에서 1557~1560 지문을 찾는다):
#   1557~1560  SELECT md5(string_agg(game_id || ':' || user_id || ':' || player_id || ':' || <ts>, ',' ORDER BY game_id, user_id))
#                FROM votes WHERE game_id BETWEEN 1557 AND 1560
#   1561       SELECT md5(string_agg(user_id || ':' || player_id || ':' || <ts>, ',' ORDER BY user_id))
#                FROM votes WHERE game_id = 1561
#   users      SELECT md5(string_agg(user_id || ':' || username, ',' ORDER BY user_id)) FROM users
#   <ts> = COALESCE(to_char(voted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS.US'), '-')
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../scripts/lib.sh
source "$ROOT_DIR/perf/scripts/lib.sh"

BUILD_SH="perf/scripts/build_template.sh"
RESET_SH="perf/scripts/reset_db.sh"
PROBE_TPL="kbo_prep3_probe_tpl"

TS_EXPR="COALESCE(to_char(voted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS.US'), '-')"
FP_1557_1560_SQL="SELECT md5(string_agg(game_id || ':' || user_id || ':' || player_id || ':' || $TS_EXPR, ',' ORDER BY game_id, user_id)) FROM votes WHERE game_id BETWEEN 1557 AND 1560"
FP_1561_SQL="SELECT md5(string_agg(user_id || ':' || player_id || ':' || $TS_EXPR, ',' ORDER BY user_id)) FROM votes WHERE game_id = 1561"
FP_USERS_SQL="SELECT md5(string_agg(user_id || ':' || username, ',' ORDER BY user_id)) FROM users"
# 측정 DB votes 지문 (행 T3) — game_id:user_id:player_id
VOTES_MD5_SQL="SELECT md5(string_agg(game_id || ':' || user_id || ':' || player_id, ',' ORDER BY game_id, user_id)) FROM votes"

# ──────────────────────────────────────────────
# 정리 (trap)
# ──────────────────────────────────────────────
WORK_DIR="$(mktemp -d)"
PROBE_TPL_ARMED=0

# drop_probe_tpl — 이 검사가 만든 probe 템플릿을 IS_TEMPLATE false 후 지운다
drop_probe_tpl() {
  if [ "$(db_exists "$PROBE_TPL")" = "1" ]; then
    psql_q postgres "ALTER DATABASE $PROBE_TPL IS_TEMPLATE false" >/dev/null
    psql_q postgres "DROP DATABASE IF EXISTS $PROBE_TPL WITH (FORCE)" >/dev/null
  fi
}

cleanup() {
  local rc=$?
  if [ "$PROBE_TPL_ARMED" = "1" ]; then
    drop_probe_tpl
    if [ "$(db_exists "$PROBE_TPL")" != "0" ]; then
      echo "[정리] 경고: $PROBE_TPL 가 남았다 — 수동으로 지운다" >&2
      rc=1
    fi
  fi
  rm -rf "$WORK_DIR"
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# ──────────────────────────────────────────────
# 공용 함수
# ──────────────────────────────────────────────

# now_ms — 밀리초 단위 현재 시각
now_ms() { date +%s%3N; }

# sec_of_ms <ms> — "12.345"
sec_of_ms() { awk -v ms="$1" 'BEGIN { printf "%.3f", ms / 1000 }'; }

# run_script <이름> [env 할당...] -- <저장소 기준 스크립트 경로> [인자...]
#   CLEAR_VARS 를 지우고 할당한 값만 넣어 `bash <스크립트>` 를 저장소 루트에서 실행한다.
#   stdout → $WORK_DIR/<이름>.out, stderr → <이름>.err, 종료 코드 → <이름>.rc, 경과 ms → <이름>.ms
run_script() {
  local name="$1"; shift
  local assigns=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do assigns+=("$1"); shift; done
  shift
  local unset_args=()
  local v
  for v in "${CLEAR_VARS[@]}"; do unset_args+=("-u" "$v"); done
  local rc=0 t0
  t0="$(now_ms)"
  (cd "$ROOT_DIR" && env "${unset_args[@]}" ${assigns[@]+"${assigns[@]}"} bash "$@") \
    >"$WORK_DIR/$name.out" 2>"$WORK_DIR/$name.err" || rc=$?
  echo "$rc" >"$WORK_DIR/$name.rc"
  echo "$(( $(now_ms) - t0 ))" >"$WORK_DIR/$name.ms"
}
ms_of() { cat "$WORK_DIR/$1.ms"; }

# script_note <이름> — "exit=<rc> · stderr: <마지막 5줄>"
script_note() { printf 'exit=%s · stderr: %s' "$(rc_of "$1")" "$(err_of "$1")"; }

# db_oid <name> — oid (없으면 빈 문자열)
db_oid() { psql_q postgres "SELECT oid FROM pg_database WHERE datname = '$1'"; }

# fingerprints <db> <접두어> — 세 지문을 $WORK_DIR/<접두어>.{fp1557,fp1561,fpusers} 로
fingerprints() {
  psql_q "$1" "$FP_1557_1560_SQL" >"$WORK_DIR/$2.fp1557"
  psql_q "$1" "$FP_1561_SQL" >"$WORK_DIR/$2.fp1561"
  psql_q "$1" "$FP_USERS_SQL" >"$WORK_DIR/$2.fpusers"
}
fp() { cat "$WORK_DIR/$1.$2" 2>/dev/null || echo "측정 없음"; }

# is_md5 <값> — 32자리 16진수면 0
is_md5() { [[ "$1" =~ ^[0-9a-f]{32}$ ]]; }

# db_names — pg_database 의 datname 집합 (이름순, ',' 로 이음)
db_names() { psql_q postgres "SELECT string_agg(datname, ',' ORDER BY datname) FROM pg_database"; }

# finish — 결과 출력 · 종료 (템플릿이 없을 때는 중간에서 부른다)
finish() {
  if [ "${#FAILED_ROWS[@]}" = "0" ]; then
    echo "PREP-3 template repro: 전 행 통과 (T0–T5)"
    exit 0
  fi
  echo "PREP-3 template repro: 실패 행 ${FAILED_ROWS[*]}"
  exit 1
}

# ──────────────────────────────────────────────
# 전제
# ──────────────────────────────────────────────
require_no_lock
if ! docker info >/dev/null 2>&1; then
  echo "[전제] docker 데몬이 응답하지 않습니다" >&2
  exit 2
fi
if [ ! -f "$ROOT_DIR/.env" ]; then
  echo "[전제] $ROOT_DIR/.env 가 없습니다" >&2
  exit 2
fi
if ! command -v curl >/dev/null 2>&1; then
  echo "[전제] curl 이 없습니다" >&2
  exit 2
fi
RUNNING="$(cd "$ROOT_DIR" && docker compose ps --status running --services 2>/dev/null | tr -d '\r' || true)"
for svc in postgres app-1 app-2 nginx; do
  if ! printf '%s\n' "$RUNNING" | grep -qx "$svc"; then
    echo "[전제] compose 서비스 '$svc' 가 실행 중이 아닙니다 (bash perf/scripts/compose.sh up -d --wait)" >&2
    exit 2
  fi
done
LIMITS0="$(docker inspect -f '{{.HostConfig.NanoCpus}} {{.HostConfig.Memory}}' kbo-postgres 2>/dev/null | tr -d '\r' || echo "없음")"
if [ "$LIMITS0" = "0 0" ] || [ "$LIMITS0" = "없음" ]; then
  echo "[전제] kbo-postgres 에 자원 제한이 없습니다 ($LIMITS0) — override 구성(bash perf/scripts/compose.sh up …)으로 띄운다" >&2
  exit 2
fi
if [ "$(db_exists "$MEASURE_DB")" != "1" ]; then
  echo "[전제] $MEASURE_DB 가 없습니다" >&2
  exit 2
fi
if [ "$(db_exists "$PROBE_TPL")" != "0" ]; then
  echo "[전제] pg_database 에 $PROBE_TPL 가 이미 있습니다 — 이 검사가 만든 것이 아니므로 지우지 않는다" >&2
  exit 2
fi
PROBE_TPL_ARMED=1

# ──────────────────────────────────────────────
# 행 T0 (준비): 기준 템플릿이 없으면 만든다
# ──────────────────────────────────────────────
TEMPLATE_OK=0
T0_NOTE=""
if [ "$(db_exists "$TEMPLATE_DB")" = "1" ]; then
  pass T0 "$TEMPLATE_DB 가 이미 있음 — 빌드 건너뜀 (oid $(db_oid "$TEMPLATE_DB"))"
  TEMPLATE_OK=1
else
  echo "[준비] $TEMPLATE_DB 가 없어 $BUILD_SH 를 실행한다 (오래 걸린다)"
  run_script t0 "TEMPLATE_DB=$TEMPLATE_DB" "SNAPSHOT_DB=$SNAPSHOT_DB" -- "$BUILD_SH"
  ROW0="$(psql_q postgres "SELECT COUNT(*) || '|' || COALESCE(bool_and(datistemplate)::text, '-') FROM pg_database WHERE datname = '$TEMPLATE_DB'")"
  if [ "$(rc_of t0)" = "0" ] && [ "$ROW0" = "1|true" ]; then
    pass T0 "build_template.sh exit=0 ($(sec_of_ms "$(ms_of t0)")s) · pg_database 1행 · datistemplate=t"
    TEMPLATE_OK=1
  else
    T0_NOTE="build_template.sh $(script_note t0) · pg_database (행 수|datistemplate)=$ROW0"
    fail T0 "기준 템플릿 생성" \
      "build_template.sh exit=0 · pg_database 에 $TEMPLATE_DB 1행 · datistemplate=t" \
      "$T0_NOTE"
  fi
fi

# ──────────────────────────────────────────────
# 템플릿이 없으면 리셋 · 빌드를 부르지 않는다 — T1–T5 는 판정 불가로 실패
# ──────────────────────────────────────────────
if [ "$TEMPLATE_OK" != "1" ]; then
  NO_TPL="템플릿 없음으로 판정 불가 (T0 실패 — $T0_NOTE) — 기준 리셋 · probe 빌드를 부르지 않음"
  while IFS='|' read -r row act; do
    fail "$row" "$act" "T0 통과($TEMPLATE_DB 있음) 후 기준 리셋 · probe 빌드 결과로 판정" "$NO_TPL"
  done <<'ROWS'
T1|1557~1560 재현
T2|1561 · users 재현
T3|빌드가 측정 DB 불변
T4|빌드 후 앱 → kbo_db 연결
T5|같은 이름 템플릿 덮어쓰기 거부
ROWS
  finish
fi

# ──────────────────────────────────────────────
# 기준 — reset_db.sh 직후 kbo_db 지문 F_ref, votes 지문 H_before
# ──────────────────────────────────────────────
run_script ref_reset "TEMPLATE_DB=$TEMPLATE_DB" "SNAPSHOT_DB=$SNAPSHOT_DB" -- "$RESET_SH"
REF_OK=0
[ "$(rc_of ref_reset)" = "0" ] && REF_OK=1
REF_NOTE="기준 리셋 $(script_note ref_reset)"
wait_apps
fingerprints "$MEASURE_DB" ref
H_BEFORE="$(psql_q "$MEASURE_DB" "$VOTES_MD5_SQL")"
echo "[준비] 기준 리셋 exit=$(rc_of ref_reset) · F_ref 1557~1560=$(fp ref fp1557) · 1561=$(fp ref fp1561) · users=$(fp ref fpusers) · H_before=$H_BEFORE"

# ──────────────────────────────────────────────
# probe 빌드 — TEMPLATE_DB=kbo_prep3_probe_tpl
# ──────────────────────────────────────────────
echo "[실행] TEMPLATE_DB=$PROBE_TPL 로 $BUILD_SH 실행 (오래 걸린다)"
run_script build "TEMPLATE_DB=$PROBE_TPL" "SNAPSHOT_DB=$SNAPSHOT_DB" -- "$BUILD_SH"
BUILD_OK=0
[ "$(rc_of build)" = "0" ] && BUILD_OK=1
BUILD_NOTE="probe 빌드 $(script_note build)"
echo "[실행] probe 빌드 exit=$(rc_of build) · $(sec_of_ms "$(ms_of build)")s"
PROBE_OID="$(db_oid "$PROBE_TPL")"
if [ -n "$PROBE_OID" ]; then
  fingerprints "$PROBE_TPL" probe
fi

# ──────────────────────────────────────────────
# 행 T1: 다시 빌드하면 1557~1560 이 한 표 단위까지 같다 (setseed)
# ──────────────────────────────────────────────
REF1557="$(fp ref fp1557)"
PROBE1557="$(fp probe fp1557)"
IN_OUTPUT=0
if is_md5 "$PROBE1557" && cat "$WORK_DIR/build.out" "$WORK_DIR/build.err" | grep -qF -- "$PROBE1557"; then IN_OUTPUT=1; fi
if [ "$REF_OK" = "1" ] && [ "$BUILD_OK" = "1" ] && is_md5 "$REF1557" && [ "$PROBE1557" = "$REF1557" ] && [ "$IN_OUTPUT" = "1" ]; then
  pass T1 "probe 빌드 exit=0 ($(sec_of_ms "$(ms_of build)")s) · 1557~1560 지문 $PROBE1557 = F_ref · 빌드 출력에 같은 지문"
else
  fail T1 "1557~1560 재현" \
    "기준 리셋 exit=0 · probe 빌드 exit=0 · probe 1557~1560 지문 = F_ref · 빌드 출력에 그 지문" \
    "$REF_NOTE · $BUILD_NOTE · F_ref=$REF1557 · probe=${PROBE1557} · 빌드 출력에 지문 $([ "$IN_OUTPUT" = "1" ] && echo 있음 || echo 없음)"
fi

# ──────────────────────────────────────────────
# 행 T2: 다시 빌드해도 1561 과 users 가 같다
# ──────────────────────────────────────────────
REF1561="$(fp ref fp1561)"
PROBE1561="$(fp probe fp1561)"
REFUSERS="$(fp ref fpusers)"
PROBEUSERS="$(fp probe fpusers)"
if [ "$REF_OK" = "1" ] && [ "$BUILD_OK" = "1" ] && is_md5 "$REF1561" && is_md5 "$REFUSERS" \
   && [ "$PROBE1561" = "$REF1561" ] && [ "$PROBEUSERS" = "$REFUSERS" ]; then
  pass T2 "1561 지문 $PROBE1561 · users 지문 $PROBEUSERS — F_ref 와 같음"
else
  fail T2 "1561 · users 재현" \
    "기준 리셋 exit=0 · probe 빌드 exit=0 · 1561 지문 · users 지문 둘 다 F_ref 와 같음" \
    "$REF_NOTE · $BUILD_NOTE · 1561 F_ref=$REF1561 probe=$PROBE1561 · users F_ref=$REFUSERS probe=$PROBEUSERS"
fi

# ──────────────────────────────────────────────
# 행 T3: 템플릿 빌드는 측정 DB 를 바꾸지 않는다
# ──────────────────────────────────────────────
H_AFTER="$(psql_q "$MEASURE_DB" "$VOTES_MD5_SQL")"
if [ "$REF_OK" = "1" ] && [ "$BUILD_OK" = "1" ] && is_md5 "$H_BEFORE" && [ "$H_AFTER" = "$H_BEFORE" ]; then
  pass T3 "기준 리셋 · probe 빌드 exit=0 · 빌드 전후 $MEASURE_DB votes 지문 $H_AFTER 동일"
else
  fail T3 "빌드가 측정 DB 불변" \
    "기준 리셋 exit=0 · probe 빌드 exit=0 · 빌드 전후 $MEASURE_DB votes md5(game_id:user_id:player_id) 동일" \
    "$REF_NOTE · $BUILD_NOTE · 전=$H_BEFORE · 후=$H_AFTER"
fi

# ──────────────────────────────────────────────
# 행 T4: 빌드 후 두 앱이 kbo_db 에 붙어 있다
# ──────────────────────────────────────────────
wait_apps
IFS=$'\t' read -r V4 S4 <<<"$(check_db_6)"
if [ "$BUILD_OK" = "1" ] && [ "$V4" = "ok" ]; then
  pass T4 "probe 빌드 exit=0 · GET $APP_URL/check/db 6회 — $S4"
else
  fail T4 "빌드 후 앱 → kbo_db 연결" \
    "probe 빌드 exit=0 · 6회 모두 200 · \"status\":\"ok\" · instance 에 app-1 · app-2 둘 다" \
    "$BUILD_NOTE · $S4"
fi

# ──────────────────────────────────────────────
# 행 T5: 같은 이름의 템플릿이 있으면 덮어쓰지 않는다
# ──────────────────────────────────────────────
if [ -z "$PROBE_OID" ]; then
  fail T5 "같은 이름 템플릿 덮어쓰기 거부" \
    "$PROBE_TPL 있음 · 같은 TEMPLATE_DB 로 다시 빌드 exit≠0 · stderr 에 '$PROBE_TPL' · oid 불변 · 거부 전후 datname 집합 동일" \
    "probe 템플릿이 없어 판정 불가 ($BUILD_NOTE)"
else
  NAMES5_BEFORE="$(db_names)"
  run_script again "TEMPLATE_DB=$PROBE_TPL" "SNAPSHOT_DB=$SNAPSHOT_DB" -- "$BUILD_SH"
  NAMES5_AFTER="$(db_names)"
  OID5="$(db_oid "$PROBE_TPL")"
  NAMED5=0
  tr -d '\r' <"$WORK_DIR/again.err" | grep -qF -- "$PROBE_TPL" && NAMED5=1
  if [ "$(rc_of again)" != "0" ] && [ "$NAMED5" = "1" ] && [ "$OID5" = "$PROBE_OID" ] \
     && [ -n "$NAMES5_BEFORE" ] && [[ "$NAMES5_BEFORE" != ERR:* ]] && [ "$NAMES5_AFTER" = "$NAMES5_BEFORE" ]; then
    pass T5 "다시 빌드 exit=$(rc_of again) · stderr 에 '$PROBE_TPL' · oid $OID5 불변 · datname 집합 동일 ($NAMES5_AFTER)"
  else
    fail T5 "같은 이름 템플릿 덮어쓰기 거부" \
      "다시 빌드 exit≠0 · stderr 에 '$PROBE_TPL' · oid=$PROBE_OID 불변 · 거부 전후 pg_database datname 집합 동일" \
      "다시 빌드 $(script_note again) · stderr 에 이름 $([ "$NAMED5" = "1" ] && echo 있음 || echo 없음) · oid=${OID5:-없음} · datname 전=[$NAMES5_BEFORE] 후=[$NAMES5_AFTER]"
  fi
fi

finish
