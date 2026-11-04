#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-4 인수 검사 — run_experiment.sh 실행 · 산출물 · lock · k6 판정 (명세표 행 R1–R47, R9a, R11a, R32b, K1)
#
# 사용법:  bash perf/checks/prep4_run.sh
# 전제:    perf/.experiment.lock 이 없다. docker 데몬이 응답한다. 저장소 루트에 .env 가 있다.
#          curl · git · k6 · node · timeout · sha256sum 이 있다 (node 는 JSON · CSV 판정용).
#          override 구성(bash perf/scripts/compose.sh up …)으로 postgres · app-1 · app-2 · nginx · redis 가 실행 중이다.
#          kbo_db 가 있고 TEMPLATE_DB 가 템플릿(datistemplate)으로 있다.
#          이 검사의 fixture 경로(perf/pg/_prep4_probe.conf · perf/sql/experiments/_prep4_*.sql · perf/bases/_prep4_*.list),
#          출력 경로(perf/results/_smoke/_prep4_* — R47 의 _smoke/_prep4_badurl 포함 · perf/results/_prep4_probe ·
#          perf/results/_prep4_fail · perf/results/_prep4_badurl), R47 ID 의 자기 적용물(perf/pg/_prep4_badurl.conf · perf/sql/experiments/_prep4_badurl.sql),
#          Redis 키 prep4:probe 가 없다.
# 환경변수 (기본값):
#   PG_USER=kbo_user                컨테이너 안 psql 사용자
#   APP_URL=http://localhost        nginx 주소 (/check/db · K1 의 /health)
#   APP_WAIT=60                     앱이 /check/db 200 을 낼 때까지 기다리는 최대 시간(초)
#   TEMPLATE_DB=kbo_perf_template   리셋 원본 템플릿 DB
#   RUN_TIMEOUT=600                 smoke 실행 1회의 상한(초) — 넘으면 TERM (정상 smoke 는 약 1.5–2분)
#   REFUSE_TIMEOUT=300              거부 행(R1–R9a · R11a) 실행 1회의 상한(초)
#   R10_TIMEOUT=60                  행 R10(본 측정 거부)의 상한(초)
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 행:   거부      R1 --base 없음 · R2 경로 문자 ID · R3 --test mixed · R4 --test bogus · R5 REDIS_ENABLED 값 ·
#                 R6 기준 목록 없음 · R7 목록 항목 파일 없음 · R8 허용 위치 밖 항목 · R9 conf 2개 · R9a 이중 적용 ·
#                 R10 커밋 안 된 변경이면 본 측정 거부 · R11 거부는 상태 불변 · R11a lock 이 있으면 거부 · 그 lock 보존
#       pgss SQL  R12 kbo_db 쿼리 남김 · R13 다른 DB 쿼리 거름 · R14 필요한 열
#       동시 실행 R15 하나만 진행 · R16 진 쪽이 lock 을 지우지 않음 · R17 끝나면 lock 없음
#       F1        R18 산출물 6종 + manifest · R19 본 결과 폴더 없음 · R20 적용 목록 순서 · R21 CRLF 목록 ·
#                 R22 DDL 적용 · R23 conf 반영 · R24 postgres 재생성 · R25 1561 = 200,000 · R26 dirty 기록 ·
#                 R27 REDIS_ENABLED=false 로 앱 재생성 · R28 Redis 비움 · R29 .env 불변 · R30 모니터링 정지 ·
#                 R31 모니터링 복구 · R32 회차 health · R32b 정상 회차는 실패율 0 과 함께 유효 · R33 k6 요약 ·
#                 R34 회차별 pgss · R35 wait_event · R36 docker stats · R37 pg_stat_io · R38 EXPLAIN · R39 샘플러 정리
#       k6 판정   K1 형태가 틀린 응답은 실패로 센다
#       무효 회차 R47 응답 실패율이 1% 를 넘는 회차는 무효로 남는다 (R32b 와 짝 — 계획 §13)
#       실패 실행 R40 lock 삭제 · R41 모니터링 · 앱 복구 · R42 완료로 표시 안 함
#       smoke #2  R43 기존 산출물 불변 · R44 빈 기준 목록 · R45 리셋이 DDL 을 되돌림 · R46 작업 트리 불변
#
# 주의: 컨테이너와 kbo_db 를 실제로 바꾼다 (리셋 · postgres · app 재생성). 순서 (계획 §6):
#         ① 시작 상태 기록 (kbo_db oid · 컨테이너 StartedAt · prometheus · grafana 상태 · .env sha256 · mtime · Redis 키 SET)
#         ② fixture 배치 (perf/pg · perf/sql/experiments · perf/bases — 없는 디렉터리는 만들고 정리 때 비었으면 지운다)
#         ③ 거부 행 R1–R11a ④ pgss SQL R12–R14 ⑤ 동시 smoke 2개 R15–R39 (R32b 포함) ⑥ K1 (k6 직접)
#         ⑥-2 R47 무효 회차 smoke (계획 §13 배치: K1 뒤 · 실패 실행 앞) ⑦ 실패 실행 R40–R42
#         ⑧ fixture 제거 → smoke #2 (--base E0) R43–R46 → R29 (.env 는 모든 실행이 끝난 뒤 비교)
#       run_experiment.sh 는 `bash perf/scripts/run_experiment.sh …` 를 저장소 루트에서 `timeout` 으로 감싸 부르고,
#       PG_CONF · 자원 제한 6개 · REDIS_ENABLED · VUS · DURATION · WARMUP · URL · SMOKE* · SUMMARY_PATH 를 지운 뒤
#       행이 정한 값만 넣는다 (기본값 판정 — R27 · R33).
#       실패 실행용 목록은 perf/bases/_prep4_fail.list → sql/experiments/_prep4_fail_base.sql(SELECT 1/0;) 이다.
#         ID _prep4_fail 의 자기 적용물(perf/sql/experiments/_prep4_fail.sql)과 같은 경로를 목록에 넣으면
#         R9a(이중 적용 거부)에 먼저 걸려 R40 이 "도중 실패"를 보지 못한다 — 그래서 목록 항목 이름을 _fail_base 로 둔다.
#       pgss SQL(R12–R14)은 `psql -X --csv -v ON_ERROR_STOP=1 -d kbo_db < perf/sql/snapshot_stats.sql` 로 실행해
#         첫 줄을 헤더로 본다 (SELECT 면 --csv 가, COPY … TO STDOUT CSV HEADER 면 SQL 이 헤더를 낸다).
#       F1 · F2 산출물은 node 판정기(WORK_DIR/judge.js)로 읽는다. manifest 형식 해석:
#         applies[].sha256 = 소문자 hex 64자, git.commit = HEAD 의 앞부분(7자 이상), git.status = 문자열 또는 배열,
#         show.<이름>.setting = SHOW 출력 형태(예 6MB), *_count 는 숫자 또는 숫자 문자열,
#         redis_enabled.requested = false|"false", app_env.<앱> = "false"|"REDIS_ENABLED=false",
#         init_log.<앱> = false|0|"0"|"false" (기동 로그에 'Vote 초기화 완료' 없음), health_* = "ok"|true,
#         running_containers = 컨테이너 이름 배열 또는 문자열.
#         k6_summary.json 의 지표는 최상위(<이름>) 또는 k6 원형(metrics.<이름>.values) 중 있는 쪽을 본다.
#         wait_events.csv 의 샘플 시각 열 = 이름이 ts · *time* · *sampled* · *_at 인 첫 열.
#       계획 §11 보강 (게이트 2):
#         R22 · R23 은 manifest 자기 보고와 함께, 동시 smoke 직후(다음 run_experiment 실행 전) kbo_db 를 직접 조회한
#           pg_indexes(votes 의 _prep4_probe_vidx 1행) · SHOW work_mem(= 6MB) 이 둘 다 맞아야 통과한다.
#         R30 은 manifest running_containers 와 함께, 동시 smoke 가 도는 동안 0.5초마다 폴링한 prometheus · grafana 상태에서
#           둘 다 exited 인 표본이 1개 이상이어야 통과한다. 검사 시작 때 둘 다 running 이 아니면 정지를 관측할 수 없어 판정 불가(실패)다.
#         R32 는 runs[].k6_exit = 0 (숫자 또는 "0") 도 본다.
#       계획 §13 보강 (게이트 5): 계약 runs[].ranking_failed_rate = 그 회차 k6 요약의 ranking_failed.rate (요약이 없으면 null),
#         회차 valid = health 전후 ok · k6 exit 0 · ranking_failed_rate ≤ 0.01 (null 이면 무효).
#         ranking_failed_rate 는 숫자 또는 숫자 문자열로 읽는다. valid 는 JSON true/false 그대로 본다.
#         R32b 는 F1 의 runs[] 마다 ranking_failed_rate = 0 · valid = true (R32 는 그대로 둔다).
#         R47 은 `URL=$APP_URL/health`(기본 http://localhost/health — 200 이지만 랭킹 형태가 아님)를 그 실행에만 넘겨
#           `_prep4_badurl --base E0 --smoke` 를 돌리고, exit 0 · stderr 에 '무효 회차' · manifest status=completed ·
#           runs 3개 모두 valid=false · 각 ranking_failed_rate=1 · 각 k6_exit=0 을 본다. 출력은 _smoke/_prep4_badurl/ 아래 1개.
#       판정 가능 조건 — 거부 행이 맞는 사유로 거부되지 않았으면 R11 은 그 호출을 "거부 미확인"으로 실패 처리한다.
#         F1 행(R18–R39 · R32b)은 이긴 실행이 exit 0 이고 F1 폴더가 정확히 1개일 때만, R41 · R42 는 R40 의 'division by zero' 가
#         보일 때만, R46 은 smoke #2 가 exit 0 일 때만, R47 은 그 실행이 exit 0 이고 _smoke/_prep4_badurl 아래 폴더가
#         정확히 1개 · 그 안에 manifest.json 이 있을 때만 통과할 수 있다 (실행이 일어나지 않은 채 통과하지 않게).
#       trap 정리: 이 검사가 만든 fixture 파일 · 디렉터리(비었을 때), Redis 키 prep4:probe,
#         perf/results/_smoke/_prep4_* 출력(R47 의 _smoke/_prep4_badurl 포함 — 전제에서 없음을 확인했다),
#         행 R11a 에서 이 검사가 만든 lock(내용 prep4-check 그대로일 때)만 지운다. 그 밖의 lock 은 건드리지 않는다.
#         perf/results/_prep4_probe/ 는 검사 시작 때 없었을 때(전제로 확인)만 — 행 R10 의 본 측정이 만들었으면 — 지운다.
#         R30 폴러가 남아 있으면 멈춘다.
#       trap 정리의 맨 끝(모든 판정 뒤) — 환경 복구 (계획 §12-3, 전제 통과 뒤 시작 상태 기록부터 무장):
#         측정 상태(probe conf · REDIS_ENABLED=false 로 재생성된 앱 · 옛 app IP 를 쥔 nginx)로 남으면 뒤따르는 검사가 실패하므로
#         PG_CONF=base 로 `bash perf/scripts/compose.sh up -d --wait --force-recreate --no-deps postgres`
#         → REDIS_ENABLED · PG_CONF · 자원 제한 등을 환경에서 지우고(.env · 기본값) `… up -d --force-recreate --no-deps app-1 app-2`
#         → `… restart nginx` → 두 앱 확인(컨테이너 안 /health 대기 → nginx 경유 /check/db 6회 app-1 · app-2).
#         perf/.experiment.lock 이 남아 있으면 건너뛴다. 실패해도 판정 · exit 코드는 바꾸지 않고 경고만 출력한다.
#         그래도 postgres 가 _prep4_probe.conf 를 마운트한 채 남았으면 되돌리는 명령을 경고로 출력한다 (실행하지 않는다).
#       이 검사의 임시 파일은 전부 WORK_DIR(mktemp, 저장소 밖)에 둔다.
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../scripts/lib.sh
source "$ROOT_DIR/perf/scripts/lib.sh"

RUN_TIMEOUT="${RUN_TIMEOUT:-600}"
REFUSE_TIMEOUT="${REFUSE_TIMEOUT:-300}"
R10_TIMEOUT="${R10_TIMEOUT:-60}"

RUN_SH="perf/scripts/run_experiment.sh"
RANKING_JS="perf/k6/ranking.js"
SNAPSHOT_SQL="perf/sql/snapshot_stats.sql"

PROBE_ID="_prep4_probe"
BASE_ID="_prep4_base"
FAIL_ID="_prep4_fail"
BADURL_ID="_prep4_badurl"
SMOKE_ROOT="perf/results/_smoke"
PROBE_SMOKE_DIR="$SMOKE_ROOT/$PROBE_ID"
FAIL_SMOKE_DIR="$SMOKE_ROOT/$FAIL_ID"
BADURL_SMOKE_DIR="$SMOKE_ROOT/$BADURL_ID"   # R47 출력 — trap 정리의 _smoke/_prep4_* 에 들어간다
PROBE_MAIN_DIR="perf/results/$PROBE_ID"

# fixture (저장소 기준 경로)
FX_CONF="perf/pg/$PROBE_ID.conf"
FX_BASE_SQL="perf/sql/experiments/${PROBE_ID}_base.sql"
FX_ID_SQL="perf/sql/experiments/$PROBE_ID.sql"
FX_BASE_LIST="perf/bases/$BASE_ID.list"
FX_FAIL_SQL="perf/sql/experiments/${FAIL_ID}_base.sql"
FX_FAIL_LIST="perf/bases/$FAIL_ID.list"
FX_R7_LIST="perf/bases/_prep4_r7.list"
FX_R8_LIST="perf/bases/_prep4_r8.list"
FX_R9_LIST="perf/bases/_prep4_r9.list"
FX_R9A_LIST="perf/bases/_prep4_r9a.list"

REDIS_KEY="prep4:probe"
LOCK_MARK="prep4-check"
SAMPLER_APP="perf_sampler"
EXPECTED_URL="http://localhost/api/vote/1561/ranking?limit=5"
MON_CONTAINERS=(kbo-prometheus kbo-grafana)
STATE_CONTAINERS=(kbo-postgres kbo-app-1 kbo-app-2)

# run_experiment 호출 전에 지우는 환경변수 (CLEAR_VARS + 측정 파라미터)
RUN_CLEAR=("${CLEAR_VARS[@]}" REDIS_ENABLED VUS DURATION WARMUP URL SMOKE SMOKE_VUS SMOKE_DURATION SMOKE_WARMUP SUMMARY_PATH)

# ──────────────────────────────────────────────
# 정리 (trap)
# ──────────────────────────────────────────────
WORK_DIR="$(mktemp -d)"
CREATED_FILES=()
CREATED_DIRS=()
BG_PIDS=()
OUR_LOCK_ARMED=0
REDIS_KEY_ARMED=0
SMOKE_OUT_ARMED=0
PROBE_MAIN_ARMED=0
MON_POLL_PID=""
ENV_RESTORE_ARMED=0

# restore_env — 측정 상태로 남은 컨테이너를 기본 구성으로 되돌린다 (trap 정리 끝, 판정 없음 · 실패는 경고하고 1)
#   PG_CONF=base 로 postgres 재생성 → .env 값(REDIS_ENABLED 등을 환경에서 지움)으로 app-1 · app-2 재생성 → nginx 재시작
#   → 두 앱 확인(컨테이너 안 /health 대기 후 nginx 경유 /check/db 6회).
#   perf/.experiment.lock 이 있으면 다른 측정이 진행 중일 수 있어 아무것도 하지 않는다.
restore_env() {
  if [ -e "$LOCK_FILE" ]; then
    echo "[정리] 경고: $LOCK_FILE 가 있어 환경 복구를 건너뛴다 (측정 중일 수 있음)" >&2
    return 1
  fi
  echo "[정리] 환경 복구 — postgres(PG_CONF=base) · app-1 · app-2(.env 값) 재생성 · nginx 재시작" >&2
  (
    for v in "${RUN_CLEAR[@]}"; do unset "$v"; done
    export PG_CONF=base
    compose_do up -d --wait --force-recreate --no-deps postgres || { echo "[정리] 경고: postgres 재생성 실패" >&2; exit 1; }
    compose_do up -d --force-recreate --no-deps app-1 app-2 || { echo "[정리] 경고: app-1 · app-2 재생성 실패" >&2; exit 1; }
    compose_do restart nginx || { echo "[정리] 경고: nginx 재시작 실패" >&2; exit 1; }
  ) || return 1
  wait_apps_listen
  if ! verify_apps >&2; then
    echo "[정리] 경고: 복구 뒤 두 앱 확인 실패" >&2
    return 1
  fi
}

# remove_fixtures — 이 검사가 만든 fixture 파일을 지우고, 만든 디렉터리는 비었을 때만 지운다 (여러 번 불러도 된다)
remove_fixtures() {
  local f i
  for f in ${CREATED_FILES[@]+"${CREATED_FILES[@]}"}; do rm -f -- "$ROOT_DIR/$f"; done
  CREATED_FILES=()
  for ((i = ${#CREATED_DIRS[@]} - 1; i >= 0; i--)); do
    rmdir -- "$ROOT_DIR/${CREATED_DIRS[$i]}" 2>/dev/null || true
  done
}

cleanup() {
  local rc=$? p d
  for p in ${BG_PIDS[@]+"${BG_PIDS[@]}"}; do
    if kill -0 "$p" 2>/dev/null; then
      echo "[정리] 아직 실행 중인 run_experiment(pid $p)를 멈춘다" >&2
      kill "$p" 2>/dev/null || true
      wait "$p" 2>/dev/null || true
    fi
  done
  if [ -n "$MON_POLL_PID" ] && kill -0 "$MON_POLL_PID" 2>/dev/null; then
    kill "$MON_POLL_PID" 2>/dev/null || true
    wait "$MON_POLL_PID" 2>/dev/null || true
  fi
  if [ "$OUR_LOCK_ARMED" = "1" ] && [ -f "$LOCK_FILE" ] \
     && [ "$(tr -d '\r' <"$LOCK_FILE" 2>/dev/null)" = "$LOCK_MARK" ]; then
    rm -f -- "$LOCK_FILE"
  fi
  remove_fixtures
  if [ "$REDIS_KEY_ARMED" = "1" ]; then
    docker exec kbo-redis redis-cli DEL "$REDIS_KEY" >/dev/null 2>&1 || true
  fi
  if [ "$SMOKE_OUT_ARMED" = "1" ]; then
    for d in "$ROOT_DIR/$SMOKE_ROOT"/_prep4_*; do
      [ -e "$d" ] && rm -rf -- "$d"
    done
  fi
  if [ "$PROBE_MAIN_ARMED" = "1" ] && [ -e "$ROOT_DIR/$PROBE_MAIN_DIR" ]; then
    echo "[정리] $PROBE_MAIN_DIR 를 지운다 (검사 시작 때 없었다)" >&2
    rm -rf -- "${ROOT_DIR:?}/$PROBE_MAIN_DIR"
  fi
  # 환경 복구 — 모든 판정 뒤 (판정 · exit 코드는 바꾸지 않는다, 실패는 경고만)
  if [ "$ENV_RESTORE_ARMED" = "1" ]; then
    restore_env || echo "[정리] 경고: 환경 복구가 끝까지 되지 않았다 (판정 · exit 코드는 그대로)" >&2
  fi
  if docker inspect -f '{{range .Mounts}}{{.Source}}{{"\n"}}{{end}}' kbo-postgres 2>/dev/null | grep -qF "$PROBE_ID.conf"; then
    echo "[정리] 경고: kbo-postgres 가 $FX_CONF 를 마운트한 채 남았다 (fixture 는 지웠다). 되돌리는 명령:" >&2
    echo "        bash perf/scripts/compose.sh up -d --wait --force-recreate --no-deps postgres" >&2
    echo "        bash perf/scripts/compose.sh up -d --force-recreate --no-deps app-1 app-2" >&2
    echo "        bash perf/scripts/compose.sh restart nginx" >&2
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

# native_path <경로> — Windows(Git Bash)면 cygpath -m 으로 바꾼다 (k6 · node 는 네이티브 프로그램). Linux 는 그대로
native_path() {
  if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi
}

# sha_of <저장소 기준 경로> — sha256 (소문자 hex)
sha_of() { sha256sum -- "$ROOT_DIR/$1" | cut -d' ' -f1; }

# run_exp <이름> <timeout 초> [env 할당...] -- <run_experiment 인자...>
#   RUN_CLEAR 를 지우고 할당한 값만 넣어 저장소 루트에서 `timeout <초> bash perf/scripts/run_experiment.sh …` 를 실행한다.
#   stdout → $WORK_DIR/<이름>.out, stderr → <이름>.err, 종료 코드 → <이름>.rc (124 = timeout)
run_exp() {
  local name="$1" to="$2"; shift 2
  local assigns=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do assigns+=("$1"); shift; done
  shift
  local unset_args=() v rc=0
  for v in "${RUN_CLEAR[@]}"; do unset_args+=("-u" "$v"); done
  (cd "$ROOT_DIR" && env "${unset_args[@]}" ${assigns[@]+"${assigns[@]}"} timeout -k 15 "$to" bash "$RUN_SH" "$@") \
    >"$WORK_DIR/$name.out" 2>"$WORK_DIR/$name.err" || rc=$?
  echo "$rc" >"$WORK_DIR/$name.rc"
}

# err_has <이름> <문자열> — run_exp stderr 에 문자열이 있으면 0
err_has() { tr -d '\r' <"$WORK_DIR/$1.err" | grep -qF -- "$2"; }

# script_note <이름> — "exit=<rc> · stderr: <마지막 5줄>"
script_note() { printf 'exit=%s · stderr: %s' "$(rc_of "$1")" "$(err_of "$1")"; }

# db_oid_of <name> — pg_database oid (없으면 빈 문자열)
db_oid_of() { psql_q postgres "SELECT oid FROM pg_database WHERE datname = '$1'"; }

# started_at <컨테이너> — State.StartedAt (없으면 "없음")
started_at() { docker inspect -f '{{.State.StartedAt}}' "$1" 2>/dev/null | tr -d '\r' || echo "없음"; }

# cstatus <컨테이너> — State.Status (없으면 "없음")
cstatus() { docker inspect -f '{{.State.Status}}' "$1" 2>/dev/null | tr -d '\r' || echo "없음"; }

# mon_state — "kbo-prometheus=<상태> kbo-grafana=<상태>"
mon_state() {
  local c out=""
  for c in "${MON_CONTAINERS[@]}"; do out="$out$c=$(cstatus "$c") "; done
  printf '%s' "${out% }"
}

# lock_state — "있음(<내용>)" | "없음"
lock_state() {
  if [ -e "$LOCK_FILE" ]; then printf '있음(%s)' "$(tr -d '\r' <"$LOCK_FILE" 2>/dev/null | head -c 80 | tr '\n' ' ')"; else printf '없음'; fi
}

# state_snap <이름> — R11 비교용 상태: lock · kbo_db oid · 컨테이너 StartedAt · 모니터링 상태 (+ perf/ 아래 디렉터리 목록)
state_snap() {
  local c
  {
    echo "lock=$([ -e "$LOCK_FILE" ] && echo 있음 || echo 없음)"
    echo "kbo_db_oid=$(db_oid_of "$MEASURE_DB")"
    for c in "${STATE_CONTAINERS[@]}"; do echo "$c.StartedAt=$(started_at "$c")"; done
    for c in "${MON_CONTAINERS[@]}"; do echo "$c.Status=$(cstatus "$c")"; done
  } >"$WORK_DIR/$1.state"
  (cd "$ROOT_DIR" && find perf -type d 2>/dev/null | LC_ALL=C sort) >"$WORK_DIR/$1.dirs"
}

# state_diff <기준> <비교> [lock 제외 1|0] — 달라진 상태와 새 디렉터리 (같으면 빈 문자열)
state_diff() {
  local changed newdirs out=""
  changed="$(LC_ALL=C awk -F'=' -v skiplock="${3:-0}" '
      NR == FNR { a[$1] = $0; next }
      skiplock == "1" && $1 == "lock" { next }
      a[$1] != $0 { print a[$1] " → " $0 }' "$WORK_DIR/$1.state" "$WORK_DIR/$2.state" | paste -sd',' -)"
  newdirs="$(LC_ALL=C comm -13 "$WORK_DIR/$1.dirs" "$WORK_DIR/$2.dirs" | paste -sd',' -)"
  [ -n "$changed" ] && out="$out 상태 [$changed];"
  [ -n "$newdirs" ] && out="$out 새 폴더 [$newdirs];"
  printf '%s' "$out"
}

# subdirs <저장소 기준 디렉터리> — 바로 아래 디렉터리(저장소 기준 경로, 정렬). 없으면 빈 출력
subdirs() {
  [ -d "$ROOT_DIR/$1" ] || return 0
  (cd "$ROOT_DIR" && find "$1" -mindepth 1 -maxdepth 1 -type d | LC_ALL=C sort)
}

# count_lines <문자열> — 빈 문자열이면 0
count_lines() { printf '%s' "$1" | grep -c '' || true; }

# tree_snap / tree_diff — 작업 트리 상태 기록 · 비교 (출처: perf/checks/prep3_reset.sh R27)
#   tree_snap <이름>: git status --porcelain --untracked-files=all -z 의 경로마다 "<상태 코드> <경로><TAB><mtime 크기>"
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

#   tree_diff <전> <후> <구간 이름>: 추가 · 사라짐 · 다시 씀 (같으면 빈 문자열)
tree_diff() {
  local rc_a rc_b added removed rewritten out=""
  rc_a="$(cat "$WORK_DIR/$1.tree.rc")"
  rc_b="$(cat "$WORK_DIR/$2.tree.rc")"
  if [ "$rc_a" != "0" ] || [ "$rc_b" != "0" ]; then
    printf ' %s git status 실패 (전 exit=%s · 후 exit=%s);' "$3" "$rc_a" "$rc_b"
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

# dir_snap <저장소 기준 디렉터리> <파일> — 그 아래 파일마다 "<경로> <sha256> <mtime> <크기>" (정렬)
dir_snap() {
  : >"$2"
  [ -d "$ROOT_DIR/$1" ] || return 0
  (cd "$ROOT_DIR" && find "$1" -type f | LC_ALL=C sort | while IFS= read -r f; do
    printf '%s %s %s\n' "$f" "$(sha256sum -- "$f" | cut -d' ' -f1)" "$(stat -c '%y %s' -- "$f")"
  done) >"$2"
}

# ──────────────────────────────────────────────
# 판정기 (node) — manifest · k6 요약 · CSV 를 읽어 "ok<TAB>요약" 또는 "ng<TAB>실제" 를 출력한다
# ──────────────────────────────────────────────
cat >"$WORK_DIR/judge.js" <<'JS'
const fs = require("fs");
const path = require("path");

const out = (ok, msg) =>
  process.stdout.write((ok ? "ok" : "ng") + "\t" + String(msg).replace(/[\t\r\n]+/g, " ").slice(0, 900));
const readJSON = (p) => JSON.parse(fs.readFileSync(p, "utf8"));
const man = (dir) => readJSON(path.join(dir, "manifest.json"));
const norm = (s) => String(s).replace(/\s+/g, " ").trim();
const base = (p) => String(p == null ? "" : p).split(/[\\/]/).pop();
const num = (x) => (typeof x === "number" ? x : typeof x === "string" && x.trim() !== "" ? Number(x) : NaN);
const RUNS = ["run1", "run2", "run3"];
const RUN_FILES = ["k6_summary.json", "pgss.csv", "pg_stat_io.csv", "wait_events.csv", "docker_stats.csv"];
const EXPECTED_URL = "http://localhost/api/vote/1561/ranking?limit=5";

// toMs — ISO · "YYYY-MM-DD HH:MM:SS.ffffff+00" 등 시각 문자열 → epoch ms (소수 3자리까지)
function toMs(v) {
  if (typeof v === "number") return v > 1e12 ? v : v * 1000;
  let s = String(v == null ? "" : v).trim();
  s = s.replace(/^(\d{4}-\d{2}-\d{2})[ T]/, "$1T");
  s = s.replace(/(\.\d{3})\d+/, "$1");
  s = s.replace(/([+-]\d{2})$/, "$1:00").replace(/([+-]\d{2})(\d{2})$/, "$1:$2");
  return Date.parse(s);
}

// parseCSV — 따옴표 · "" · 칸 안 줄바꿈을 다루는 CSV 파서
function parseCSV(text) {
  const rows = [];
  let row = [], f = "", q = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (q) {
      if (c === '"') { if (text[i + 1] === '"') { f += '"'; i++; } else q = false; }
      else f += c;
    } else if (c === '"') q = true;
    else if (c === ",") { row.push(f); f = ""; }
    else if (c === "\n") { row.push(f); rows.push(row); row = []; f = ""; }
    else if (c !== "\r") f += c;
  }
  if (f !== "" || row.length) { row.push(f); rows.push(row); }
  return rows.filter((r) => !(r.length === 1 && r[0] === ""));
}
function table(p) {
  const rows = parseCSV(fs.readFileSync(p, "utf8"));
  const header = (rows[0] || []).map((h) => h.trim().toLowerCase());
  return { header, rows: rows.slice(1), col: (n) => header.indexOf(n) };
}

// metric — k6 요약에서 지표 (최상위 <이름> 또는 metrics.<이름>.values)
function metric(s, name) {
  if (s == null) return undefined;
  if (s[name] !== undefined) return s[name];
  const m = s.metrics && s.metrics[name];
  if (m) return m.values || m;
  return undefined;
}
function rateOf(x) {
  if (typeof x === "number") return x;
  if (x && typeof x === "object") {
    if (typeof x.rate === "number") return x.rate;
    if (typeof x.value === "number") return x.value;
  }
  return NaN;
}
const textOf = (x) => (Array.isArray(x) ? x.map((e) => (typeof e === "string" ? e : JSON.stringify(e))).join("\n") : typeof x === "string" ? x : JSON.stringify(x));
const isOk = (x) => x === true || String(x).trim().toLowerCase() === "ok";
const idxNames = (m) => (Array.isArray(m.votes_indexes) ? m.votes_indexes.map((i) => (i && typeof i === "object" ? i.name : i)) : null);

const H = {
  // R18 — manifest · explain · run1~3 각 5개, 비어 있지 않음
  files(dir) {
    const need = ["manifest.json", "explain.txt"];
    for (const r of RUNS) for (const f of RUN_FILES) need.push(r + "/" + f);
    const bad = [];
    for (const f of need) {
      const p = path.join(dir, f);
      if (!fs.existsSync(p)) bad.push(f + " 없음");
      else if (fs.statSync(p).size === 0) bad.push(f + " 빈 파일");
    }
    bad.length ? out(false, bad.join(", ")) : out(true, need.length + "개 파일 모두 존재 · 비어 있지 않음");
  },
  // R20 — applies 경로 · source · sha256 순서, base
  applies(dir, baseId, ...specs) {
    const m = man(dir);
    const got = Array.isArray(m.applies) ? m.applies : null;
    const bad = [];
    if (m.base !== baseId) bad.push("base=" + JSON.stringify(m.base));
    if (!got) bad.push("applies 가 배열 아님: " + JSON.stringify(m.applies));
    else {
      if (got.length !== specs.length) bad.push("applies " + got.length + "개");
      specs.forEach((s, i) => {
        const [p, src, sha] = s.split("|");
        const g = got[i] || {};
        if (g.path !== p) bad.push("[" + i + "].path=" + JSON.stringify(g.path) + " (기대 " + p + ")");
        if (g.source !== src) bad.push("[" + i + "].source=" + JSON.stringify(g.source) + " (기대 " + src + ")");
        if (g.sha256 !== sha) bad.push("[" + i + "].sha256=" + JSON.stringify(g.sha256) + " (기대 " + sha + ")");
      });
    }
    bad.length ? out(false, bad.join(", ")) : out(true, "base=" + baseId + " · applies=" + got.map((g) => g.path + "(" + g.source + ")").join(" → ") + " · sha256 일치");
  },
  // R21 — CRLF 목록에서 온 applies[0]
  crlf(dir, p, sha) {
    const m = man(dir);
    const a = (Array.isArray(m.applies) && m.applies[0]) || {};
    const bad = [];
    if (typeof a.path !== "string" || a.path.includes("\r")) bad.push("applies[0].path=" + JSON.stringify(a.path) + " (CR 포함 또는 없음)");
    else if (a.path !== p) bad.push("applies[0].path=" + JSON.stringify(a.path));
    if (a.sha256 !== sha) bad.push("applies[0].sha256=" + JSON.stringify(a.sha256) + " (기대 " + sha + ")");
    bad.length ? out(false, bad.join(", ")) : out(true, "applies[0].path=" + a.path + " (CR 없음) · sha256 일치");
  },
  // R22 — status completed · votes_indexes 에 probe 인덱스
  r22(dir, idx) {
    const m = man(dir);
    const names = idxNames(m);
    const bad = [];
    if (m.status !== "completed") bad.push("status=" + JSON.stringify(m.status));
    if (!names || !names.includes(idx)) bad.push("votes_indexes=" + JSON.stringify(names));
    bad.length ? out(false, bad.join(", ")) : out(true, "status=completed · votes_indexes 에 " + idx);
  },
  // R23 — work_mem 6MB · sourcefile · pending_restart · file_settings error · pg_conf
  r23(dir, conf, val) {
    const m = man(dir);
    const w = (m.show && m.show.work_mem) || {};
    const bad = [];
    if (w.setting !== val) bad.push("show.work_mem.setting=" + JSON.stringify(w.setting));
    if (base(w.sourcefile) !== conf + ".conf") bad.push("show.work_mem.sourcefile=" + JSON.stringify(w.sourcefile));
    if (num(m.pending_restart_count) !== 0) bad.push("pending_restart_count=" + JSON.stringify(m.pending_restart_count));
    if (num(m.file_settings_error_count) !== 0) bad.push("file_settings_error_count=" + JSON.stringify(m.file_settings_error_count));
    if (m.pg_conf !== conf) bad.push("pg_conf=" + JSON.stringify(m.pg_conf));
    bad.length ? out(false, bad.join(", ")) : out(true, "work_mem=" + val + " (" + base(w.sourcefile) + ") · pending_restart 0 · file_settings error 0 · pg_conf=" + conf);
  },
  // R24 — postmaster_start_time · StartedAt > 검사 시작
  r24(dir, t0, startedAt) {
    const m = man(dir);
    const pm = toMs(m.postmaster_start_time), st = toMs(startedAt), t = Number(t0);
    const bad = [];
    if (!(pm > t)) bad.push("postmaster_start_time=" + JSON.stringify(m.postmaster_start_time) + " (검사 시작 " + new Date(t).toISOString() + ")");
    if (!(st > t)) bad.push("kbo-postgres StartedAt=" + startedAt + " (검사 시작 " + new Date(t).toISOString() + ")");
    bad.length ? out(false, bad.join(", ")) : out(true, "postmaster_start_time=" + m.postmaster_start_time + " · StartedAt=" + startedAt + " > 검사 시작 " + new Date(t).toISOString());
  },
  // R25 · R45 일부 — 리셋 직후 1561 · 리셋 방식
  r25(dir) {
    const m = man(dir);
    const bad = [];
    if (num(m.votes_1561_after_reset) !== 200000) bad.push("votes_1561_after_reset=" + JSON.stringify(m.votes_1561_after_reset));
    if (!m.reset || m.reset.strategy !== "WAL_LOG") bad.push("reset.strategy=" + JSON.stringify(m.reset && m.reset.strategy));
    bad.length ? out(false, bad.join(", ")) : out(true, "votes_1561_after_reset=200000 · reset.strategy=WAL_LOG");
  },
  // R26 — git commit = HEAD · dirty · status 에 fixture
  r26(dir, head, fixture) {
    const m = man(dir);
    const g = m.git || {};
    const c = String(g.commit || "").toLowerCase();
    const bad = [];
    if (c.length < 7 || !head.toLowerCase().startsWith(c)) bad.push("git.commit=" + JSON.stringify(g.commit) + " (HEAD " + head + ")");
    if (g.dirty !== true) bad.push("git.dirty=" + JSON.stringify(g.dirty));
    if (!textOf(g.status).includes(fixture)) bad.push("git.status 에 " + fixture + " 없음: " + textOf(g.status).slice(0, 200));
    bad.length ? out(false, bad.join(", ")) : out(true, "git.commit=" + g.commit + " (HEAD) · dirty=true · status 에 " + fixture);
  },
  // R27 manifest 부분 — redis_enabled 값
  r27m(dir) {
    const m = man(dir);
    const r = m.redis_enabled || {};
    const bad = [];
    if (!(r.requested === false || r.requested === "false")) bad.push("redis_enabled.requested=" + JSON.stringify(r.requested));
    for (const a of ["app-1", "app-2"]) {
      const e = r.app_env && r.app_env[a];
      if (!(e === false || e === "false" || e === "REDIS_ENABLED=false")) bad.push("app_env." + a + "=" + JSON.stringify(e));
      const l = r.init_log && r.init_log[a];
      if (!(l === false || l === 0 || l === "0" || l === "false")) bad.push("init_log." + a + "=" + JSON.stringify(l));
    }
    bad.length ? out(false, bad.join(", ")) : out(true, "manifest redis_enabled: requested=false · app_env false · init_log 없음");
  },
  // R28 manifest 부분
  r28m(dir) {
    const m = man(dir);
    String(m.redis_flushall).trim() === "OK" ? out(true, "redis_flushall=OK") : out(false, "redis_flushall=" + JSON.stringify(m.redis_flushall));
  },
  // R30 — running_containers
  r30(dir) {
    const m = man(dir);
    const toks = new Set(textOf(m.running_containers).split(/[^A-Za-z0-9_.-]+/).filter(Boolean));
    const bad = [];
    for (const c of ["kbo-prometheus", "kbo-grafana"]) if (toks.has(c)) bad.push(c + " 있음");
    for (const c of ["kbo-postgres", "kbo-app-1", "kbo-app-2", "kbo-nginx", "kbo-redis"]) if (!toks.has(c)) bad.push(c + " 없음");
    bad.length ? out(false, bad.join(", ") + " · running_containers=" + textOf(m.running_containers).slice(0, 200)) : out(true, "running_containers=" + [...toks].join(","));
  },
  // R32 — runs 3개 · k6_exit 0 · health · valid
  r32(dir) {
    const m = man(dir);
    const runs = Array.isArray(m.runs) ? m.runs : null;
    const bad = [];
    if (!runs || runs.length !== 3) bad.push("runs " + (runs ? runs.length + "개" : "배열 아님"));
    (runs || []).forEach((r, i) => {
      if (!(r.k6_exit === 0 || r.k6_exit === "0")) bad.push("runs[" + i + "].k6_exit=" + JSON.stringify(r.k6_exit));
      if (!isOk(r.health_before)) bad.push("runs[" + i + "].health_before=" + JSON.stringify(r.health_before));
      if (!isOk(r.health_after)) bad.push("runs[" + i + "].health_after=" + JSON.stringify(r.health_after));
      if (r.valid !== true) bad.push("runs[" + i + "].valid=" + JSON.stringify(r.valid));
    });
    bad.length ? out(false, bad.join(", ")) : out(true, "runs 3개 · k6_exit 0 · health_before/after ok · valid=true");
  },
  // R32b — 정상 회차: runs 3개 · ranking_failed_rate 0 · valid true (계획 §13)
  r32b(dir) {
    const m = man(dir);
    const runs = Array.isArray(m.runs) ? m.runs : null;
    const bad = [];
    if (!runs || runs.length !== 3) bad.push("runs " + (runs ? runs.length + "개" : "배열 아님"));
    (runs || []).forEach((r, i) => {
      if (num(r.ranking_failed_rate) !== 0) bad.push("runs[" + i + "].ranking_failed_rate=" + JSON.stringify(r.ranking_failed_rate));
      if (r.valid !== true) bad.push("runs[" + i + "].valid=" + JSON.stringify(r.valid));
    });
    bad.length ? out(false, bad.join(", ")) : out(true, "runs 3개 · 각 ranking_failed_rate=0 · valid=true");
  },
  // R47 — 무효 회차: status completed · runs 3개 · valid false · ranking_failed_rate 1 · k6_exit 0 (계획 §13)
  r47(dir) {
    const m = man(dir);
    const runs = Array.isArray(m.runs) ? m.runs : null;
    const bad = [];
    if (m.status !== "completed") bad.push("status=" + JSON.stringify(m.status));
    if (!runs || runs.length !== 3) bad.push("runs " + (runs ? runs.length + "개" : "배열 아님"));
    (runs || []).forEach((r, i) => {
      if (r.valid !== false) bad.push("runs[" + i + "].valid=" + JSON.stringify(r.valid));
      if (num(r.ranking_failed_rate) !== 1) bad.push("runs[" + i + "].ranking_failed_rate=" + JSON.stringify(r.ranking_failed_rate));
      if (!(r.k6_exit === 0 || r.k6_exit === "0")) bad.push("runs[" + i + "].k6_exit=" + JSON.stringify(r.k6_exit));
    });
    bad.length ? out(false, bad.join(", ")) : out(true, "status=completed · runs 3개 · 각 valid=false · ranking_failed_rate=1 · k6_exit=0");
  },
  // R33 — k6 요약
  r33(dir) {
    const bad = [], note = [];
    for (const r of RUNS) {
      const s = readJSON(path.join(dir, r, "k6_summary.json"));
      const reqs = metric(s, "http_reqs") || {};
      const d = metric(s, "http_req_duration") || {};
      const fr = rateOf(metric(s, "ranking_failed"));
      const cnt = num(reqs.count);
      if (!(cnt > 0)) bad.push(r + " http_reqs.count=" + JSON.stringify(reqs.count));
      if (!Number.isFinite(num(reqs.rate))) bad.push(r + " http_reqs.rate=" + JSON.stringify(reqs.rate));
      for (const k of ["med", "p(95)", "p(99)"]) if (!Number.isFinite(num(d[k]))) bad.push(r + " http_req_duration." + k + "=" + JSON.stringify(d[k]));
      if (fr !== 0) bad.push(r + " ranking_failed=" + fr);
      if (num(s.vus) !== 10) bad.push(r + " vus=" + JSON.stringify(s.vus));
      if (s.url !== EXPECTED_URL) bad.push(r + " url=" + JSON.stringify(s.url));
      note.push(r + " reqs=" + cnt + " p95=" + d["p(95)"]);
    }
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" · ") + " · 실패율 0 · vus=10 · url 일치");
  },
  // R34 — 회차별 pgss 랭킹 행 1개 · calls = 성공 요청 수 · 버퍼 > 0
  r34(dir) {
    const bad = [], note = [];
    for (const r of RUNS) {
      const s = readJSON(path.join(dir, r, "k6_summary.json"));
      const cnt = num((metric(s, "http_reqs") || {}).count);
      const fr = rateOf(metric(s, "ranking_failed"));
      const ok = Math.round(cnt * (1 - fr));
      const t = table(path.join(dir, r, "pgss.csv"));
      const [qi, ci, hi, ri] = ["query", "calls", "shared_blks_hit", "shared_blks_read"].map(t.col);
      if ([qi, ci, hi, ri].some((x) => x < 0)) { bad.push(r + " pgss 헤더=" + t.header.join(",")); continue; }
      const rows = t.rows.filter((x) => norm(x[qi] || "").includes("GROUP BY p.player_id"));
      if (rows.length !== 1) { bad.push(r + " 랭킹 쿼리 행 " + rows.length + "개"); continue; }
      const calls = num(rows[0][ci]), blks = num(rows[0][hi]) + num(rows[0][ri]);
      if (!(calls === ok)) bad.push(r + " calls=" + calls + " ≠ 성공 요청 " + ok);
      if (!(blks > 0)) bad.push(r + " shared_blks_hit+read=" + blks);
      note.push(r + " calls=" + calls + " · blks=" + blks);
    }
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / "));
  },
  // R35 — wait_event 1초 샘플
  r35(dir) {
    const bad = [], note = [];
    for (const r of RUNS) {
      const t = table(path.join(dir, r, "wait_events.csv"));
      const ti = t.header.findIndex((h) => h !== "wait_event_type" && (/^ts$/.test(h) || /time|sampled/.test(h) || /_at$/.test(h)));
      const miss = ["wait_event_type", "wait_event", "state"].filter((h) => t.col(h) < 0);
      if (ti < 0 || miss.length) { bad.push(r + " 헤더=" + t.header.join(",") + (ti < 0 ? " (샘플 시각 열 없음)" : "") + (miss.length ? " (없음 " + miss.join(",") + ")" : "")); continue; }
      const times = [...new Set(t.rows.map((x) => x[ti]))].map(toMs);
      if (times.some((x) => !Number.isFinite(x))) { bad.push(r + " 샘플 시각을 읽을 수 없음 (열 " + t.header[ti] + ")"); continue; }
      times.sort((a, b) => a - b);
      const gaps = times.slice(1).map((x, i) => x - times[i]).sort((a, b) => a - b);
      const med = gaps.length ? gaps[Math.floor(gaps.length / 2)] : NaN;
      if (times.length < 5) bad.push(r + " 샘플 시각 " + times.length + "개");
      if (!(med >= 500 && med <= 2000)) bad.push(r + " 간격 중앙값 " + med + "ms");
      note.push(r + " 샘플 " + times.length + "개 · 간격 중앙값 " + med + "ms");
    }
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / "));
  },
  // R36 — docker stats
  r36(dir) {
    const bad = [], note = [];
    for (const r of RUNS) {
      const t = table(path.join(dir, r, "docker_stats.csv"));
      const miss = [/cpu/, /mem/, /block/].filter((re) => !t.header.some((h) => re.test(h))).map(String);
      if (miss.length) bad.push(r + " 헤더=" + t.header.join(",") + " (없음 " + miss.join(",") + ")");
      for (const c of ["kbo-postgres", "kbo-app-1", "kbo-app-2"]) {
        const n = t.rows.filter((x) => x.some((v) => v.trim() === c)).length;
        if (n < 1) bad.push(r + " " + c + " 행 0");
      }
      note.push(r + " " + t.rows.length + "행");
    }
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / ") + " · CPU · 메모리 · BlockIO 열");
  },
  // R37 — pg_stat_io
  r37(dir) {
    const bad = [], note = [];
    for (const r of RUNS) {
      const t = table(path.join(dir, r, "pg_stat_io.csv"));
      const miss = ["backend_type", "object", "context", "reads", "hits"].filter((h) => t.col(h) < 0);
      if (miss.length) bad.push(r + " 헤더에 없음 " + miss.join(","));
      if (t.rows.length < 1) bad.push(r + " 행 0");
      note.push(r + " " + t.rows.length + "행");
    }
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / "));
  },
  // R38 — EXPLAIN
  r38(dir) {
    const s = fs.readFileSync(path.join(dir, "explain.txt"), "utf8");
    const miss = ["Buffers: shared", "Execution Time", "Limit"].filter((w) => !s.includes(w));
    miss.length ? out(false, "explain.txt 에 없음: " + miss.join(", ")) : out(true, "explain.txt 에 Buffers: shared · Execution Time · Limit");
  },
  // K1 — 형태가 틀린 응답의 실패율
  k1(file) {
    if (!fs.existsSync(file)) return out(false, "SUMMARY_PATH 파일 없음");
    const s = readJSON(file);
    const cnt = num((metric(s, "http_reqs") || {}).count);
    const fr = rateOf(metric(s, "ranking_failed"));
    fr === 1 && cnt > 0 ? out(true, "ranking_failed=1 · http_reqs=" + cnt) : out(false, "ranking_failed=" + fr + " · http_reqs.count=" + cnt);
  },
  // R42 — 실패 실행 manifest 는 completed 가 아님 (manifest 없음도 통과)
  notcompleted(file) {
    if (!fs.existsSync(file)) return out(true, "manifest 없음");
    const m = readJSON(file);
    m.status !== "completed" ? out(true, "status=" + JSON.stringify(m.status)) : out(false, "status=completed");
  },
  // R44 — 빈 기준 목록
  r44(dir, probeConf) {
    const m = man(dir);
    const sb = (m.show && m.show.shared_buffers) || {};
    const wm = (m.show && m.show.work_mem) || null;
    const bad = [];
    if (!Array.isArray(m.applies) || m.applies.length !== 0) bad.push("applies=" + JSON.stringify(m.applies));
    if (m.pg_conf !== "base") bad.push("pg_conf=" + JSON.stringify(m.pg_conf));
    if (sb.setting !== "128MB" || base(sb.sourcefile) !== "base.conf") bad.push("show.shared_buffers=" + JSON.stringify(sb));
    if (!wm || base(wm.sourcefile) === probeConf) bad.push("show.work_mem=" + JSON.stringify(wm));
    bad.length ? out(false, bad.join(", ")) : out(true, "applies=[] · pg_conf=base · shared_buffers 128MB (base.conf) · work_mem sourcefile=" + JSON.stringify(wm.sourcefile));
  },
  // R45 — 인덱스 이름 집합 · 1561
  r45(dir) {
    const m = man(dir);
    const names = idxNames(m);
    const want = ["idx_votes_game", "idx_votes_player", "uidx_user_game", "votes_pkey"];
    const got = names ? [...names].sort() : null;
    const bad = [];
    if (!got || JSON.stringify(got) !== JSON.stringify(want)) bad.push("votes_indexes 이름=" + JSON.stringify(got));
    if (num(m.votes_1561_after_reset) !== 200000) bad.push("votes_1561_after_reset=" + JSON.stringify(m.votes_1561_after_reset));
    bad.length ? out(false, bad.join(", ")) : out(true, "votes_indexes={" + want.join(",") + "} · votes_1561_after_reset=200000");
  },
  // after <시각> <기준 ms> — 시각 > 기준
  after(iso, t0) {
    toMs(iso) > Number(t0) ? out(true, iso) : out(false, iso + " (기준 " + new Date(Number(t0)).toISOString() + ")");
  },
};

const [cmd, ...args] = process.argv.slice(2);
try {
  if (!H[cmd]) out(false, "알 수 없는 판정 " + cmd);
  else H[cmd](...args);
} catch (e) {
  out(false, "판정 불가 — " + e.message);
}
JS
JUDGE_JS="$(native_path "$WORK_DIR/judge.js")"

# jsj <판정> [인자...] — 판정기 실행 (저장소 루트 기준 상대 경로). 출력 "ok|ng<TAB>…"
jsj() { (cd "$ROOT_DIR" && MSYS_NO_PATHCONV=1 node "$JUDGE_JS" "$@" 2>&1) || true; }

# judge_row <행> <동작> <기대> <판정> [인자...] — 판정기 결과로 pass / fail
judge_row() {
  local row="$1" act="$2" want="$3" res v note
  shift 3
  res="$(jsj "$@")"
  IFS=$'\t' read -r v note <<<"$res"
  if [ "$v" = "ok" ]; then pass "$row" "$note"; else fail "$row" "$act" "$want" "${note:-$res}"; fi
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
for cmd in curl git k6 node timeout sha256sum; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "[전제] $cmd 가 없습니다" >&2
    exit 2
  fi
done
RUNNING="$(cd "$ROOT_DIR" && docker compose ps --status running --services 2>/dev/null | tr -d '\r' || true)"
for svc in postgres app-1 app-2 nginx redis; do
  if ! printf '%s\n' "$RUNNING" | grep -qx "$svc"; then
    echo "[전제] compose 서비스 '$svc' 가 실행 중이 아닙니다 (bash perf/scripts/compose.sh up -d --wait)" >&2
    exit 2
  fi
done
LIMITS0="$(docker inspect -f '{{.HostConfig.NanoCpus}} {{.HostConfig.Memory}}' kbo-postgres 2>/dev/null | tr -d '\r' || echo 없음)"
if [ "$LIMITS0" = "0 0" ] || [ "$LIMITS0" = "없음" ]; then
  echo "[전제] kbo-postgres 에 자원 제한이 없습니다 ($LIMITS0) — override 구성(bash perf/scripts/compose.sh up …)으로 띄운다" >&2
  exit 2
fi
if [ "$(db_exists "$MEASURE_DB")" != "1" ]; then
  echo "[전제] $MEASURE_DB 가 없습니다" >&2
  exit 2
fi
TPL0="$(psql_q postgres "SELECT COUNT(*) FROM pg_database WHERE datname = '$TEMPLATE_DB' AND datistemplate")"
if [ "$TPL0" != "1" ]; then
  echo "[전제] 템플릿 DB '$TEMPLATE_DB' 가 없습니다 (조회=$TPL0) — bash perf/scripts/build_template.sh" >&2
  exit 2
fi
for f in "$FX_CONF" "$FX_BASE_SQL" "$FX_ID_SQL" "$FX_BASE_LIST" "$FX_FAIL_SQL" "$FX_FAIL_LIST" \
         "$FX_R7_LIST" "$FX_R8_LIST" "$FX_R9_LIST" "$FX_R9A_LIST" "perf/sql/experiments/$FAIL_ID.sql" \
         "perf/pg/$BADURL_ID.conf" "perf/sql/experiments/$BADURL_ID.sql"; do
  if [ -e "$ROOT_DIR/$f" ]; then
    echo "[전제] $f 가 이미 있습니다 — 이 검사가 만든 것이 아니므로 지우지 않는다" >&2
    exit 2
  fi
done
for d in "$ROOT_DIR/$SMOKE_ROOT"/_prep4_* "$ROOT_DIR/$BADURL_SMOKE_DIR" "$ROOT_DIR/$PROBE_MAIN_DIR" \
         "$ROOT_DIR/perf/results/$FAIL_ID" "$ROOT_DIR/perf/results/$BADURL_ID"; do
  if [ -e "$d" ]; then
    echo "[전제] ${d#"$ROOT_DIR"/} 가 이미 있습니다 — 이 검사가 만든 것이 아니므로 지우지 않는다" >&2
    exit 2
  fi
done
KEY0="$(docker exec kbo-redis redis-cli EXISTS "$REDIS_KEY" 2>&1 | tr -d '\r' || true)"
if [ "$KEY0" != "0" ]; then
  echo "[전제] Redis 키 $REDIS_KEY 가 이미 있거나 조회 실패 (EXISTS=$KEY0)" >&2
  exit 2
fi

# ──────────────────────────────────────────────
# ① 시작 상태 기록
# ──────────────────────────────────────────────
T0_MS="$(now_ms)"
HEAD0="$(git -C "$ROOT_DIR" rev-parse HEAD | tr -d '\r')"
MON0="$(mon_state)"
ENV_SHA0="$(sha256sum -- "$ROOT_DIR/.env" | cut -d' ' -f1)"
ENV_MTIME0="$(stat -c '%y' -- "$ROOT_DIR/.env")"
OID0="$(db_oid_of "$MEASURE_DB")"
SMOKE_OUT_ARMED=1
PROBE_MAIN_ARMED=1   # 전제에서 perf/results/_prep4_probe 가 없음을 확인했다 — 이후 생기면 trap 이 지운다 (계획 §11 R10)
REDIS_KEY_ARMED=1
ENV_RESTORE_ARMED=1  # 여기부터 컨테이너를 바꿀 수 있다 — trap 이 끝에서 기본 구성으로 되돌린다 (계획 §12-3)
SET0="$(docker exec kbo-redis redis-cli SET "$REDIS_KEY" 1 2>&1 | tr -d '\r' || true)"
echo "[준비] 검사 시작 $(date -u +%Y-%m-%dT%H:%M:%SZ) · HEAD=$HEAD0 · $MEASURE_DB oid=$OID0 · 모니터링: $MON0 · Redis SET $REDIS_KEY=$SET0"

# ──────────────────────────────────────────────
# ② fixture 배치
# ──────────────────────────────────────────────

# ensure_dir <저장소 기준 디렉터리> — 없으면 만들고 정리 대상으로 기록한다
ensure_dir() {
  if [ ! -d "$ROOT_DIR/$1" ]; then
    mkdir -- "$ROOT_DIR/$1"
    CREATED_DIRS+=("$1")
  fi
}

# put_fixture <저장소 기준 경로> <printf 형식> [인자...] — 그 파일을 쓴다 (정리 대상으로 먼저 기록)
#   파이프로 받지 않는다 — 파이프 끝의 함수는 서브셸에서 돌아 CREATED_FILES 기록이 사라진다
put_fixture() {
  local p="$1"
  shift
  CREATED_FILES+=("$p")
  # shellcheck disable=SC2059
  printf "$@" >"$ROOT_DIR/$p"
}

ensure_dir perf/sql/experiments
ensure_dir perf/bases
put_fixture "$FX_CONF" 'work_mem = 6MB\n'
put_fixture "$FX_BASE_SQL" 'CREATE TABLE _prep4_probe_t(x int);\n'
put_fixture "$FX_ID_SQL" 'INSERT INTO _prep4_probe_t VALUES (1);\nCREATE INDEX _prep4_probe_vidx ON votes(player_id, game_id);\n'
put_fixture "$FX_BASE_LIST" 'sql/experiments/%s_base.sql\r\n' "$PROBE_ID"
put_fixture "$FX_FAIL_SQL" 'SELECT 1/0;\n'
put_fixture "$FX_FAIL_LIST" 'sql/experiments/%s_base.sql\n' "$FAIL_ID"
put_fixture "$FX_R7_LIST" 'sql/experiments/_prep4_nope.sql\n'
put_fixture "$FX_R8_LIST" '../docker-compose.yml\n'
put_fixture "$FX_R9_LIST" 'pg/base.conf\n'
put_fixture "$FX_R9A_LIST" 'sql/experiments/%s.sql\n' "$PROBE_ID"
SHA_CONF="$(sha_of "$FX_CONF")"
SHA_BASE_SQL="$(sha_of "$FX_BASE_SQL")"
SHA_ID_SQL="$(sha_of "$FX_ID_SQL")"
echo "[준비] fixture ${#CREATED_FILES[@]}개 배치 (만든 디렉터리: ${CREATED_DIRS[*]:-없음})"

state_snap S0

# ──────────────────────────────────────────────
# ③ 거부 행 R1–R10 · R11 · R11a
# ──────────────────────────────────────────────
R11_PROBLEMS=()

# refuse <행> <동작> <이름> <timeout> <기대 설명> <stderr 문자열들(| 구분)> [env 할당...] -- <인자...>
#   실행 → exit≠0 · stderr 에 문자열 전부 → pass/fail. R11 용으로 상태 변화 · 거부 확인을 기록한다
refuse() {
  local row="$1" act="$2" name="$3" to="$4" want="$5" needles="$6"
  shift 6
  run_exp "$name" "$to" "$@"
  local rc missing=() n ok=1
  rc="$(rc_of "$name")"
  IFS='|' read -r -a _needles <<<"$needles"
  for n in "${_needles[@]}"; do err_has "$name" "$n" || missing+=("'$n'"); done
  { [ "$rc" != "0" ] && [ "${#missing[@]}" = "0" ]; } || ok=0
  state_snap "$name.after"
  local diff
  diff="$(state_diff S0 "$name.after")"
  [ -z "$diff" ] || R11_PROBLEMS+=("$row($name):$diff")
  [ "$ok" = "1" ] || R11_PROBLEMS+=("$row($name): 거부 미확인 (exit=$rc$([ "${#missing[@]}" = "0" ] || echo " · stderr 에 없음 ${missing[*]}"))")
  if [ "$ok" = "1" ]; then
    REFUSE_NOTE="exit=$rc · stderr 에 ${needles//|/ · }"
    return 0
  fi
  REFUSE_NOTE="$(script_note "$name")$([ "${#missing[@]}" = "0" ] || echo " · stderr 에 없음: ${missing[*]}")"
  return 1
}

# 행 R1: --base 가 없으면 거부한다
if refuse R1 "--base 가 없으면 거부" r1 "$REFUSE_TIMEOUT" "" "--base" -- "$PROBE_ID" --smoke; then
  pass R1 "$PROBE_ID --smoke → $REFUSE_NOTE"
else
  fail R1 "--base 가 없으면 거부한다" "exit≠0 · stderr 에 '--base'" "$REFUSE_NOTE"
fi

# 행 R2: 경로 문자가 든 ID 는 거부한다
R2_OK=1
R2_NOTES=()
for pair in "r2a|../x" "r2b|a/b"; do
  nm="${pair%%|*}"; bad_id="${pair#*|}"
  if refuse R2 "경로 문자 ID 거부" "$nm" "$REFUSE_TIMEOUT" "" "$bad_id" -- "$bad_id" --base "$BASE_ID" --smoke; then
    R2_NOTES+=("ID '$bad_id': $REFUSE_NOTE")
  else
    R2_OK=0
    R2_NOTES+=("ID '$bad_id': $REFUSE_NOTE")
  fi
done
if [ "$R2_OK" = "1" ]; then
  pass R2 "$(printf '%s / ' "${R2_NOTES[@]}" | sed 's# / $##')"
else
  fail R2 "경로 문자가 든 ID 는 거부한다" "ID '../x' · 'a/b' 각각 exit≠0 · stderr 에 그 ID" \
    "$(printf '%s / ' "${R2_NOTES[@]}" | sed 's# / $##')"
fi

# 행 R3: --test mixed 는 아직 거부한다
if refuse R3 "--test mixed 거부" r3 "$REFUSE_TIMEOUT" "" "mixed" -- "$PROBE_ID" --base "$BASE_ID" --test mixed --smoke; then
  pass R3 "--test mixed → $REFUSE_NOTE"
else
  fail R3 "--test mixed 는 아직 거부한다" "exit≠0 · stderr 에 'mixed'" "$REFUSE_NOTE"
fi

# 행 R4: 알 수 없는 --test 값은 거부한다
if refuse R4 "--test bogus 거부" r4 "$REFUSE_TIMEOUT" "" "bogus" -- "$PROBE_ID" --base "$BASE_ID" --test bogus --smoke; then
  pass R4 "--test bogus → $REFUSE_NOTE"
else
  fail R4 "알 수 없는 --test 값은 거부한다" "exit≠0 · stderr 에 'bogus'" "$REFUSE_NOTE"
fi

# 행 R5: REDIS_ENABLED 가 true/false 가 아니면 거부한다
if refuse R5 "REDIS_ENABLED 값 거부" r5 "$REFUSE_TIMEOUT" "" "REDIS_ENABLED" REDIS_ENABLED=maybe -- "$PROBE_ID" --base "$BASE_ID" --smoke; then
  pass R5 "REDIS_ENABLED=maybe → $REFUSE_NOTE"
else
  fail R5 "REDIS_ENABLED 가 true/false 가 아니면 거부한다" "exit≠0 · stderr 에 'REDIS_ENABLED'" "$REFUSE_NOTE"
fi

# 행 R6: 기준 목록이 없으면 거부한다
if refuse R6 "기준 목록 없음 거부" r6 "$REFUSE_TIMEOUT" "" "perf/bases/_prep4_nolist.list" -- "$PROBE_ID" --base _prep4_nolist --smoke; then
  pass R6 "--base _prep4_nolist → $REFUSE_NOTE"
else
  fail R6 "기준 목록이 없으면 거부한다" "exit≠0 · stderr 에 'perf/bases/_prep4_nolist.list'" "$REFUSE_NOTE"
fi

# 행 R7: 목록 항목 파일이 없으면 거부한다
if refuse R7 "목록 항목 파일 없음 거부" r7 "$REFUSE_TIMEOUT" "" "sql/experiments/_prep4_nope.sql" -- "$PROBE_ID" --base _prep4_r7 --smoke; then
  pass R7 "--base _prep4_r7 (항목 sql/experiments/_prep4_nope.sql) → $REFUSE_NOTE"
else
  fail R7 "목록 항목 파일이 없으면 거부한다" "exit≠0 · stderr 에 'sql/experiments/_prep4_nope.sql'" "$REFUSE_NOTE"
fi

# 행 R8: 허용 위치 밖 항목은 거부한다
if refuse R8 "허용 위치 밖 항목 거부" r8 "$REFUSE_TIMEOUT" "" "../docker-compose.yml" -- "$PROBE_ID" --base _prep4_r8 --smoke; then
  pass R8 "--base _prep4_r8 (항목 ../docker-compose.yml) → $REFUSE_NOTE"
else
  fail R8 "허용 위치 밖 항목은 거부한다" "exit≠0 · stderr 에 '../docker-compose.yml'" "$REFUSE_NOTE"
fi

# 행 R9: 목록과 이번 ID 를 합쳐 conf 가 2개 이상이면 거부한다
if refuse R9 "conf 2개 거부" r9 "$REFUSE_TIMEOUT" "" "base.conf|$PROBE_ID.conf" -- "$PROBE_ID" --base _prep4_r9 --smoke; then
  pass R9 "--base _prep4_r9 (pg/base.conf) + ID $PROBE_ID (pg/$PROBE_ID.conf) → $REFUSE_NOTE"
else
  fail R9 "목록과 이번 ID 를 합쳐 conf 가 2개 이상이면 거부한다" "exit≠0 · stderr 에 'base.conf' · '$PROBE_ID.conf'" "$REFUSE_NOTE"
fi

# 행 R9a: 목록에 이번 ID 의 적용물이 있으면 거부한다 (이중 적용)
if refuse R9a "이중 적용 거부" r9a "$REFUSE_TIMEOUT" "" "sql/experiments/$PROBE_ID.sql" -- "$PROBE_ID" --base _prep4_r9a --smoke; then
  pass R9a "--base _prep4_r9a (sql/experiments/$PROBE_ID.sql) + ID $PROBE_ID → $REFUSE_NOTE"
else
  fail R9a "목록에 이번 ID 의 적용물이 있으면 거부한다" "exit≠0 · stderr 에 'sql/experiments/$PROBE_ID.sql'" "$REFUSE_NOTE"
fi

# 행 R10: 감시 경로에 커밋 안 된 변경이 있으면 본 측정을 거부한다 (부하 최소 · timeout)
refuse R10 "본 측정 dirty 거부" r10 "$R10_TIMEOUT" "" "커밋|$FX_CONF" VUS=1 DURATION=1s WARMUP=0s -- "$PROBE_ID" --base "$BASE_ID" || true
RC10="$(rc_of r10)"
MAIN10="없음"
[ -e "$ROOT_DIR/$PROBE_MAIN_DIR" ] && MAIN10="있음"
NEED10=()
err_has r10 "커밋" || NEED10+=("'커밋'")
err_has r10 "$FX_CONF" || NEED10+=("'$FX_CONF'")
if [ "$RC10" != "0" ] && [ "$RC10" != "124" ] && [ "$RC10" != "137" ] && [ "${#NEED10[@]}" = "0" ] && [ "$MAIN10" = "없음" ]; then
  pass R10 "VUS=1 DURATION=1s WARMUP=0s $PROBE_ID --base $BASE_ID (smoke 아님) → exit=$RC10 (${R10_TIMEOUT}초 안) · stderr 에 '커밋' · '$FX_CONF' · $PROBE_MAIN_DIR 없음"
else
  fail R10 "감시 경로에 커밋 안 된 변경이 있으면 본 측정을 거부한다" \
    "${R10_TIMEOUT}초 안에 exit≠0 · stderr 에 '커밋' · '$FX_CONF' · $PROBE_MAIN_DIR 없음" \
    "$(script_note r10)$([ "$RC10" = "124" ] || [ "$RC10" = "137" ] && echo " (timeout)") · stderr 에 없음: ${NEED10[*]:-없음} · $PROBE_MAIN_DIR $MAIN10"
fi

# 행 R11: R1~R10 의 거부는 아무 상태도 바꾸지 않는다
if [ "${#R11_PROBLEMS[@]}" = "0" ]; then
  pass R11 "R1–R10 거부 11회 각각 직후 lock 없음 · perf/ 아래 새 폴더 0 · $MEASURE_DB oid · postgres · app StartedAt · 모니터링 상태 불변"
else
  fail R11 "R1~R10 의 거부는 아무 상태도 바꾸지 않는다" \
    "각 거부(맞는 사유) 직후 lock 없음 · 새 폴더 0 · $MEASURE_DB oid · kbo-postgres · kbo-app-1 · kbo-app-2 StartedAt · prometheus · grafana 상태 = 시작 때" \
    "$(printf '%s / ' "${R11_PROBLEMS[@]}" | sed 's# / $##')"
fi

# 행 R11a: lock 이 이미 있으면 시작을 거부하고 그 lock 을 지우지 않는다
if ( set -o noclobber; printf '%s\n' "$LOCK_MARK" >"$LOCK_FILE" ) 2>/dev/null; then
  OUR_LOCK_ARMED=1
  state_snap r11a.before
  run_exp r11a "$REFUSE_TIMEOUT" -- "$PROBE_ID" --base "$BASE_ID" --smoke
  state_snap r11a.after
  RC11A="$(rc_of r11a)"
  LOCK11A="$(lock_state)"
  # 내용은 파일에서 직접 비교한다 — lock_state 는 줄바꿈을 공백으로 바꿔 '있음(prep4-check )' 가 된다 (계획 §12-1)
  LOCKC11A=""
  if [ -e "$LOCK_FILE" ]; then LOCKC11A="$(tr -d '\r\n' <"$LOCK_FILE" 2>/dev/null || true)"; fi
  DIFF11A="$(state_diff r11a.before r11a.after 1)"
  NAMED11A=0
  err_has r11a ".experiment.lock" && NAMED11A=1
  if [ "$RC11A" != "0" ] && [ "$NAMED11A" = "1" ] && [ -e "$LOCK_FILE" ] && [ "$LOCKC11A" = "$LOCK_MARK" ] && [ -z "$DIFF11A" ]; then
    pass R11a "lock(내용 $LOCK_MARK) 있는 채 실행 → exit=$RC11A · stderr 에 '.experiment.lock' · lock 그대로 · 새 폴더 0 · $MEASURE_DB oid 불변"
  else
    fail R11a "lock 이 이미 있으면 시작을 거부하고 그 lock 을 지우지 않는다" \
      "exit≠0 · stderr 에 '.experiment.lock' · lock 존재 · 내용 '$LOCK_MARK' · 새 폴더 0 · $MEASURE_DB oid 불변" \
      "$(script_note r11a) · stderr 에 '.experiment.lock' $([ "$NAMED11A" = "1" ] && echo 있음 || echo 없음) · lock=$LOCK11A ·$( [ -n "$DIFF11A" ] && echo "$DIFF11A" || echo ' 상태 불변')"
  fi
  # 이 검사가 만든 lock 만 지운다
  if [ "$(tr -d '\r' <"$LOCK_FILE" 2>/dev/null)" = "$LOCK_MARK" ]; then rm -f -- "$LOCK_FILE"; fi
  OUR_LOCK_ARMED=0
else
  fail R11a "lock 이 이미 있으면 시작을 거부하고 그 lock 을 지우지 않는다" \
    "검사가 lock(내용 $LOCK_MARK)을 만든 뒤 실행 → 거부" "lock 을 만들 수 없음 — 이미 있음: $(lock_state)"
fi

# ──────────────────────────────────────────────
# ④ pgss SQL — R12–R14
# ──────────────────────────────────────────────
PRE12="$(psql_q "$MEASURE_DB" "SELECT pg_stat_statements_reset()")"
M_KBO="$(psql_q "$MEASURE_DB" "SELECT 1 AS prep4_marker_kbo")"
M_OTHER="$(psql_q postgres "SELECT 1 AS prep4_marker_other")"
RC12=0
(cd "$ROOT_DIR" && docker compose exec -T postgres \
  psql -X -q -v ON_ERROR_STOP=1 --csv -U "$PG_USER" -d "$MEASURE_DB" <"$ROOT_DIR/$SNAPSHOT_SQL") \
  >"$WORK_DIR/pgss12.out" 2>"$WORK_DIR/pgss12.err" || RC12=$?
OUT12="$(tr -d '\r' <"$WORK_DIR/pgss12.out")"
ERR12="$(tr -d '\r' <"$WORK_DIR/pgss12.err" | tail -3 | tr '\n' ' ' | cut -c1-240)"
HEADER12="$(printf '%s\n' "$OUT12" | head -n 1)"
NOTE12="snapshot_stats.sql exit=$RC12${ERR12:+ · stderr: $ERR12} · 준비(reset=${PRE12:0:40} · kbo 마커=$M_KBO · 다른 DB 마커=$M_OTHER)"

# 행 R12: 덤프는 kbo_db 의 쿼리를 남긴다
if [ "$RC12" = "0" ] && printf '%s' "$OUT12" | grep -qF prep4_marker_kbo; then
  pass R12 "snapshot_stats.sql exit=0 · 출력에 prep4_marker_kbo"
else
  fail R12 "덤프는 kbo_db 의 쿼리를 남긴다" "snapshot_stats.sql exit=0 · 출력에 'prep4_marker_kbo'" "$NOTE12"
fi

# 행 R13: 덤프는 다른 DB 의 쿼리를 거른다
if [ "$RC12" = "0" ] && ! printf '%s' "$OUT12" | grep -qF prep4_marker_other; then
  pass R13 "snapshot_stats.sql exit=0 · 출력에 prep4_marker_other 없음"
else
  fail R13 "덤프는 다른 DB 의 쿼리를 거른다" "snapshot_stats.sql exit=0 · 출력에 'prep4_marker_other' 없음" \
    "$NOTE12 · prep4_marker_other $(printf '%s' "$OUT12" | grep -qF prep4_marker_other && echo 있음 || echo 없음)"
fi

# 행 R14: 덤프에 필요한 열이 있다
MISSING14=()
for col in calls total_exec_time mean_exec_time max_exec_time shared_blks_hit shared_blks_read query; do
  printf '%s\n' "$HEADER12" | tr ',' '\n' | tr -d '"' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | grep -qx "$col" || MISSING14+=("$col")
done
if [ "$RC12" = "0" ] && [ "${#MISSING14[@]}" = "0" ]; then
  pass R14 "헤더에 calls · total_exec_time · mean_exec_time · max_exec_time · shared_blks_hit · shared_blks_read · query"
else
  fail R14 "덤프에 필요한 열이 있다" \
    "exit=0 · 헤더에 calls · total_exec_time · mean_exec_time · max_exec_time · shared_blks_hit · shared_blks_read · query" \
    "$NOTE12 · 헤더='${HEADER12:0:200}' · 없음: ${MISSING14[*]:-없음}"
fi

# ──────────────────────────────────────────────
# ⑤ 동시 실행 — smoke A · B 를 동시에 시작 (R15–R17), 이긴 실행의 출력 F1 (R18–R39)
# ──────────────────────────────────────────────
echo "[실행] smoke A · B 동시 시작 ($PROBE_ID --base $BASE_ID --smoke) — 1.5–2분 걸린다"

# R30 폴러 — 동시 smoke 가 도는 동안 0.5초마다 "<ms> kbo-prometheus=<상태> kbo-grafana=<상태>" 를 남긴다 (정지 플래그로 끝)
MON_POLL_LOG="$WORK_DIR/mon_poll.log"
MON_POLL_STOP="$WORK_DIR/mon_poll.stop"
: >"$MON_POLL_LOG"
(
  while [ ! -e "$MON_POLL_STOP" ]; do
    printf '%s %s\n' "$(now_ms)" "$(mon_state)" >>"$MON_POLL_LOG"
    sleep 0.5
  done
) &
MON_POLL_PID=$!

run_exp smokeA "$RUN_TIMEOUT" -- "$PROBE_ID" --base "$BASE_ID" --smoke &
PID_A=$!
run_exp smokeB "$RUN_TIMEOUT" -- "$PROBE_ID" --base "$BASE_ID" --smoke &
PID_B=$!
BG_PIDS=("$PID_A" "$PID_B")
while kill -0 "$PID_A" 2>/dev/null && kill -0 "$PID_B" 2>/dev/null; do sleep 0.2; done
LOCK_AT_FIRST="$(lock_state)"
A_ALIVE=0; B_ALIVE=0
kill -0 "$PID_A" 2>/dev/null && A_ALIVE=1
kill -0 "$PID_B" 2>/dev/null && B_ALIVE=1
FIRST="둘 다"
[ "$A_ALIVE" = "0" ] && [ "$B_ALIVE" = "1" ] && FIRST="smokeA"
[ "$A_ALIVE" = "1" ] && [ "$B_ALIVE" = "0" ] && FIRST="smokeB"
wait "$PID_A" 2>/dev/null || true
wait "$PID_B" 2>/dev/null || true
BG_PIDS=()
: >"$MON_POLL_STOP"
wait "$MON_POLL_PID" 2>/dev/null || true
MON_POLL_PID=""
RC_A="$(rc_of smokeA)"
RC_B="$(rc_of smokeB)"
LOCK_AFTER="$(lock_state)"
WIN=""; LOSE=""
if [ "$RC_A" = "0" ] && [ "$RC_B" != "0" ]; then WIN=smokeA; LOSE=smokeB; fi
if [ "$RC_B" = "0" ] && [ "$RC_A" != "0" ]; then WIN=smokeB; LOSE=smokeA; fi
F1_LIST="$(subdirs "$PROBE_SMOKE_DIR")"
N_F1="$(count_lines "$F1_LIST")"
echo "[실행] smoke A exit=$RC_A · smoke B exit=$RC_B · 먼저 끝난 쪽=$FIRST (그때 lock: $LOCK_AT_FIRST) · $PROBE_SMOKE_DIR 아래 폴더 ${N_F1}개"

# 행 R15: 동시에 시작한 두 실행 중 하나만 진행된다
LOSE_LOCK=0
[ -n "$LOSE" ] && err_has "$LOSE" ".experiment.lock" && LOSE_LOCK=1
if [ -n "$WIN" ] && [ "$LOSE_LOCK" = "1" ] && [ "$N_F1" = "1" ]; then
  pass R15 "$WIN exit=0 · $LOSE exit=$(rc_of "$LOSE") · stderr 에 '.experiment.lock' · $PROBE_SMOKE_DIR 아래 실행 폴더 1개"
else
  fail R15 "동시에 시작한 두 실행 중 하나만 진행된다" \
    "exit 0 정확히 1개 · 나머지 exit≠0 + stderr 에 '.experiment.lock' · $PROBE_SMOKE_DIR 아래 실행 폴더 1개" \
    "A $(script_note smokeA) / B $(script_note smokeB) · 폴더 ${N_F1}개"
fi

# 행 R16: 거부된 실행은 진행 중인 실행의 lock 을 지우지 않는다
if [ -n "$WIN" ] && [ "$FIRST" = "$LOSE" ] && [[ "$LOCK_AT_FIRST" == 있음* ]]; then
  pass R16 "$LOSE 종료 직후 ($WIN 실행 중) lock $LOCK_AT_FIRST"
else
  fail R16 "거부된 실행은 진행 중인 실행의 lock 을 지우지 않는다" \
    "진 쪽이 먼저 끝난 직후 · 이긴 쪽 실행 중 · lock 존재" \
    "이긴 쪽=${WIN:-없음} · 먼저 끝난 쪽=$FIRST · 그때 lock=$LOCK_AT_FIRST"
fi

# 행 R17: 성공한 실행이 끝나면 lock 이 없다
if [ -n "$WIN" ] && [ "$LOCK_AFTER" = "없음" ]; then
  pass R17 "$WIN 종료 후 lock 없음"
else
  fail R17 "성공한 실행이 끝나면 lock 이 없다" "이긴 실행(exit 0) 종료 후 lock 없음" \
    "이긴 쪽=${WIN:-없음 (A exit=$RC_A · B exit=$RC_B)} · lock=$LOCK_AFTER"
fi

# F1 — 이긴 실행이 있고 폴더가 정확히 1개일 때만
F1=""
F1_NOTE=""
if [ -n "$WIN" ] && [ "$N_F1" = "1" ]; then
  F1="$F1_LIST"
  echo "[실행] F1 = $F1"
else
  F1_NOTE="F1 없음으로 판정 불가 (이긴 실행=${WIN:-없음} · A exit=$RC_A · B exit=$RC_B · $PROBE_SMOKE_DIR 아래 폴더 ${N_F1}개 · A stderr: $(err_of smokeA))"
fi

# 실행 직후 docker 상태 (뒤의 실패 실행 · smoke #2 가 바꾸기 전에)
# R22 · R23 직접 조회 (계획 §11) — 다음 run_experiment 실행(실패 실행) 전에 kbo_db 를 본다
IDX1="$(psql_q "$MEASURE_DB" "SELECT COUNT(*) FROM pg_indexes WHERE schemaname = 'public' AND tablename = 'votes' AND indexname = '_prep4_probe_vidx'")"
WORK_MEM1="$(psql_q "$MEASURE_DB" "SHOW work_mem")"
PG_STARTED1="$(started_at kbo-postgres)"
MON1="$(mon_state)"
SAMPLER1="$(psql_q postgres "SELECT COUNT(*) FROM pg_stat_activity WHERE application_name = '$SAMPLER_APP'")"
KEY1="$(docker exec kbo-redis redis-cli EXISTS "$REDIS_KEY" 2>&1 | tr -d '\r' || true)"
APP_NOTES27=()
APP_OK27=1
for c in kbo-app-1 kbo-app-2; do
  envv="$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$c" 2>/dev/null | tr -d '\r' | grep '^REDIS_ENABLED=' | head -1 || true)"
  st="$(started_at "$c")"
  aft="$(jsj after "$st" "$T0_MS")"
  initn="$(docker logs --since "$st" "$c" 2>&1 | grep -c 'Vote 초기화 완료' || true)"
  APP_NOTES27+=("$c env=${envv:-없음} · StartedAt=$st ($([ "${aft%%$'\t'*}" = "ok" ] && echo '> 검사 시작' || echo '≤ 검사 시작')) · 'Vote 초기화 완료' ${initn}회")
  { [ "$envv" = "REDIS_ENABLED=false" ] && [ "${aft%%$'\t'*}" = "ok" ] && [ "$initn" = "0" ]; } || APP_OK27=0
done

# f1_row <행> <동작> <기대> <판정> [인자...] — F1 이 없으면 판정 불가로 실패
f1_row() {
  if [ -z "$F1" ]; then
    fail "$1" "$2" "$3" "$F1_NOTE"
    return 0
  fi
  judge_row "$@"
}

f1_row R18 "산출물 6종과 manifest 가 모두 남는다" \
  "manifest.json · explain.txt · run1~3 각각 k6_summary.json · pgss.csv · pg_stat_io.csv · wait_events.csv · docker_stats.csv, 모두 비어 있지 않음" \
  files "$F1"

# 행 R19: smoke 는 본 결과 폴더를 만들지 않는다
if [ -n "$F1" ] && [ "${F1#"$PROBE_SMOKE_DIR"/}" != "$F1" ] && [ ! -e "$ROOT_DIR/$PROBE_MAIN_DIR" ]; then
  pass R19 "F1=$F1 ($PROBE_SMOKE_DIR 아래) · $PROBE_MAIN_DIR 없음"
else
  fail R19 "smoke 는 본 결과 폴더를 만들지 않는다" "F1 이 $PROBE_SMOKE_DIR 아래 · $PROBE_MAIN_DIR 없음" \
    "${F1_NOTE:-F1=$F1} · $PROBE_MAIN_DIR $([ -e "$ROOT_DIR/$PROBE_MAIN_DIR" ] && echo 있음 || echo 없음)"
fi

f1_row R20 "적용 목록이 순서대로 풀린다" \
  "base=$BASE_ID · applies = [sql/experiments/${PROBE_ID}_base.sql(base), pg/$PROBE_ID.conf(id), sql/experiments/$PROBE_ID.sql(id)] · sha256 = 파일 sha256" \
  applies "$F1" "$BASE_ID" \
  "sql/experiments/${PROBE_ID}_base.sql|base|$SHA_BASE_SQL" \
  "pg/$PROBE_ID.conf|id|$SHA_CONF" \
  "sql/experiments/$PROBE_ID.sql|id|$SHA_ID_SQL"

f1_row R21 "CRLF 목록도 같은 경로로 풀린다" \
  "applies[0].path = sql/experiments/${PROBE_ID}_base.sql (CR 없음) · sha256 일치" \
  crlf "$F1" "sql/experiments/${PROBE_ID}_base.sql" "$SHA_BASE_SQL"

# judge_with_direct <행> <동작> <기대> <직접 조회 통과 0|1> <직접 조회 설명> <판정> [인자...]
#   F1 manifest 판정과 kbo_db 직접 조회가 둘 다 맞아야 통과 (계획 §11 R22 · R23)
judge_with_direct() {
  local row="$1" act="$2" want="$3" dok="$4" dnote="$5" res v note
  shift 5
  if [ -z "$F1" ]; then
    fail "$row" "$act" "$want" "$F1_NOTE · 직접 조회: $dnote"
    return 0
  fi
  res="$(jsj "$@")"
  IFS=$'\t' read -r v note <<<"$res"
  if [ "$v" = "ok" ] && [ "$dok" = "1" ]; then
    pass "$row" "manifest: $note · 직접 조회: $dnote"
  else
    fail "$row" "$act" "$want" "manifest: $([ "$v" = "ok" ] && echo "맞음 ($note)" || echo "${note:-$res}") · 직접 조회: $dnote"
  fi
}

OK22D=0
[ "$IDX1" = "1" ] && OK22D=1
judge_with_direct R22 "DDL 이 목록 순서대로 적용된다" \
  "manifest status=completed · votes_indexes 에 _prep4_probe_vidx · smoke 직후 $MEASURE_DB pg_indexes 에 votes._prep4_probe_vidx 1행" \
  "$OK22D" "pg_indexes votes._prep4_probe_vidx=${IDX1:-출력 없음}행" \
  r22 "$F1" _prep4_probe_vidx

OK23D=0
[ "$WORK_MEM1" = "6MB" ] && OK23D=1
judge_with_direct R23 "conf 가 적용되고 반영된다" \
  "manifest show.work_mem.setting=6MB · sourcefile $PROBE_ID.conf · pending_restart_count 0 · file_settings_error_count 0 · pg_conf=$PROBE_ID · smoke 직후 $MEASURE_DB SHOW work_mem=6MB" \
  "$OK23D" "SHOW work_mem=${WORK_MEM1:-출력 없음}" \
  r23 "$F1" "$PROBE_ID" 6MB

f1_row R24 "postgres 를 재생성했다" \
  "postmaster_start_time > 검사 시작 · kbo-postgres StartedAt > 검사 시작" \
  r24 "$F1" "$T0_MS" "$PG_STARTED1"

f1_row R25 "리셋 직후 1561 은 200,000 이다" \
  "votes_1561_after_reset=200000 · reset.strategy=WAL_LOG" \
  r25 "$F1"

f1_row R26 "smoke 는 감시 경로가 더러워도 진행하고 기록한다" \
  "git.commit = HEAD($HEAD0) · git.dirty=true · git.status 에 $FX_CONF" \
  r26 "$F1" "$HEAD0" "$FX_CONF"

# 행 R27: 기본 REDIS_ENABLED=false 로 두 앱을 재생성한다
R27_WANT="두 앱 inspect env REDIS_ENABLED=false · StartedAt > 검사 시작 · 기동 이후 로그에 'Vote 초기화 완료' 0 · manifest redis_enabled 값 일치"
if [ -z "$F1" ]; then
  fail R27 "기본 REDIS_ENABLED=false 로 두 앱을 재생성한다" "$R27_WANT" "$F1_NOTE"
else
  RES27="$(jsj r27m "$F1")"
  if [ "$APP_OK27" = "1" ] && [ "${RES27%%$'\t'*}" = "ok" ]; then
    pass R27 "$(printf '%s / ' "${APP_NOTES27[@]}" | sed 's# / $##') · ${RES27#*$'\t'}"
  else
    fail R27 "기본 REDIS_ENABLED=false 로 두 앱을 재생성한다" "$R27_WANT" \
      "$(printf '%s / ' "${APP_NOTES27[@]}" | sed 's# / $##') · manifest: ${RES27#*$'\t'}"
  fi
fi

# 행 R28: 측정 전에 Redis 를 비운다
if [ -z "$F1" ]; then
  fail R28 "측정 전에 Redis 를 비운다" "$REDIS_KEY 없음 · redis_flushall=OK" "$F1_NOTE"
else
  RES28="$(jsj r28m "$F1")"
  if [ "$KEY1" = "0" ] && [ "${RES28%%$'\t'*}" = "ok" ]; then
    pass R28 "EXISTS $REDIS_KEY=0 · ${RES28#*$'\t'}"
  else
    fail R28 "측정 전에 Redis 를 비운다" "EXISTS $REDIS_KEY=0 · redis_flushall=OK" "EXISTS $REDIS_KEY=$KEY1 · ${RES28#*$'\t'}"
  fi
fi

# 행 R30: 측정 중 모니터링을 정지한다 (manifest + 폴링 관측 — 계획 §11)
N_POLL30="$(grep -c '' "$MON_POLL_LOG" || true)"
N_STOP30="$(grep -c 'kbo-prometheus=exited kbo-grafana=exited$' "$MON_POLL_LOG" || true)"
STATES30="$(cut -d' ' -f2- "$MON_POLL_LOG" | LC_ALL=C sort | uniq -c | sed 's/^ *//' | paste -sd',' - || true)"
MON0_RUNNING=0
[ "$MON0" = "kbo-prometheus=running kbo-grafana=running" ] && MON0_RUNNING=1
POLL_NOTE30="폴링 ${N_POLL30}회 중 둘 다 exited ${N_STOP30}회 (상태별: ${STATES30:-없음}) · 검사 시작 때 $MON0"
OK30P=0
[ "$MON0_RUNNING" = "1" ] && [ "${N_STOP30:-0}" -ge 1 ] && OK30P=1
R30_WANT="manifest running_containers 에 kbo-prometheus · kbo-grafana 없음, kbo-postgres · kbo-app-1 · kbo-app-2 · kbo-nginx · kbo-redis 있음 · 검사 시작 때 둘 다 running 이고 smoke 중 폴링에서 둘 다 exited 인 표본 ≥1"
if [ -z "$F1" ]; then
  fail R30 "측정 중 모니터링을 정지한다" "$R30_WANT" "$F1_NOTE · $POLL_NOTE30"
else
  RES30="$(jsj r30 "$F1")"
  V30="${RES30%%$'\t'*}"
  if [ "$V30" = "ok" ] && [ "$OK30P" = "1" ]; then
    pass R30 "manifest: ${RES30#*$'\t'} · $POLL_NOTE30"
  else
    fail R30 "측정 중 모니터링을 정지한다" "$R30_WANT" \
      "manifest: $([ "$V30" = "ok" ] && echo 맞음 || echo "${RES30#*$'\t'}") · $POLL_NOTE30$([ "$MON0_RUNNING" = "1" ] || echo ' (검사 시작 때 둘 다 running 이 아니라 정지를 관측할 수 없음 — 판정 불가)')"
  fi
fi

# 행 R31: 끝나면 모니터링을 되돌린다
if [ -n "$F1" ] && [ "$MON1" = "$MON0" ]; then
  pass R31 "실행 후 $MON1 = 검사 시작 때"
else
  fail R31 "끝나면 모니터링을 되돌린다" "실행 후 prometheus · grafana 상태 = 검사 시작 때 ($MON0)" "${F1_NOTE:+$F1_NOTE · }실행 후 $MON1"
fi

f1_row R32 "회차마다 두 앱 health 를 확인한다" "runs 3개 · 각 k6_exit 0 · health_before/after ok · valid=true" r32 "$F1"

# 행 R32b: 정상 회차는 실패율과 함께 유효로 남는다 (R32 보강 · R47 의 짝 — 계획 §13)
f1_row R32b "정상 회차는 실패율과 함께 유효로 남는다" \
  "F1 runs 3개 · 각 runs[].ranking_failed_rate = 0 · valid=true" \
  r32b "$F1"

f1_row R33 "k6 요약에 지표가 있고 실제 랭킹은 실패 0 이다" \
  "run별 http_reqs count>0 · rate · http_req_duration med · p(95) · p(99) · ranking_failed 0 · vus=10 · url=$EXPECTED_URL" \
  r33 "$F1"

f1_row R34 "회차 덤프에는 그 회차의 랭킹 요청만 담긴다" \
  "run별 pgss 의 'GROUP BY p.player_id' 행 1개 · calls = 그 회차 k6 성공 요청 수 · shared_blks_hit+read > 0" \
  r34 "$F1"

f1_row R35 "wait_event 를 1초 간격으로 샘플한다" \
  "헤더에 샘플 시각 · wait_event_type · wait_event · state · run별 서로 다른 샘플 시각 ≥ 5 · 인접 간격 중앙값 0.5~2.0초" \
  r35 "$F1"

f1_row R36 "docker stats 에 BlockIO 가 담긴다" \
  "run별 kbo-postgres · kbo-app-1 · kbo-app-2 행 각 ≥1 · CPU · 메모리 · BlockIO 열" \
  r36 "$F1"

f1_row R37 "pg_stat_io 가 담긴다" "헤더에 backend_type · object · context · reads · hits · 행 ≥1" r37 "$F1"

f1_row R38 "EXPLAIN 에 버퍼와 실행 시간이 있다" "explain.txt 에 'Buffers: shared' · 'Execution Time' · 'Limit'" r38 "$F1"

# 행 R39: 샘플러가 남지 않는다
if [ -n "$F1" ] && [ "$SAMPLER1" = "0" ]; then
  pass R39 "실행 후 pg_stat_activity 의 $SAMPLER_APP 0"
else
  fail R39 "샘플러가 남지 않는다" "실행 후 pg_stat_activity 의 application_name=$SAMPLER_APP 0" "${F1_NOTE:+$F1_NOTE · }$SAMPLER_APP=$SAMPLER1"
fi

# R43 기준 — F1 파일 집합 · sha256 · mtime
dir_snap "${F1:-$PROBE_SMOKE_DIR/_none}" "$WORK_DIR/f1.before"

# ──────────────────────────────────────────────
# ⑥ K1 — k6 직접 실행: 형태가 틀린 응답은 실패로 센다
# ──────────────────────────────────────────────
K1_SUM="$WORK_DIR/k1_summary.json"
RC_K1=0
(cd "$ROOT_DIR" && MSYS_NO_PATHCONV=1 timeout -k 10 120 k6 run -e SMOKE=1 -e "URL=$APP_URL/health" -e VUS=1 -e DURATION=2s \
  -e "SUMMARY_PATH=$(native_path "$K1_SUM")" "$RANKING_JS") >"$WORK_DIR/k1.out" 2>&1 || RC_K1=$?
RES_K1="$(jsj k1 "$(native_path "$K1_SUM")")"
if [ "${RES_K1%%$'\t'*}" = "ok" ]; then
  pass K1 "k6 run URL=$APP_URL/health VUS=1 DURATION=2s → ${RES_K1#*$'\t'} (k6 exit=$RC_K1)"
else
  fail K1 "형태가 틀린 응답은 실패로 센다" "SUMMARY_PATH 요약의 ranking_failed 실패율 = 1 · http_reqs > 0" \
    "${RES_K1#*$'\t'} · k6 exit=$RC_K1 · 출력: $(tr -d '\r' <"$WORK_DIR/k1.out" | grep -vE '^[[:space:]]*$' | tail -3 | tr '\n' ' ' | cut -c1-240)"
fi

# ──────────────────────────────────────────────
# ⑥-2 R47 — 응답 실패율이 1% 를 넘는 회차는 무효로 남는다 (계획 §13 배치: K1 뒤 · 실패 실행 앞)
#   URL 은 이 실행에만 넘긴다 (run_exp 가 RUN_CLEAR 로 URL 을 지운 뒤 할당한 값만 넣는다)
# ──────────────────────────────────────────────
echo "[실행] 무효 회차 smoke (URL=$APP_URL/health $BADURL_ID --base E0 --smoke)"
run_exp badurl "$RUN_TIMEOUT" "URL=$APP_URL/health" -- "$BADURL_ID" --base E0 --smoke
RC_BU="$(rc_of badurl)"
BU_LIST="$(subdirs "$BADURL_SMOKE_DIR")"
N_BU="$(count_lines "$BU_LIST")"
BU=""
[ "$RC_BU" = "0" ] && [ "$N_BU" = "1" ] && [ -f "$ROOT_DIR/$BU_LIST/manifest.json" ] && BU="$BU_LIST"
INV_BU=0
err_has badurl "무효 회차" && INV_BU=1
R47_WANT="exit 0 · stderr 에 '무효 회차' · manifest status=completed · runs 3개 모두 valid=false · 각 ranking_failed_rate=1 · 각 k6_exit=0"
echo "[실행] 무효 회차 smoke exit=$RC_BU · $BADURL_SMOKE_DIR 아래 폴더 ${N_BU}개 · 대상=${BU:-없음}"

# 행 R47: 응답 실패율이 1% 를 넘는 회차는 무효로 남는다
if [ -z "$BU" ]; then
  fail R47 "응답 실패율이 1% 를 넘는 회차는 무효로 남는다" "$R47_WANT" \
    "판정 불가 — 실행 exit 0 · 출력 폴더 1개 · manifest.json 이 있어야 판정한다 ($(script_note badurl) · $BADURL_SMOKE_DIR 아래 폴더 ${N_BU}개$([ "$N_BU" = "1" ] && [ ! -f "$ROOT_DIR/$BU_LIST/manifest.json" ] && echo " · manifest.json 없음"))"
else
  RES47="$(jsj r47 "$BU")"
  V47="${RES47%%$'\t'*}"
  if [ "$V47" = "ok" ] && [ "$INV_BU" = "1" ]; then
    pass R47 "URL=$APP_URL/health $BADURL_ID --base E0 --smoke → exit=0 · stderr 에 '무효 회차' · ${RES47#*$'\t'} ($BU)"
  else
    fail R47 "응답 실패율이 1% 를 넘는 회차는 무효로 남는다" "$R47_WANT" \
      "exit=$RC_BU · stderr 에 '무효 회차' $([ "$INV_BU" = "1" ] && echo 있음 || echo 없음) · manifest: $([ "$V47" = "ok" ] && echo "맞음 (${RES47#*$'\t'})" || echo "${RES47#*$'\t'}") ($BU)"
  fi
fi

# ──────────────────────────────────────────────
# ⑦ 실패 실행 — R40–R42
# ──────────────────────────────────────────────
echo "[실행] 실패 실행 ($FAIL_ID --base $FAIL_ID --smoke)"
run_exp fail "$RUN_TIMEOUT" -- "$FAIL_ID" --base "$FAIL_ID" --smoke
RC_FAIL="$(rc_of fail)"
LOCK40="$(lock_state)"
DIV0=0
err_has fail "division by zero" && DIV0=1

# 행 R40: 도중에 실패해도 lock 을 지운다
if [ "$RC_FAIL" != "0" ] && [ "$DIV0" = "1" ] && [ "$LOCK40" = "없음" ]; then
  pass R40 "exit=$RC_FAIL · stderr 에 'division by zero' · lock 없음"
else
  fail R40 "도중에 실패해도 lock 을 지운다" "exit≠0 · stderr 에 'division by zero' · lock 없음" \
    "$(script_note fail) · lock=$LOCK40"
fi

# 행 R41: 실패해도 모니터링과 앱을 되돌린다
MON41="$(mon_state)"
wait_apps
IFS=$'\t' read -r V41 S41 <<<"$(check_db_6)"
if [ "$DIV0" = "1" ] && [ "$MON41" = "$MON0" ] && [ "$V41" = "ok" ]; then
  pass R41 "실패 후 $MON41 = 시작 때 · /check/db — $S41"
else
  fail R41 "실패해도 모니터링과 앱을 되돌린다" \
    "(도중 실패 확인: stderr 'division by zero') · prometheus · grafana 상태 = 시작 때 ($MON0) · /check/db app-1 · app-2 ok" \
    "도중 실패 $([ "$DIV0" = "1" ] && echo 확인 || echo "미확인 ($(script_note fail))") · $MON41 · /check/db $V41 ($S41)"
fi

# 행 R42: 실패한 실행은 완료로 표시되지 않는다
FAIL_DIRS="$(subdirs "$FAIL_SMOKE_DIR")"
R42_BAD=()
R42_NOTES=()
if [ -n "$FAIL_DIRS" ]; then
  while IFS= read -r d; do
    res="$(jsj notcompleted "$d/manifest.json")"
    R42_NOTES+=("$d: ${res#*$'\t'}")
    [ "${res%%$'\t'*}" = "ok" ] || R42_BAD+=("$d")
  done <<<"$FAIL_DIRS"
fi
if [ "$DIV0" = "1" ] && [ "${#R42_BAD[@]}" = "0" ]; then
  pass R42 "실패 실행 폴더 $(count_lines "$FAIL_DIRS")개 — ${R42_NOTES[*]:-manifest 없음}"
else
  fail R42 "실패한 실행은 완료로 표시되지 않는다" \
    "(도중 실패 확인) · $FAIL_SMOKE_DIR 아래 실행 폴더의 manifest status ≠ completed (또는 manifest 없음)" \
    "도중 실패 $([ "$DIV0" = "1" ] && echo 확인 || echo 미확인) · ${R42_NOTES[*]:-폴더 없음}"
fi

# ──────────────────────────────────────────────
# ⑧ fixture 제거 → smoke #2 (--base E0) — R43–R46
# ──────────────────────────────────────────────
remove_fixtures
echo "[실행] fixture 제거 · smoke #2 ($PROBE_ID --base E0 --smoke)"
tree_snap pre2
run_exp smoke2 "$RUN_TIMEOUT" -- "$PROBE_ID" --base E0 --smoke
tree_snap post2
RC_S2="$(rc_of smoke2)"
dir_snap "${F1:-$PROBE_SMOKE_DIR/_none}" "$WORK_DIR/f1.after"
F2_LIST="$(subdirs "$PROBE_SMOKE_DIR" | grep -vxF -- "${F1:-//없음//}" || true)"
N_F2="$(count_lines "$F2_LIST")"
F2=""
[ "$N_F2" = "1" ] && [ -f "$ROOT_DIR/$F2_LIST/manifest.json" ] && F2="$F2_LIST"
F2_NOTE="F2 없음으로 판정 불가 (smoke #2 $(script_note smoke2) · 새 폴더 ${N_F2}개)"
echo "[실행] smoke #2 exit=$RC_S2 · F2=${F2:-없음}"

# 행 R43: 같은 ID 로 다시 실행해도 기존 산출물이 바뀌지 않는다
F1_SAME=0
cmp -s "$WORK_DIR/f1.before" "$WORK_DIR/f1.after" && F1_SAME=1
N_F1_FILES="$(grep -c '' "$WORK_DIR/f1.before" || true)"
if [ -n "$F1" ] && [ "$F1_SAME" = "1" ] && [ "$N_F1_FILES" != "0" ] && [ -n "$F2" ]; then
  pass R43 "F1 파일 ${N_F1_FILES}개 sha256 · mtime · 크기 불변 · 새 폴더 F2=$F2 에 manifest.json"
else
  fail R43 "같은 ID 로 다시 실행해도 기존 산출물이 바뀌지 않는다" \
    "F1 파일 집합 · sha256 · mtime 불변 · 새 폴더 F2 1개에 manifest.json" \
    "${F1_NOTE:-F1=$F1} · F1 파일 ${N_F1_FILES}개 $([ "$F1_SAME" = "1" ] && echo 불변 || echo "변경: $(diff "$WORK_DIR/f1.before" "$WORK_DIR/f1.after" | grep -E '^[<>]' | head -3 | tr '\n' ' ' | cut -c1-240)") · ${F2:+F2=$F2}${F2:-$F2_NOTE}"
fi

# f2_row <행> <동작> <기대> <판정> [인자...] — F2 가 없으면 판정 불가로 실패
f2_row() {
  if [ -z "$F2" ]; then
    fail "$1" "$2" "$3" "$F2_NOTE"
    return 0
  fi
  judge_row "$@"
}

f2_row R44 "빈 기준 목록이면 아무것도 얹지 않는다" \
  "F2 applies=[] · pg_conf=base · show.shared_buffers 128MB sourcefile base.conf · show.work_mem sourcefile ≠ $PROBE_ID.conf" \
  r44 "$F2" "$PROBE_ID.conf"

f2_row R45 "리셋이 이전 실험 DDL 을 되돌린다" \
  "F2 votes_indexes 이름 집합 = {votes_pkey, uidx_user_game, idx_votes_game, idx_votes_player} · votes_1561_after_reset=200000" \
  r45 "$F2"

# 행 R46: 실행이 작업 트리에 파일을 남기거나 다시 쓰지 않는다
DIFF46="$(tree_diff pre2 post2 "smoke #2")"
if [ "$RC_S2" = "0" ] && [ -z "$DIFF46" ]; then
  pass R46 "smoke #2 exit=0 · 직전 · 직후 git status 경로별 상태 · mtime · 크기 동일"
else
  fail R46 "실행이 작업 트리에 파일을 남기거나 다시 쓰지 않는다" \
    "smoke #2 exit=0 · 직전 · 직후 tree_snap 동일 (gitignore 인 _smoke/ 제외)" \
    "smoke #2 $(script_note smoke2) ·${DIFF46:- 작업 트리 차이 없음}"
fi

# ──────────────────────────────────────────────
# 행 R29: .env 를 건드리지 않는다 (모든 실행이 끝난 뒤 비교)
# ──────────────────────────────────────────────
ENV_SHA1="$(sha256sum -- "$ROOT_DIR/.env" | cut -d' ' -f1)"
ENV_MTIME1="$(stat -c '%y' -- "$ROOT_DIR/.env")"
if [ -n "$F1" ] && [ "$ENV_SHA1" = "$ENV_SHA0" ] && [ "$ENV_MTIME1" = "$ENV_MTIME0" ]; then
  pass R29 ".env sha256 · mtime 불변 (smoke 성공 · 실패 실행 · smoke #2 이후)"
else
  fail R29 ".env 를 건드리지 않는다" "smoke 실행 뒤 .env sha256 · mtime = 검사 시작 때" \
    "${F1_NOTE:+$F1_NOTE · }sha256 ${ENV_SHA0:0:12}… → ${ENV_SHA1:0:12}… · mtime $ENV_MTIME0 → $ENV_MTIME1"
fi

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "PREP-4 run: 전 행 통과 (R1–R47, R9a, R11a, R32b, K1)"
  exit 0
fi
echo "PREP-4 run: 실패 행 ${FAILED_ROWS[*]}"
exit 1
