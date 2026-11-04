#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-3 인수 검사 — 템플릿 DB 에서 kbo_db 리셋 (명세표 행 R0–R27)
#
# 행:   R0 템플릿 생성 · R1 연결 중 리셋 · R2 리셋 후 앱 연결 · R3 리셋 #1 후 1561=200,000 ·
#       R4 더럽힌 뒤 리셋 #2 후 1561=200,000 · R5 1561 분포 = 의도 매핑 · R6 두 리셋 분포 동일 ·
#       R7 1561 유저별 매핑 · R8 1561 PLAYER_IDS 밖 0 · R9 1561 22명 득표 · R10 1557~1560 각 200,000 ·
#       R11 users 300,000 · R12 유저 200,001~ 투표 0 · R13 유저 1~200,000 경기당 1표 · R14 game_batters 안 ·
#       R15 다섯 경기 밖 0 · R16 시퀀스 · R17 probe DDL 되돌림 · R18 votes 지문 동일 ·
#       R19 템플릿 · 스냅샷 불변 · R20 1학기 스냅샷 존재 · R21 스냅샷 확보 · 건너뜀 · R22 리셋 시간 ·
#       R23 pg_stat_statements · R24 override 구성 불변 · R25 VACUUM ANALYZE 상태 ·
#       R26 템플릿이 없으면 kbo_db 를 건드리지 않고 실패 · R27 리셋은 작업 트리에 파일을 남기거나 다시 쓰지 않는다
#
# 사용법:  bash perf/checks/prep3_reset.sh
# 전제:    perf/.experiment.lock 이 없다. docker 데몬이 응답한다. 저장소 루트에 .env 가 있다. curl · git 이 있다.
#          override 구성(bash perf/scripts/compose.sh up …)으로 postgres · app-1 · app-2 · nginx 가 실행 중이다.
#          kbo_db 가 있다. probe DB(kbo_prep3_probe_snap · kbo_prep3_probe_absent)가 없다.
#          kbo_db 에 probe 인덱스 · 테이블이 없다.
# 환경변수 (기본값):
#   PG_USER=kbo_user                컨테이너 안 psql 사용자
#   APP_URL=http://localhost        nginx 주소 (/check/db)
#   APP_WAIT=60                     앱이 /check/db 200 을 낼 때까지 기다리는 최대 시간(초)
#   TEMPLATE_DB=kbo_perf_template   리셋 원본 템플릿 DB
#   SNAPSHOT_DB=kbo_s1_snapshot     1학기 kbo_db 복제본
#   RESET_MAX_SEC=60                행 R22 의 리셋 시간 상한(초)
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 주의: kbo_db 를 실제로 다시 만든다 (정상 종료 시 kbo_db = 템플릿 상태). 순서:
#         (0) 검사 시작 때 스냅샷 유무 · kbo_db oid · votes count · md5 기록 (R20 · R26 기준)
#             R26 — TEMPLATE_DB=kbo_prep3_probe_absent(없는 이름)로 리셋. 템플릿 유무와 상관없이 실행한다
#         (1) 템플릿이 없으면 build_template.sh (R0). R0 이 실패하면(템플릿 없음) 리셋을 부르지 않고
#             R1–R25 · R27 을 "템플릿 없음으로 판정 불가" 로 실패 처리한 뒤 끝낸다
#         (2) kbo_db · 템플릿 · 스냅샷 oid, postgres 자원 제한 · shared_buffers 기록
#         (3) kbo_db 에 pg_sleep(600) 세션을 잡아 둔다 (application_name=prep3_hold)
#         (4) 리셋 #1 → M1 측정. 리셋 #1 직전 · 직후에 작업 트리 상태(경로별 mtime · 크기 포함)를 기록한다 (R27)
#         (5) 더럽히기 — 리셋 #1 이 exit 0 이고 R3 이 맞았을 때만:
#             1561 user 1~100 투표 삭제 · user 200,001~200,010 이 1561 · 1557 투표 ·
#             _prep3_probe_idx · _prep3_probe 생성. 아니면 (5)(6) 과 R21 을 건너뛰고
#             거기에 기대는 행은 "리셋 #1 실패로 판정 불가" 로 실패 처리한다 (측정 DB 를 더럽히지 않는다)
#         (6) 리셋 #2 → M2 측정. 리셋 #2 직전 · 직후에 작업 트리 상태(경로별 mtime · 크기 포함)를 기록한다 (R27)
#         (7) R21 — kbo_db 를 다시 더럽힌 뒤 SNAPSHOT_DB=kbo_prep3_probe_snap 으로 리셋 2회
#       build_template.sh · reset_db.sh 는 `bash perf/scripts/…` 로 호출하고, PG_CONF 와 자원 제한 환경변수 6개를
#       지운 뒤 TEMPLATE_DB · SNAPSHOT_DB 만 넣는다. 실패하면 전제 실패가 아니라 그 행의 실패로 적는다
#       (exit 코드 · stderr 를 실제 칸에).
#       M1 · M2 를 쓰는 행은 그 리셋이 exit 0 이어야 통과한다 (리셋이 실패한 kbo_db 는 "리셋 후" 상태가 아니다).
#       R19 · R20 · R24 도 판정한 리셋(#1, 리셋 #2 를 실행했으면 #2 도)이 exit 0 이어야 통과한다
#       — 리셋이 실패하면 "리셋 실패로 판정 불가" 로 실패.
#       R25 는 votes · users 각각 relpages = pg_relation_size/block_size · relallvisible = relpages · relpages>0
#       (통계가 최종 크기 기준이어야 한다 — stale 통계로 통과하지 않게).
#       trap 은 잡힌 세션 종료, kbo_db 의 probe 인덱스 · 테이블 삭제, 이 검사가 만든 probe DB
#       (kbo_prep3_probe_snap) 삭제만 한다. 템플릿 · 1학기 스냅샷은 지우지 않는다.
#       kbo_prep3_probe_absent 는 만들지도 지우지도 않는다 (리셋이 만들면 R26 실제 칸에 적는다).
#       R27 은 `git -C <저장소> status --porcelain --untracked-files=all -z` 의 경로마다
#       (상태 코드 + 경로, rename · copy 는 새 경로) mtime · 크기(GNU stat `%y %s`, 디렉터리 · 없는 경로는 '-')를
#       리셋 #1 직전 · 직후, 리셋 #2 직전 · 직후에 기록해 각 쌍을 비교한다. 새 경로(추가) · 사라진 경로(사라짐) ·
#       이미 있던 경로의 mtime/크기 변경(다시 씀)이 하나라도 있으면 실패다 — 이미 있는 untracked 파일을
#       리셋이 다시 써도 porcelain 출력은 같으므로 mtime · 크기로 잡는다.
#       (R26 · R21 의 리셋 호출은 비교 구간에 끼지 않는다).
#       이 검사의 임시 파일은 전부 WORK_DIR(mktemp, 저장소 밖)에 둔다 — 저장소 안에 파일을 만들지 않는다.
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../scripts/lib.sh
source "$ROOT_DIR/perf/scripts/lib.sh"

RESET_MAX_SEC="${RESET_MAX_SEC:-60}"

BUILD_SH="perf/scripts/build_template.sh"
RESET_SH="perf/scripts/reset_db.sh"
PROBE_SNAP="kbo_prep3_probe_snap"
PROBE_ABSENT="kbo_prep3_probe_absent"
PROBE_IDX="_prep3_probe_idx"
PROBE_TBL="_prep3_probe"
HOLD_APP="prep3_hold"

# k6/vote_iter.js:10 의 PLAYER_IDS (순서 그대로 — 인덱스가 매핑에 쓰인다)
PLAYER_IDS="29,199,216,238,244,252,261,324,361,384,395,443,451,495,533,683,705,712,713,756,798,806"

# 1561 기대 분포 (계획 §6 표 — 22명, player_id 오름차순 "선수:표수")
EXPECTED_DIST="29:9088;199:9089;216:9090;238:9091;244:9092;252:9092;261:9092;324:9092;361:9092;384:9092;395:9092;443:9092;451:9092;495:9092;533:9092;683:9092;705:9092;712:9091;713:9090;756:9089;798:9088;806:9088"

# override 구성의 postgres 제한 · base.conf 값 (PREP-2)
EXPECTED_PG_LIMITS="2000000000 2147483648"
EXPECTED_SB="128MB"

# votes 지문 — game_id:user_id:player_id, (game_id, user_id) 순
VOTES_MD5_SQL="SELECT md5(string_agg(game_id || ':' || user_id || ':' || player_id, ',' ORDER BY game_id, user_id)) FROM votes"

# ──────────────────────────────────────────────
# 정리 (trap)
# ──────────────────────────────────────────────
WORK_DIR="$(mktemp -d)"
HOLD_PID=""
PROBE_OBJ_ARMED=0
PROBE_SNAP_ARMED=0

# terminate_hold — 잡힌 세션을 서버 쪽에서 끝내고 로컬 docker exec 프로세스를 정리한다
terminate_hold() {
  psql_q postgres "SELECT COUNT(pg_terminate_backend(pid)) FROM pg_stat_activity WHERE application_name = '$HOLD_APP'" >/dev/null
  if [ -n "$HOLD_PID" ]; then
    kill "$HOLD_PID" 2>/dev/null || true
    wait "$HOLD_PID" 2>/dev/null || true
    HOLD_PID=""
  fi
}

# drop_probe_snap — 이 검사가 만든 probe 스냅샷 DB 를 지운다 (템플릿 지정이 있으면 먼저 푼다)
drop_probe_snap() {
  if [ "$(db_exists "$PROBE_SNAP")" = "1" ]; then
    psql_q postgres "ALTER DATABASE $PROBE_SNAP IS_TEMPLATE false" >/dev/null
    psql_q postgres "DROP DATABASE IF EXISTS $PROBE_SNAP WITH (FORCE)" >/dev/null
  fi
}

cleanup() {
  local rc=$?
  terminate_hold
  if [ "$PROBE_OBJ_ARMED" = "1" ] && [ "$(db_exists "$MEASURE_DB")" = "1" ]; then
    local left
    # IF EXISTS 의 NOTICE("… does not exist, skipping")가 결과에 섞이지 않게 client_min_messages 를 올리고,
    # 경고는 psql 이 실패했을 때(ERR: 접두)만 낸다
    left="$(psql_q "$MEASURE_DB" "SET client_min_messages = warning; DROP INDEX IF EXISTS $PROBE_IDX; DROP TABLE IF EXISTS $PROBE_TBL; SELECT 'ok'")"
    case "$left" in
      ERR:*) echo "[정리] 경고: probe 인덱스 · 테이블 삭제 실패 — $left" >&2 ;;
    esac
  fi
  if [ "$PROBE_SNAP_ARMED" = "1" ]; then
    drop_probe_snap
    if [ "$(db_exists "$PROBE_SNAP")" != "0" ]; then
      echo "[정리] 경고: $PROBE_SNAP 가 남았다 — 수동으로 지운다" >&2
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

# db_oid <name> — "<oid>|<datistemplate>" (없으면 빈 문자열)
db_oid() { psql_q postgres "SELECT oid || '|' || datistemplate FROM pg_database WHERE datname = '$1'"; }

# pg_limits — kbo-postgres 의 "NanoCpus Memory"
pg_limits() {
  docker inspect -f '{{.HostConfig.NanoCpus}} {{.HostConfig.Memory}}' kbo-postgres 2>/dev/null | tr -d '\r' || echo "없음"
}

# hold_count — 잡힌 세션의 서버 쪽 backend 수
hold_count() { psql_q postgres "SELECT COUNT(*) FROM pg_stat_activity WHERE application_name = '$HOLD_APP'"; }

# m <측정> <키> — measure 결과
m() { cat "$WORK_DIR/$1.$2" 2>/dev/null || echo "측정 없음"; }

# put <측정> <키> <db> <sql>
put() { psql_q "$3" "$4" >"$WORK_DIR/$1.$2"; }

# measure <측정> — kbo_db 를 조회해 행 판정에 쓰는 값을 파일로 남긴다
measure() {
  local s="$1" d="$MEASURE_DB"
  put "$s" c1561 "$d" "SELECT COUNT(*) FROM votes WHERE game_id = 1561"
  put "$s" dist "$d" "SELECT player_id || ':' || COUNT(*) FROM votes WHERE game_id = 1561 GROUP BY player_id ORDER BY player_id"
  put "$s" r7 "$d" "
    WITH p AS (SELECT (ord - 1)::int AS idx, pid FROM unnest(ARRAY[$PLAYER_IDS]) WITH ORDINALITY AS t(pid, ord)),
         e AS (SELECT u AS user_id, p.pid AS player_id
                 FROM generate_series(1, 200000) AS u
                 JOIN p ON p.idx = (((u - 1) / 500 + 1) + ((u - 1) % 500)) % 22),
         v AS (SELECT user_id, player_id FROM votes WHERE game_id = 1561)
    SELECT (SELECT COUNT(*) FROM (SELECT * FROM e EXCEPT SELECT * FROM v) a) || '|' ||
           (SELECT COUNT(*) FROM (SELECT * FROM v EXCEPT SELECT * FROM e) b)"
  put "$s" r8 "$d" "SELECT COUNT(*) FROM votes WHERE game_id = 1561 AND player_id NOT IN ($PLAYER_IDS)"
  put "$s" r9 "$d" "SELECT COUNT(DISTINCT player_id) FROM votes WHERE game_id = 1561 AND player_id IN ($PLAYER_IDS)"
  put "$s" r10 "$d" "SELECT g || ':' || COUNT(v.game_id) FROM generate_series(1557, 1560) AS g
                     LEFT JOIN votes v ON v.game_id = g GROUP BY g ORDER BY g"
  put "$s" r11 "$d" "SELECT COUNT(*) || '|' || COALESCE(MIN(user_id), 0) || '|' || COALESCE(MAX(user_id), 0) FROM users"
  put "$s" r12 "$d" "SELECT COUNT(*) FROM votes WHERE user_id > 200000 AND game_id BETWEEN 1557 AND 1561"
  put "$s" r13 "$d" "SELECT g || ':' || COUNT(v.user_id) || ':' || COUNT(DISTINCT v.user_id) || ':' ||
                            COALESCE(MIN(v.user_id), 0) || ':' || COALESCE(MAX(v.user_id), 0)
                       FROM generate_series(1557, 1561) AS g
                       LEFT JOIN votes v ON v.game_id = g AND v.user_id <= 200000
                      GROUP BY g ORDER BY g"
  put "$s" r14 "$d" "SELECT COUNT(*) FROM votes v WHERE v.game_id BETWEEN 1557 AND 1560
                       AND NOT EXISTS (SELECT 1 FROM game_batters gb WHERE gb.game_id = v.game_id AND gb.player_id = v.player_id)"
  put "$s" r15 "$d" "SELECT COUNT(*) || '|' || COUNT(*) FILTER (WHERE game_id NOT BETWEEN 1557 AND 1561) FROM votes"
  put "$s" r16 "$d" "SELECT
      (SELECT COALESCE(last_value, 0) FROM pg_sequences WHERE schemaname = 'public' AND sequencename = 'votes_vote_id_seq') || '|' ||
      (SELECT COALESCE(MAX(vote_id), 0) FROM votes) || '|' ||
      (SELECT COALESCE(last_value, 0) FROM pg_sequences WHERE schemaname = 'public' AND sequencename = 'users_user_id_seq') || '|' ||
      (SELECT COALESCE(MAX(user_id), 0) FROM users)"
  put "$s" r17probe "$d" "SELECT
      (SELECT COUNT(*) FROM pg_indexes WHERE indexname = '$PROBE_IDX') || '|' ||
      (SELECT COUNT(*) FROM pg_class WHERE relname = '$PROBE_TBL')"
  put "$s" r17idx "$d" "SELECT indexname || '=' || indexdef FROM pg_indexes WHERE schemaname = 'public' AND tablename = 'votes' ORDER BY indexname"
  put "$s" md5 "$d" "$VOTES_MD5_SQL"
  put "$s" r23 "$d" "SELECT (SELECT COUNT(*) FROM pg_stat_statements) || '|' ||
                            (SELECT COUNT(*) FROM pg_extension WHERE extname = 'pg_stat_statements')"
  put "$s" r25 "$d" "SELECT relname || ':' || relpages || ':' || relallvisible || ':' ||
                            (pg_relation_size(oid) / current_setting('block_size')::int)
                       FROM pg_class
                      WHERE relnamespace = 'public'::regnamespace AND relname IN ('users', 'votes') AND relkind = 'r'
                      ORDER BY relname"
}

# idx_names <측정> — r17idx 의 인덱스 이름만
idx_names() { m "$1" r17idx | tr ';' '\n' | cut -d'=' -f1 | paste -sd',' -; }

# tree_snap <이름> — 작업 트리 상태를 $WORK_DIR/<이름>.tree 에 "<상태 코드> <경로><TAB><mtime 크기>" 줄로 정렬해 남긴다.
#   git status --porcelain --untracked-files=all -z 로 받아 공백이 있는 경로도 그대로 다룬다
#   (rename · copy 는 새 경로만 — -z 출력에서 뒤따르는 원래 경로 필드는 건너뛴다).
#   mtime · 크기는 GNU stat `%y %s` (나노초까지). 디렉터리 · 없는 경로는 '-'.
#   git 종료 코드를 <이름>.tree.rc 에, stderr 를 <이름>.tree.err 에 남긴다
tree_snap() {
  local rc=0 rec code path meta skip=0
  git -C "$ROOT_DIR" status --porcelain --untracked-files=all -z \
    >"$WORK_DIR/$1.tree.raw" 2>"$WORK_DIR/$1.tree.err" || rc=$?
  : >"$WORK_DIR/$1.tree.lines"
  while IFS= read -r -d '' rec; do
    if [ "$skip" = "1" ]; then skip=0; continue; fi
    code="${rec:0:2}"
    path="${rec:3}"
    case "$code" in *R*|*C*) skip=1 ;; esac
    meta="-"
    if [ -e "$ROOT_DIR/$path" ] && [ ! -d "$ROOT_DIR/$path" ]; then
      meta="$(stat -c '%y %s' -- "$ROOT_DIR/$path" 2>/dev/null || echo '-')"
    fi
    printf '%s %s\t%s\n' "$code" "$path" "$meta" >>"$WORK_DIR/$1.tree.lines"
  done <"$WORK_DIR/$1.tree.raw"
  LC_ALL=C sort "$WORK_DIR/$1.tree.lines" >"$WORK_DIR/$1.tree"
  echo "$rc" >"$WORK_DIR/$1.tree.rc"
}

# tree_diff <전> <후> <구간 이름> — 두 tree_snap 의 차이 (git 이 둘 다 exit 0 이고 같으면 빈 문자열)
#   "<상태 코드> <경로>" 가 새로 생기면 추가, 없어지면 사라짐, 같은 줄의 mtime · 크기가 바뀌면 다시 씀
tree_diff() {
  local rc_a rc_b added removed rewritten out=""
  rc_a="$(cat "$WORK_DIR/$1.tree.rc")"
  rc_b="$(cat "$WORK_DIR/$2.tree.rc")"
  if [ "$rc_a" != "0" ] || [ "$rc_b" != "0" ]; then
    printf ' %s git status 실패 (전 exit=%s · 후 exit=%s · stderr: %s);' "$3" "$rc_a" "$rc_b" \
      "$(cat "$WORK_DIR/$1.tree.err" "$WORK_DIR/$2.tree.err" | tr -d '\r' | tail -2 | tr '\n' ' ')"
    return
  fi
  added="$(LC_ALL=C awk -F'\t' 'NR == FNR { a[$1] = 1; next } !($1 in a) { print $1 }' \
    "$WORK_DIR/$1.tree" "$WORK_DIR/$2.tree" | paste -sd',' -)"
  removed="$(LC_ALL=C awk -F'\t' 'NR == FNR { a[$1] = 1; next } !($1 in a) { print $1 }' \
    "$WORK_DIR/$2.tree" "$WORK_DIR/$1.tree" | paste -sd',' -)"
  rewritten="$(LC_ALL=C awk -F'\t' 'NR == FNR { a[$1] = $2; next } ($1 in a) && a[$1] != $2 { print $1 " (" a[$1] " → " $2 ")" }' \
    "$WORK_DIR/$1.tree" "$WORK_DIR/$2.tree" | paste -sd',' -)"
  [ -n "$added" ] && out="$out $3 추가 [$added];"
  [ -n "$removed" ] && out="$out $3 사라짐 [$removed];"
  [ -n "$rewritten" ] && out="$out $3 다시 씀 [$rewritten];"
  printf '%s' "$out"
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
LIMITS0="$(pg_limits)"
if [ "$LIMITS0" = "0 0" ] || [ "$LIMITS0" = "없음" ]; then
  echo "[전제] kbo-postgres 에 자원 제한이 없습니다 ($LIMITS0) — override 구성(bash perf/scripts/compose.sh up …)으로 띄운다" >&2
  exit 2
fi
if [ "$(db_exists "$MEASURE_DB")" != "1" ]; then
  echo "[전제] $MEASURE_DB 가 없습니다" >&2
  exit 2
fi
if [ "$(db_exists "$PROBE_SNAP")" != "0" ]; then
  echo "[전제] pg_database 에 $PROBE_SNAP 가 이미 있습니다 — 이 검사가 만든 것이 아니므로 지우지 않는다" >&2
  exit 2
fi
if [ "$(db_exists "$PROBE_ABSENT")" != "0" ]; then
  echo "[전제] pg_database 에 $PROBE_ABSENT 가 이미 있습니다 — 행 R26 은 그 이름의 DB 가 없어야 한다" >&2
  exit 2
fi
PROBE_SNAP_ARMED=1
PRE_PROBE="$(psql_q "$MEASURE_DB" "SELECT (SELECT COUNT(*) FROM pg_indexes WHERE indexname = '$PROBE_IDX') + (SELECT COUNT(*) FROM pg_class WHERE relname = '$PROBE_TBL')")"
if [ "$PRE_PROBE" != "0" ]; then
  echo "[전제] $MEASURE_DB 에 $PROBE_IDX 또는 $PROBE_TBL 이 이미 있습니다 ($PRE_PROBE) — 이 검사가 만든 것이 아니므로 지우지 않는다" >&2
  exit 2
fi

# ──────────────────────────────────────────────
# 결과 출력 · 종료 (템플릿이 없을 때는 중간에서 부른다)
# ──────────────────────────────────────────────
STEP5_DONE=0
RESET2_OK=0

finish() {
  if [ "$STEP5_DONE" = "1" ] && [ "$RESET2_OK" != "1" ]; then
    echo "[경고] 리셋 #2 가 실패해 $MEASURE_DB 가 더럽힌 상태로 남았을 수 있다 (probe 인덱스 · 테이블은 trap 이 지운다)" >&2
  fi
  if [ "${#FAILED_ROWS[@]}" = "0" ]; then
    echo "PREP-3 reset: 전 행 통과 (R0–R27)"
    exit 0
  fi
  echo "PREP-3 reset: 실패 행 ${FAILED_ROWS[*]}"
  exit 1
}

# ──────────────────────────────────────────────
# (0) 검사 시작 때 기록 — R20 (스냅샷이 없었을 때의 기준) · R26 (불변 기준)
# ──────────────────────────────────────────────
SNAP_START="$(db_oid "$SNAPSHOT_DB")"
SNAP_EXISTED=0
[ -n "$SNAP_START" ] && SNAP_EXISTED=1
START_OID="$(db_oid "$MEASURE_DB" | cut -d'|' -f1)"
START_COUNT="$(psql_q "$MEASURE_DB" "SELECT COUNT(*) FROM votes")"
START_MD5="$(psql_q "$MEASURE_DB" "$VOTES_MD5_SQL")"
echo "[준비] 검사 시작: $MEASURE_DB oid=$START_OID · votes count=$START_COUNT · md5=$START_MD5 · $SNAPSHOT_DB (oid|template)=${SNAP_START:-없음}"

# ──────────────────────────────────────────────
# 행 R26: 템플릿이 없으면 리셋은 kbo_db 를 건드리지 않고 실패한다
# - 리셋 #1 전에, 템플릿 유무와 상관없이 실행한다
# ──────────────────────────────────────────────
run_script r26 "TEMPLATE_DB=$PROBE_ABSENT" "SNAPSHOT_DB=$SNAPSHOT_DB" -- "$RESET_SH"
OID26="$(db_oid "$MEASURE_DB" | cut -d'|' -f1)"
MD526="$(psql_q "$MEASURE_DB" "$VOTES_MD5_SQL")"
ABSENT26="$(db_exists "$PROBE_ABSENT")"
NAMED26=0
tr -d '\r' <"$WORK_DIR/r26.err" | grep -qF -- "$PROBE_ABSENT" && NAMED26=1
if [ "$(rc_of r26)" != "0" ] && [ "$NAMED26" = "1" ] && [ -n "$START_OID" ] && [ "$OID26" = "$START_OID" ] \
   && [[ "$START_MD5" =~ ^[0-9a-f]{32}$ ]] && [ "$MD526" = "$START_MD5" ]; then
  pass R26 "TEMPLATE_DB=$PROBE_ABSENT 리셋 exit=$(rc_of r26) · stderr 에 '$PROBE_ABSENT' · $MEASURE_DB oid $OID26 · votes md5 $MD526 불변"
else
  fail R26 "템플릿이 없으면 kbo_db 를 건드리지 않고 실패" \
    "TEMPLATE_DB=$PROBE_ABSENT 리셋 exit≠0 · stderr 에 '$PROBE_ABSENT' · $MEASURE_DB oid=$START_OID · votes md5=$START_MD5 불변" \
    "$(script_note r26) · stderr 에 이름 $([ "$NAMED26" = "1" ] && echo 있음 || echo 없음) · oid ${START_OID:-없음} → ${OID26:-없음} · md5 ${START_MD5:-없음} → ${MD526:-없음} · (참고) $PROBE_ABSENT 존재=$ABSENT26"
fi

# ──────────────────────────────────────────────
# 행 R0: 템플릿이 없으면 만들 수 있다
# ──────────────────────────────────────────────
TEMPLATE_OK=0
R0_NOTE=""
if [ "$(db_exists "$TEMPLATE_DB")" = "1" ]; then
  pass R0 "$TEMPLATE_DB 가 이미 있음 — 빌드 건너뜀 ($(db_oid "$TEMPLATE_DB"))"
  TEMPLATE_OK=1
else
  echo "[준비] $TEMPLATE_DB 가 없어 $BUILD_SH 를 실행한다 (오래 걸린다)"
  run_script r0 "TEMPLATE_DB=$TEMPLATE_DB" "SNAPSHOT_DB=$SNAPSHOT_DB" -- "$BUILD_SH"
  ROW0="$(psql_q postgres "SELECT COUNT(*) || '|' || COALESCE(bool_and(datistemplate)::text, '-') FROM pg_database WHERE datname = '$TEMPLATE_DB'")"
  if [ "$(rc_of r0)" = "0" ] && [ "$ROW0" = "1|true" ]; then
    pass R0 "build_template.sh exit=0 ($(sec_of_ms "$(ms_of r0)")s) · pg_database 1행 · datistemplate=t"
    TEMPLATE_OK=1
  else
    R0_NOTE="build_template.sh $(script_note r0) · pg_database (행 수|datistemplate)=$ROW0"
    fail R0 "템플릿 생성" \
      "build_template.sh exit=0 · pg_database 에 $TEMPLATE_DB 1행 · datistemplate=t" \
      "$R0_NOTE"
  fi
fi

# ──────────────────────────────────────────────
# 템플릿이 없으면 리셋을 부르지 않는다 — 리셋에 기대는 행 R1–R25 · R27 은 판정 불가로 실패
# ──────────────────────────────────────────────
if [ "$TEMPLATE_OK" != "1" ]; then
  NO_TPL="템플릿 없음으로 판정 불가 (R0 실패 — $R0_NOTE) — 리셋을 부르지 않음"
  while IFS='|' read -r row act; do
    fail "$row" "$act" "R0 통과($TEMPLATE_DB 있음) 후 리셋 결과로 판정" "$NO_TPL"
  done <<'ROWS'
R1|연결 중 리셋
R2|리셋 후 앱 → 새 kbo_db 연결
R3|리셋 #1 후 1561 투표 수
R4|더럽힌 뒤 리셋 #2 후 1561 투표 수
R5|1561 선수별 분포 = 의도 매핑
R6|두 리셋의 1561 분포 동일
R7|1561 유저별 의도 매핑
R8|1561 의 PLAYER_IDS 밖 투표
R9|1561 의 22명 모두 득표
R10|1557~1560 경기별 투표 수
R11|users 수 · 범위
R12|유저 200,001~ 의 1557~1561 투표
R13|유저 1~200,000 의 경기당 1표
R14|1557~1560 투표 선수는 game_batters 안
R15|votes 전체 · 다섯 경기 밖
R16|시퀀스 last_value
R17|리셋이 probe DDL 을 되돌림
R18|두 리셋의 votes 지문 동일
R19|템플릿 · 스냅샷 불변
R20|리셋 후 1학기 스냅샷 존재
R21|스냅샷 확보 · 건너뜀
R22|리셋 시간
R23|리셋 후 pg_stat_statements 조회
R24|override 구성 불변
R25|템플릿의 VACUUM ANALYZE 상태
R27|리셋 후 작업 트리 불변
ROWS
  finish
fi

# ──────────────────────────────────────────────
# (2) 리셋 전 기록
# ──────────────────────────────────────────────
OID_DB0="$(db_oid "$MEASURE_DB" | cut -d'|' -f1)"
TPL0="$(db_oid "$TEMPLATE_DB")"
SNAP0="$(db_oid "$SNAPSHOT_DB")"
SB0="$(psql_q postgres "SHOW shared_buffers")"
echo "[준비] $MEASURE_DB oid=$OID_DB0 · $TEMPLATE_DB (oid|template)=${TPL0:-없음} · $SNAPSHOT_DB (oid|template)=${SNAP0:-없음} · postgres 제한=$LIMITS0 · shared_buffers=$SB0"

# check_dbs <리셋 이름> — 템플릿 · 스냅샷이 각 1행이고 oid 가 리셋 전과 같은지. 문제를 출력 (없으면 빈 문자열)
check_dbs() {
  local tpl snap out=""
  tpl="$(psql_q postgres "SELECT COUNT(*) || '|' || COALESCE(MIN(oid)::text, '-') FROM pg_database WHERE datname = '$TEMPLATE_DB'")"
  snap="$(psql_q postgres "SELECT COUNT(*) || '|' || COALESCE(MIN(oid)::text, '-') FROM pg_database WHERE datname = '$SNAPSHOT_DB'")"
  local tpl_before="${TPL0%%|*}" snap_before="${SNAP0%%|*}"
  if [ -z "$tpl_before" ] || [ "$tpl" != "1|$tpl_before" ]; then
    out="$out $1 후 $TEMPLATE_DB (행 수|oid)=$tpl (리셋 전 oid=${tpl_before:-없음});"
  fi
  if [ -z "$snap_before" ] || [ "$snap" != "1|$snap_before" ]; then
    out="$out $1 후 $SNAPSHOT_DB (행 수|oid)=$snap (리셋 전 oid=${snap_before:-없음});"
  fi
  printf '%s' "$out"
}

# config_now — "NanoCpus Memory|shared_buffers"
config_now() { printf '%s|%s' "$(pg_limits)" "$(psql_q postgres "SHOW shared_buffers")"; }

# ──────────────────────────────────────────────
# (3) 잡힌 세션 — kbo_db 에 pg_sleep(600)
# ──────────────────────────────────────────────
wait_apps
IFS=$'\t' read -r V_PRE S_PRE <<<"$(check_db_6)"
(cd "$ROOT_DIR" && docker compose exec -T -e PGAPPNAME="$HOLD_APP" postgres \
  psql -U "$PG_USER" -d "$MEASURE_DB" -c "SELECT pg_sleep(600)") >"$WORK_DIR/hold.out" 2>&1 &
HOLD_PID=$!
HOLD_SEEN=0
for _ in $(seq 1 20); do
  if [ "$(hold_count)" = "1" ]; then HOLD_SEEN=1; break; fi
  sleep 0.5
done
echo "[준비] 리셋 전 /check/db: $V_PRE ($S_PRE) · 잡힌 세션 $([ "$HOLD_SEEN" = "1" ] && echo 확인 || echo 확인 못 함)"

# ──────────────────────────────────────────────
# (4) 리셋 #1
# ──────────────────────────────────────────────
tree_snap pre1
run_script reset1 "TEMPLATE_DB=$TEMPLATE_DB" "SNAPSHOT_DB=$SNAPSHOT_DB" -- "$RESET_SH"
tree_snap post1
RC_RESET1="$(rc_of reset1)"
RESET1_NOTE="리셋 #1 $(script_note reset1)"
RESET1_OK=0
[ "$RC_RESET1" = "0" ] && RESET1_OK=1
echo "[실행] 리셋 #1 exit=$RC_RESET1 · $(sec_of_ms "$(ms_of reset1)")s"

# 잡힌 세션이 끝났는지 (최대 10초)
HOLD_LEFT="$(hold_count)"
HOLD_LOCAL="살아 있음"
for _ in $(seq 1 20); do
  HOLD_LEFT="$(hold_count)"
  if ! kill -0 "$HOLD_PID" 2>/dev/null; then HOLD_LOCAL="종료"; fi
  [ "$HOLD_LEFT" = "0" ] && [ "$HOLD_LOCAL" = "종료" ] && break
  sleep 0.5
done
OID_DB1="$(db_oid "$MEASURE_DB" | cut -d'|' -f1)"
DBS_AFTER1="$(check_dbs "리셋 #1")"
CONFIG_AFTER1="$(config_now)"
terminate_hold

# ──────────────────────────────────────────────
# 행 R1: 앱과 다른 세션이 연결 중이어도 리셋된다
# ──────────────────────────────────────────────
if [ "$RESET1_OK" = "1" ] && [ "$HOLD_SEEN" = "1" ] && [ -n "$OID_DB1" ] && [ "$OID_DB1" != "$OID_DB0" ] \
   && [ "$HOLD_LEFT" = "0" ] && [ "$HOLD_LOCAL" = "종료" ]; then
  pass R1 "reset_db.sh exit=0 ($(sec_of_ms "$(ms_of reset1)")s) · $MEASURE_DB oid $OID_DB0 → $OID_DB1 · 잡힌 세션 종료"
else
  fail R1 "연결 중 리셋" \
    "잡힌 세션 확인 · reset_db.sh exit=0 · $MEASURE_DB oid 변경 · 잡힌 세션 backend 0 · psql 프로세스 종료" \
    "$RESET1_NOTE · 잡힌 세션 확인=$HOLD_SEEN · oid ${OID_DB0} → ${OID_DB1:-없음} · 잡힌 backend=$HOLD_LEFT · psql 프로세스=$HOLD_LOCAL"
fi

# ──────────────────────────────────────────────
# 행 R2: 리셋 뒤 두 앱이 새 kbo_db 에 붙는다
# ──────────────────────────────────────────────
wait_apps
IFS=$'\t' read -r V2 S2 <<<"$(check_db_6)"
if [ "$RESET1_OK" = "1" ] && [ "$V2" = "ok" ]; then
  pass R2 "리셋 #1 exit=0 · GET $APP_URL/check/db 6회 — $S2"
else
  fail R2 "리셋 후 앱 → 새 kbo_db 연결" \
    "리셋 #1 exit=0 · 6회 모두 200 · \"status\":\"ok\" · instance 에 app-1 · app-2 둘 다" \
    "$RESET1_NOTE · $S2"
fi

# ──────────────────────────────────────────────
# M1 측정
# ──────────────────────────────────────────────
measure M1

# judge_m1 <행> <동작> <기대> <조건 결과 0|1> <실제> — 리셋 #1 exit 0 을 함께 요구한다
judge_m1() {
  if [ "$RESET1_OK" = "1" ] && [ "$4" = "1" ]; then
    pass "$1" "$5"
  else
    fail "$1" "$2" "리셋 #1 exit=0 · $3" "$RESET1_NOTE · $5"
  fi
}
# ok '<조건 셸 코드>' — 조건이 참이면 1, 아니면 0 (작은따옴표로 넘겨 호출 시점의 변수로 평가한다)
ok() { if eval "$1"; then echo 1; else echo 0; fi; }

# ──────────────────────────────────────────────
# 행 R3: 리셋 #1 후 1561 = 200,000
# ──────────────────────────────────────────────
C1561_M1="$(m M1 c1561)"
R3_OK=0
[ "$RESET1_OK" = "1" ] && [ "$C1561_M1" = "200000" ] && R3_OK=1
judge_m1 R3 "리셋 #1 후 1561 투표 수" "1561 count=200000" \
  "$(ok '[ "$C1561_M1" = "200000" ]')" "1561 count=$C1561_M1"

# ──────────────────────────────────────────────
# 행 R5: 1561 선수별 분포 = 의도 매핑 기대값
# ──────────────────────────────────────────────
DIST_M1="$(m M1 dist)"
N_DIST_M1="$(printf '%s' "$DIST_M1" | tr ';' '\n' | grep -c ':' || true)"
judge_m1 R5 "1561 선수별 분포 = 의도 매핑" "22행 = $EXPECTED_DIST" \
  "$(ok '[ "$DIST_M1" = "$EXPECTED_DIST" ]')" \
  "${N_DIST_M1}행 = ${DIST_M1:-없음}"

# ──────────────────────────────────────────────
# 행 R7: 1561 은 유저마다 의도 매핑 선수에게 투표
# ──────────────────────────────────────────────
R7_M1="$(m M1 r7)"
judge_m1 R7 "1561 유저별 의도 매핑" "(기대 EXCEPT 실제)|(실제 EXCEPT 기대) = 0|0" \
  "$(ok '[ "$R7_M1" = "0|0" ]')" "(기대 EXCEPT 실제)|(실제 EXCEPT 기대)=$R7_M1"

# ──────────────────────────────────────────────
# 행 R8: 1561 은 PLAYER_IDS 밖 선수 투표 없음
# ──────────────────────────────────────────────
R8_M1="$(m M1 r8)"
judge_m1 R8 "1561 의 PLAYER_IDS 밖 투표" "player_id NOT IN (22명) count=0 (1561 count>0)" \
  "$(ok '[ "$R8_M1" = "0" ] && [ "$C1561_M1" != "0" ]')" "NOT IN count=$R8_M1 · 1561 count=$C1561_M1"

# ──────────────────────────────────────────────
# 행 R9: 1561 은 22명 모두 투표받음
# ──────────────────────────────────────────────
R9_M1="$(m M1 r9)"
judge_m1 R9 "1561 의 22명 모두 득표" "count(DISTINCT player_id) IN (22명) = 22" \
  "$(ok '[ "$R9_M1" = "22" ]')" "count(DISTINCT player_id)=$R9_M1"

# ──────────────────────────────────────────────
# 행 R10: 1557~1560 각 200,000
# ──────────────────────────────────────────────
R10_M1="$(m M1 r10)"
R10_WANT="1557:200000;1558:200000;1559:200000;1560:200000"
judge_m1 R10 "1557~1560 경기별 투표 수" "$R10_WANT" "$(ok '[ "$R10_M1" = "$R10_WANT" ]')" "$R10_M1"

# ──────────────────────────────────────────────
# 행 R11: users 300,000, user_id 1~300,000
# ──────────────────────────────────────────────
R11_M1="$(m M1 r11)"
judge_m1 R11 "users 수 · 범위" "count|min|max = 300000|1|300000" \
  "$(ok '[ "$R11_M1" = "300000|1|300000" ]')" "count|min|max=$R11_M1"

# ──────────────────────────────────────────────
# 행 R12: 유저 200,001~300,000 은 1557~1561 투표 없음
# ──────────────────────────────────────────────
R12_M1="$(m M1 r12)"
R11_MAX="$(printf '%s' "$R11_M1" | cut -d'|' -f3)"
judge_m1 R12 "유저 200,001~ 의 1557~1561 투표" "count=0 (users max=300000 — 유저 200,001~300,000 존재)" \
  "$(ok '[ "$R12_M1" = "0" ] && [ "$R11_MAX" = "300000" ]')" "count=$R12_M1 · users max=$R11_MAX"

# ──────────────────────────────────────────────
# 행 R13: 유저 1~200,000 은 다섯 경기 각각 정확히 1표
# ──────────────────────────────────────────────
R13_M1="$(m M1 r13)"
R13_WANT="1557:200000:200000:1:200000;1558:200000:200000:1:200000;1559:200000:200000:1:200000;1560:200000:200000:1:200000;1561:200000:200000:1:200000"
judge_m1 R13 "유저 1~200,000 의 경기당 1표" \
  "경기:count:count(DISTINCT user_id):min:max (user_id ≤ 200000) = $R13_WANT" \
  "$(ok '[ "$R13_M1" = "$R13_WANT" ]')" "$R13_M1"

# ──────────────────────────────────────────────
# 행 R14: 1557~1560 투표는 그 경기 game_batters 선수에게만
# ──────────────────────────────────────────────
R14_M1="$(m M1 r14)"
R10_SUM_OK=0
[ "$R10_M1" = "$R10_WANT" ] && R10_SUM_OK=1
judge_m1 R14 "1557~1560 투표 선수는 game_batters 안" "NOT EXISTS game_batters count=0 (R10 경기별 200000)" \
  "$(ok '[ "$R14_M1" = "0" ] && [ "$R10_SUM_OK" = "1" ]')" "count=$R14_M1 · R10=$R10_M1"

# ──────────────────────────────────────────────
# 행 R15: 다섯 경기 밖 투표 없음
# ──────────────────────────────────────────────
R15_M1="$(m M1 r15)"
judge_m1 R15 "votes 전체 · 다섯 경기 밖" "전체|범위 밖 = 1000000|0" \
  "$(ok '[ "$R15_M1" = "1000000|0" ]')" "전체|범위 밖=$R15_M1"

# ──────────────────────────────────────────────
# 행 R19 (리셋 #1 부분) · R20 · R23 · R25 — M1 / 리셋 #1 직후
# ──────────────────────────────────────────────

# 행 R20: 리셋 후 1학기 스냅샷이 존재 — 리셋 #1 exit 0 일 때만 통과
SNAP_AFTER1="$(db_oid "$SNAPSHOT_DB")"
SNAP_ROWS1="$(psql_q postgres "SELECT COUNT(*) FROM pg_database WHERE datname = '$SNAPSHOT_DB'")"
R20_GOOD=0
if [ "$SNAP_EXISTED" = "1" ]; then
  R20_WANT="$SNAPSHOT_DB 1행 · oid=${SNAP_START%%|*} (검사 시작 때 있었음)"
  R20_SEEN="(행 수)=$SNAP_ROWS1 · (oid|template)=${SNAP_AFTER1:-없음}"
  [ "$SNAP_ROWS1" = "1" ] && [ "${SNAP_AFTER1%%|*}" = "${SNAP_START%%|*}" ] && R20_GOOD=1
else
  SNAP_COUNT1="없음"
  SNAP_MD51="없음"
  if [ -n "$SNAP_AFTER1" ]; then
    SNAP_COUNT1="$(psql_q "$SNAPSHOT_DB" "SELECT COUNT(*) FROM votes")"
    SNAP_MD51="$(psql_q "$SNAPSHOT_DB" "$VOTES_MD5_SQL")"
  fi
  R20_WANT="$SNAPSHOT_DB 1행 · votes count=$START_COUNT · md5=$START_MD5 (검사 시작 때 $MEASURE_DB)"
  R20_SEEN="(행 수)=$SNAP_ROWS1 · (oid|template)=${SNAP_AFTER1:-없음} · votes count=$SNAP_COUNT1 · md5=$SNAP_MD51"
  [ "$SNAP_ROWS1" = "1" ] && [ "$SNAP_COUNT1" = "$START_COUNT" ] \
    && [[ "$START_MD5" =~ ^[0-9a-f]{32}$ ]] && [ "$SNAP_MD51" = "$START_MD5" ] && R20_GOOD=1
fi
if [ "$RESET1_OK" != "1" ]; then
  fail R20 "리셋 후 1학기 스냅샷 존재" "리셋 #1 exit=0 · $R20_WANT" \
    "리셋 실패로 판정 불가 ($RESET1_NOTE) · $R20_SEEN"
elif [ "$R20_GOOD" = "1" ]; then
  pass R20 "리셋 #1 exit=0 · $R20_SEEN — $([ "$SNAP_EXISTED" = "1" ] && echo "검사 시작 때 있던 oid 불변" || echo "검사 시작 때 $MEASURE_DB 와 같음")"
else
  fail R20 "리셋 후 1학기 스냅샷 존재" "리셋 #1 exit=0 · $R20_WANT" "$RESET1_NOTE · $R20_SEEN"
fi

# 행 R23: 리셋 후 kbo_db 에서 pg_stat_statements 조회 가능
R23_M1="$(m M1 r23)"
R23_N="$(printf '%s' "$R23_M1" | cut -d'|' -f1)"
R23_EXT="$(printf '%s' "$R23_M1" | cut -d'|' -f2)"
judge_m1 R23 "리셋 후 pg_stat_statements 조회" "SELECT count(*) FROM pg_stat_statements 가 정수 1개 · pg_extension 1행" \
  "$(ok '[[ "$R23_N" =~ ^[0-9]+$ ]] && [ "$R23_EXT" = "1" ]')" "count|pg_extension=$R23_M1"

# 행 R25: 템플릿은 VACUUM ANALYZE 된 상태
# - votes · users 각각 relpages = pg_relation_size/block_size (통계가 최종 크기 기준) · relallvisible = relpages · relpages>0
R25_M1="$(m M1 r25)"
R25_GOOD=1
R25_RELS=""
for row in $(printf '%s' "$R25_M1" | tr ';' ' '); do
  IFS=':' read -r _rel _pages _vis _size <<<"$row"
  R25_RELS="$R25_RELS$_rel,"
  if ! [[ "$_pages" =~ ^[0-9]+$ ]] || [ "$_pages" = "0" ] || [ "$_pages" != "$_vis" ] || [ "$_pages" != "$_size" ]; then
    R25_GOOD=0
  fi
done
[ "$R25_RELS" = "users,votes," ] || R25_GOOD=0
judge_m1 R25 "템플릿의 VACUUM ANALYZE 상태" \
  "users · votes 각각 relpages = pg_relation_size/block_size · relallvisible = relpages · relpages>0" \
  "$(ok '[ "$R25_GOOD" = "1" ]')" "relname:relpages:relallvisible:pg_relation_size/block_size=${R25_M1:-없음}"

# ──────────────────────────────────────────────
# (5) 더럽히기 — 리셋 #1 exit 0 이고 R3 이 맞았을 때만
# ──────────────────────────────────────────────
STEP5_DONE=0
NOT_JUDGED="리셋 #1 실패로 판정 불가 ($RESET1_NOTE · 1561 count=$C1561_M1) — 측정 DB 를 더럽히지 않으려고 더럽히기 · 리셋 #2 를 건너뜀"
DIRTY_1561=""
DIRTY_MD5=""
RC_RESET2=""
RESET2_NOTE="리셋 #2 미실행"
if [ "$R3_OK" = "1" ]; then
  PROBE_OBJ_ARMED=1
  DIRTY_OUT="$(psql_q "$MEASURE_DB" "
    DELETE FROM votes WHERE game_id = 1561 AND user_id BETWEEN 1 AND 100;
    INSERT INTO votes (game_id, player_id, user_id) SELECT 1561, 29, u FROM generate_series(200001, 200010) AS u;
    INSERT INTO votes (game_id, player_id, user_id)
      SELECT 1557, (SELECT MIN(player_id) FROM game_batters WHERE game_id = 1557), u FROM generate_series(200001, 200010) AS u;
    CREATE INDEX $PROBE_IDX ON votes(player_id, game_id);
    CREATE TABLE $PROBE_TBL(x int);
    SELECT 'ok'")"
  DIRTY_1561="$(psql_q "$MEASURE_DB" "SELECT COUNT(*) FROM votes WHERE game_id = 1561")"
  DIRTY_MD5="$(psql_q "$MEASURE_DB" "$VOTES_MD5_SQL")"
  echo "[실행] 더럽히기: $DIRTY_OUT · 1561 count=$DIRTY_1561 · votes md5=$DIRTY_MD5"
  STEP5_DONE=1

  # ── (6) 리셋 #2
  tree_snap pre2
  run_script reset2 "TEMPLATE_DB=$TEMPLATE_DB" "SNAPSHOT_DB=$SNAPSHOT_DB" -- "$RESET_SH"
  tree_snap post2
  RC_RESET2="$(rc_of reset2)"
  RESET2_NOTE="리셋 #2 $(script_note reset2)"
  echo "[실행] 리셋 #2 exit=$RC_RESET2 · $(sec_of_ms "$(ms_of reset2)")s"
  DBS_AFTER2="$(check_dbs "리셋 #2")"
  CONFIG_AFTER2="$(config_now)"
  wait_apps
  measure M2
fi
RESET2_OK=0
[ "$RC_RESET2" = "0" ] && RESET2_OK=1

# judge_m2 <행> <동작> <기대> <조건 결과 0|1> <실제> — 더럽히기 · 리셋 #2 exit 0 을 함께 요구한다
judge_m2() {
  if [ "$STEP5_DONE" != "1" ]; then
    fail "$1" "$2" "리셋 #1 · 더럽히기 · 리셋 #2 exit=0 · $3" "$NOT_JUDGED"
  elif [ "$RESET2_OK" = "1" ] && [ "$4" = "1" ]; then
    pass "$1" "$5"
  else
    fail "$1" "$2" "리셋 #2 exit=0 · $3" "$RESET2_NOTE · $5"
  fi
}

# ──────────────────────────────────────────────
# 행 R4: 더럽힌 뒤 리셋 #2 후에도 1561 = 200,000
# ──────────────────────────────────────────────
C1561_M2="$(m M2 c1561)"
judge_m2 R4 "더럽힌 뒤 리셋 #2 후 1561 투표 수" "더럽힌 1561 count≠200000 · 리셋 #2 후 1561 count=200000" \
  "$(ok '[ "$DIRTY_1561" != "200000" ] && [ "$C1561_M2" = "200000" ]')" \
  "더럽힌 1561 count=$DIRTY_1561 · 리셋 #2 후 1561 count=$C1561_M2"

# ──────────────────────────────────────────────
# 행 R6: 두 리셋의 1561 선수별 분포가 같다
# ──────────────────────────────────────────────
DIST_M2="$(m M2 dist)"
judge_m2 R6 "두 리셋의 1561 분포 동일" "M1 · M2 의 22행 분포 동일" \
  "$(ok '[ "$DIST_M1" = "$DIST_M2" ] && [ "$N_DIST_M1" = "22" ]')" \
  "M1=${DIST_M1:-없음} · M2=${DIST_M2:-없음}"

# ──────────────────────────────────────────────
# 행 R16: 시퀀스가 시드 직후 값이고 두 리셋에서 같다
# ──────────────────────────────────────────────
R16_M1="$(m M1 r16)"
R16_M2="$(m M2 r16)"
judge_m2 R16 "시퀀스 last_value" \
  "votes last_value|max(vote_id)|users last_value|max(user_id) = 1000000|1000000|300000|300000 · M1 = M2" \
  "$(ok '[ "$R16_M1" = "1000000|1000000|300000|300000" ] && [ "$R16_M1" = "$R16_M2" ] && [ "$RESET1_OK" = "1" ]')" \
  "M1=$R16_M1 · M2=$R16_M2"

# ──────────────────────────────────────────────
# 행 R17: 리셋이 실험 DDL 을 되돌린다
# ──────────────────────────────────────────────
R17_M2="$(m M2 r17probe)"
IDX_M1="$(m M1 r17idx)"
IDX_M2="$(m M2 r17idx)"
judge_m2 R17 "리셋이 probe DDL 을 되돌림" \
  "M2 의 $PROBE_IDX|$PROBE_TBL = 0|0 · votes 인덱스 정의 집합 M1 = M2" \
  "$(ok '[ "$R17_M2" = "0|0" ] && [ "$IDX_M1" = "$IDX_M2" ] && [ -n "$IDX_M1" ]')" \
  "probe 인덱스|테이블=$R17_M2 · 인덱스 M1=[$(idx_names M1)] M2=[$(idx_names M2)] · 정의 동일=$([ "$IDX_M1" = "$IDX_M2" ] && echo 예 || echo 아니오)"

# ──────────────────────────────────────────────
# 행 R18: 두 리셋의 votes 전체 내용이 같다
# ──────────────────────────────────────────────
MD5_M1="$(m M1 md5)"
MD5_M2="$(m M2 md5)"
judge_m2 R18 "두 리셋의 votes 지문 동일" "M1 md5 = M2 md5 · 더럽힌 md5 와 다름" \
  "$(ok '[ "$MD5_M1" = "$MD5_M2" ] && [ "$MD5_M1" != "$DIRTY_MD5" ] && [[ "$MD5_M1" =~ ^[0-9a-f]{32}$ ]]')" \
  "M1=$MD5_M1 · M2=$MD5_M2 · 더럽힌=$DIRTY_MD5"

# ──────────────────────────────────────────────
# 행 R19: 리셋은 템플릿 · 스냅샷을 다시 만들거나 지우지 않는다
# - 실행한 리셋마다 판정 (리셋 #2 를 건너뛰면 리셋 #1 만). 판정한 리셋이 모두 exit 0 이어야 통과
# ──────────────────────────────────────────────
PROBLEMS19="$DBS_AFTER1"
[ "$STEP5_DONE" = "1" ] && PROBLEMS19="$PROBLEMS19${DBS_AFTER2:-}"
SCOPE19="리셋 #1$([ "$STEP5_DONE" = "1" ] && echo " · #2" || echo " (리셋 #2 미실행)")"
WANT19="$SCOPE19 exit=0 · 그 후 $TEMPLATE_DB · $SNAPSHOT_DB 각 pg_database 1행 · oid 리셋 전과 같음"
SEEN19="${PROBLEMS19:- 템플릿 · 스냅샷 각 1행 · oid 불변}"
if [ "$RESET1_OK" != "1" ]; then
  fail R19 "템플릿 · 스냅샷 불변" "$WANT19" "리셋 실패로 판정 불가 ($RESET1_NOTE) ·$SEEN19"
elif [ "$STEP5_DONE" = "1" ] && [ "$RESET2_OK" != "1" ]; then
  fail R19 "템플릿 · 스냅샷 불변" "$WANT19" "리셋 실패로 판정 불가 ($RESET2_NOTE) ·$SEEN19"
elif [ -z "$PROBLEMS19" ]; then
  pass R19 "$SCOPE19 exit=0 · 그 후 $TEMPLATE_DB · $SNAPSHOT_DB 각 1행 · oid 불변"
else
  fail R19 "템플릿 · 스냅샷 불변" "$WANT19" "$RESET1_NOTE ·$PROBLEMS19"
fi

# ──────────────────────────────────────────────
# 행 R22: 리셋은 짧게 끝난다
# ──────────────────────────────────────────────
if [ "$STEP5_DONE" = "1" ]; then
  MS22="$(ms_of reset2)"
  SEC22="$(sec_of_ms "$MS22")"
  if [ "$RESET2_OK" = "1" ] && [ "$MS22" -le $((RESET_MAX_SEC * 1000)) ]; then
    pass R22 "리셋 #2 ${SEC22}s ≤ ${RESET_MAX_SEC}s"
  else
    fail R22 "리셋 시간" "리셋 #2 exit=0 · 경과 ≤ ${RESET_MAX_SEC}s" "$RESET2_NOTE · 경과 ${SEC22}s"
  fi
else
  fail R22 "리셋 시간" "리셋 #2 exit=0 · 경과 ≤ ${RESET_MAX_SEC}s" \
    "$NOT_JUDGED · (참고: 리셋 #1 경과 $(sec_of_ms "$(ms_of reset1)")s)"
fi

# ──────────────────────────────────────────────
# 행 R24: 리셋은 override 구성을 바꾸지 않는다
# - 실행한 리셋마다 판정 (리셋 #2 를 건너뛰면 리셋 #1 만). 판정한 리셋이 모두 exit 0 이어야 통과
# ──────────────────────────────────────────────
WANT24="$EXPECTED_PG_LIMITS|$EXPECTED_SB"
BEFORE24="$LIMITS0|$SB0"
PROBLEMS24=()
[ "$BEFORE24" = "$WANT24" ] || PROBLEMS24+=("리셋 전=$BEFORE24")
[ "$CONFIG_AFTER1" = "$WANT24" ] || PROBLEMS24+=("리셋 #1 후=$CONFIG_AFTER1")
if [ "$STEP5_DONE" = "1" ] && [ "${CONFIG_AFTER2:-}" != "$WANT24" ]; then PROBLEMS24+=("리셋 #2 후=${CONFIG_AFTER2:-없음}"); fi
SCOPE24="리셋 #1$([ "$STEP5_DONE" = "1" ] && echo " · #2" || echo " (리셋 #2 미실행)")"
WANT24_TEXT="$SCOPE24 exit=0 · 리셋 전 · 그 후 kbo-postgres NanoCpus Memory|SHOW shared_buffers = $WANT24"
SEEN24="$([ "${#PROBLEMS24[@]}" = "0" ] && echo "리셋 전 · 후 모두 $WANT24" || printf '%s / ' "${PROBLEMS24[@]}" | sed 's# / $##')"
if [ "$RESET1_OK" != "1" ]; then
  fail R24 "override 구성 불변" "$WANT24_TEXT" "리셋 실패로 판정 불가 ($RESET1_NOTE) · $SEEN24"
elif [ "$STEP5_DONE" = "1" ] && [ "$RESET2_OK" != "1" ]; then
  fail R24 "override 구성 불변" "$WANT24_TEXT" "리셋 실패로 판정 불가 ($RESET2_NOTE) · $SEEN24"
elif [ "${#PROBLEMS24[@]}" = "0" ]; then
  pass R24 "$SCOPE24 exit=0 · 리셋 전 · 후 NanoCpus Memory|shared_buffers = $WANT24"
else
  fail R24 "override 구성 불변" "$WANT24_TEXT" "$SEEN24"
fi

# ──────────────────────────────────────────────
# 행 R21: 스냅샷이 없으면 리셋 전 kbo_db 상태로 만들고, 있으면 건너뛴다
# - SNAPSHOT_DB=kbo_prep3_probe_snap (없음) 으로 리셋 2회. 리셋 #2 까지 성공했을 때만 kbo_db 를 다시 더럽힌다
# ──────────────────────────────────────────────
if [ "$STEP5_DONE" != "1" ]; then
  fail R21 "스냅샷 확보 · 건너뜀" \
    "probe 스냅샷 1회차 생성(votes md5 = 리셋 전 kbo_db) · 2회차 oid 불변 · 정리 후 없음" "$NOT_JUDGED"
elif [ "$RESET2_OK" != "1" ]; then
  fail R21 "스냅샷 확보 · 건너뜀" \
    "probe 스냅샷 1회차 생성(votes md5 = 리셋 전 kbo_db) · 2회차 oid 불변 · 정리 후 없음" \
    "리셋 #2 실패로 판정 불가 ($RESET2_NOTE) — kbo_db 를 더 더럽히지 않음"
else
  psql_q "$MEASURE_DB" "DELETE FROM votes WHERE game_id = 1561 AND user_id BETWEEN 1 AND 50" >/dev/null
  PRE21_MD5="$(psql_q "$MEASURE_DB" "$VOTES_MD5_SQL")"
  run_script r21a "TEMPLATE_DB=$TEMPLATE_DB" "SNAPSHOT_DB=$PROBE_SNAP" -- "$RESET_SH"
  OID21A="$(db_oid "$PROBE_SNAP" | cut -d'|' -f1)"
  MD521A="없음"
  [ -n "$OID21A" ] && MD521A="$(psql_q "$PROBE_SNAP" "$VOTES_MD5_SQL")"
  run_script r21b "TEMPLATE_DB=$TEMPLATE_DB" "SNAPSHOT_DB=$PROBE_SNAP" -- "$RESET_SH"
  OID21B="$(db_oid "$PROBE_SNAP" | cut -d'|' -f1)"
  C1561_21="$(psql_q "$MEASURE_DB" "SELECT COUNT(*) FROM votes WHERE game_id = 1561")"
  wait_apps
  drop_probe_snap
  LEFT21="$(db_exists "$PROBE_SNAP")"
  if [ "$(rc_of r21a)" = "0" ] && [ "$(rc_of r21b)" = "0" ] && [ -n "$OID21A" ] \
     && [ "$MD521A" = "$PRE21_MD5" ] && [ "$OID21B" = "$OID21A" ] && [ "$LEFT21" = "0" ]; then
    pass R21 "1회차 probe 생성 (votes md5 $MD521A = 리셋 전 kbo_db) · 2회차 oid $OID21B 불변 · 정리 후 없음 · kbo_db 1561=$C1561_21"
  else
    fail R21 "스냅샷 확보 · 건너뜀" \
      "두 리셋 exit=0 · 1회차 후 $PROBE_SNAP votes md5 = 리셋 전 kbo_db md5($PRE21_MD5) · 2회차 후 oid 불변 · 정리 후 없음" \
      "1회차 $(script_note r21a) · 2회차 $(script_note r21b) · probe oid ${OID21A:-없음} → ${OID21B:-없음} · probe md5=$MD521A · 정리 후 존재=$LEFT21 · kbo_db 1561=$C1561_21"
  fi
fi

# ──────────────────────────────────────────────
# 행 R27: 리셋은 작업 트리에 파일을 남기거나 다시 쓰지 않는다
# - 리셋 #1 직전 ↔ 직후, 리셋 #2 직전 ↔ 직후를 각각 비교한다 (R26 · R21 의 리셋은 비교 구간 밖)
# - 경로마다 상태 코드 · mtime · 크기를 비교한다 (새 경로 · 사라진 경로 · 다시 쓴 경로 0)
# - 실행한 리셋마다 판정 (리셋 #2 를 건너뛰면 리셋 #1 만). 판정한 리셋이 모두 exit 0 이어야 통과
# ──────────────────────────────────────────────
PROBLEMS27="$(tree_diff pre1 post1 "리셋 #1")"
[ "$STEP5_DONE" = "1" ] && PROBLEMS27="$PROBLEMS27$(tree_diff pre2 post2 "리셋 #2")"
SCOPE27="리셋 #1$([ "$STEP5_DONE" = "1" ] && echo " · #2" || echo " (리셋 #2 미실행)")"
WANT27="$SCOPE27 exit=0 · 각 리셋 직전 · 직후 git status --porcelain --untracked-files=all 의 경로별 상태 · mtime · 크기 동일 (추가 · 사라짐 · 다시 씀 0)"
SEEN27="${PROBLEMS27:- 각 리셋 직전 · 직후 작업 트리 동일 (리셋 #1 직전 $(wc -l <"$WORK_DIR/pre1.tree" | tr -d ' ')줄)}"
if [ "$RESET1_OK" != "1" ]; then
  fail R27 "리셋 후 작업 트리 불변" "$WANT27" "리셋 실패로 판정 불가 ($RESET1_NOTE) ·$SEEN27"
elif [ "$STEP5_DONE" = "1" ] && [ "$RESET2_OK" != "1" ]; then
  fail R27 "리셋 후 작업 트리 불변" "$WANT27" "리셋 실패로 판정 불가 ($RESET2_NOTE) ·$SEEN27"
elif [ -z "$PROBLEMS27" ]; then
  pass R27 "$SCOPE27 exit=0 ·$SEEN27"
else
  fail R27 "리셋 후 작업 트리 불변" "$WANT27" "$PROBLEMS27"
fi

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
finish
