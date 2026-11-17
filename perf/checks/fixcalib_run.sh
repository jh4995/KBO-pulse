#!/usr/bin/env bash
# ──────────────────────────────────────────────
# FIX-MIXED-CALIB 인수 검사 — k6 버전 거부 · load_out_of_range 기록 · 경계 실행(쓰기 잠금) · 요약 형식 회귀
#   (명세표 행 #26–#42, #49, 위치 FR — 컨테이너와 kbo_db 를 바꾼다)
#
# 사용법:  bash perf/checks/fixcalib_run.sh
# 전제:    perf/.experiment.lock 이 없다. docker 데몬이 응답한다. 저장소 루트에 .env 가 있다.
#          curl · git · k6 · node · timeout · sha256sum 이 있다 (node 는 JSON 판정용).
#          override 구성(bash perf/scripts/compose.sh up …)으로 postgres · app-1 · app-2 · nginx · redis 가 실행 중이다.
#          kbo_db 가 있고 TEMPLATE_DB 가 템플릿(datistemplate)으로 있다. perf/bases/E0.list 가 있다.
#          이 검사의 실험 ID(_fixcalib_main · _fixcalib_shim · _fixcalib_edge · _fixcalib_read)의 출력 경로
#          (perf/results/<ID> · perf/results/_smoke/<ID>)와 자기 적용물(perf/pg/<ID>.conf · perf/sql/experiments/<ID>.sql)이 없다 —
#          특히 perf/results/_fixcalib_main/card.md 가 없어야 한다 (거부 행 #26–#28 의 전제: 카드가 없어 본 측정이 늘 거부된다).
# 환경변수 (기본값):
#   PG_USER=kbo_user                컨테이너 안 psql 사용자
#   APP_URL=http://localhost        nginx 주소
#   APP_WAIT=60                     앱이 /check/db 200 을 낼 때까지 기다리는 최대 시간(초)
#   TEMPLATE_DB=kbo_perf_template   리셋 원본 템플릿 DB
#   RUN_TIMEOUT=600                 smoke 실행 1회의 상한(초) — 넘으면 TERM (shim · read smoke)
#   EDGE_TIMEOUT=900                경계 실행(#37)의 상한(초) — 회차 30초 · 회차마다 준비 (약 5분 예상)
#   REFUSE_TIMEOUT=60               본 측정 거부 행(#26–#28) 실행 1회의 상한(초)
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 행:   거부      #26 다른 k6 면 본 측정 거부 · #27 고정 버전이면 버전 거부 줄 없음 · #28 env 로 핀을 바꿀 수 없다
#       shim      #29 smoke 는 버전이 달라도 경고만 · #30 manifest k6_version = 첫 줄 그대로 · #31 runs[] 에 load_out_of_range ·
#                 #32 ≠ 0 이면 회차마다 경고 · #33 유효 판정에 넣지 않는다 · #34 env 투표 VU 가 구성 기록에 남는다
#       경계      #35 runs[] 두 키가 숫자 · #36 0 이면 경고 없음 · #37 잠금이 부하 중에 걸렸다 · #38 투표 dropped 는 투표 VU 상한 도달 때만 ·
#                 #39 잠금은 지연만, 실패 없음 · #40 v2.3.0 혼합 요약은 표준 2칸 JSON · #49 혼합 요약에 활성 VU 최댓값
#       read      #41 v2.3.0 read 요약도 표준 형식 · 실패율 판정 같음
#       금지      #42 보정 근거 폴더(_smoke/E0/)를 건드리지 않는다
#       (#1–#25 · #43 · #50 은 perf/checks/fixcalib_static.sh 다 — 이 파일에 없다)
#
# ── run_experiment.sh 계약 (이 검사가 읽는 형식 — GREEN 은 이 형식을 그대로 쓴다) ──
#   k6 버전 판정은 lock 전에 한다. `k6 version` 첫 줄을 lib.sh k6_version_ok 로 본다 (고정 버전 K6_VERSION_PIN 은 lib.sh 의
#     값만 — 호출 환경의 K6_VERSION_PIN 은 무시된다, #28).
#     본 측정: 다르면 거부 사유 하나 — stderr 의 `거부:` 로 시작하는 줄 하나에 설치된 버전(예 2.0.0-rc1)과 고정 버전(2.3.0)을 함께 담는다 (#26).
#     --smoke: 거부하지 않고 stderr 경고 — '경고' 와 설치된 버전(예 2.0.0-rc1)을 함께 담은 줄 (#29).
#     버전 사유 `거부:` 줄 판정 = `거부:` 줄 중 'K6_VERSION_PIN' · '2.3.0' · '2.0.0' · '9.9.9' · '버전' · 'version'(대소문자 무시) 중 하나가 든 줄.
#   manifest k6_version = `k6 version` 첫 줄 그대로 (CR 제거) (#30).
#   mixed runs[]: load_out_of_range = 그 회차 요약 최상위 load_out_of_range (정수) (#31 · #35). dropped_iterations 는 PREP-5 그대로 (#35).
#     load_out_of_range ≠ 0 이면 회차마다 stderr 경고 줄 하나 — '경고' · 'load_out_of_range' · '회차 <n>' 을 함께 담는다 (#32).
#     0 이면 그 경고가 없다 (#36). valid 판정식에는 넣지 않는다 (#33).
#   params.mixed (= 회차 1 요약 config) 에 vote_pre_vus · vote_max_vus (#34 · #38). 요약 최상위 vus_peak (정수 — k6 vus 지표 max) (#38 · #49).
#   #38 (FIX-MIXED-READRATE 게이트 3 — 기존테스트변경 #43): runs[].vote_dropped_iterations 가 0, 또는 > 0 이면 그 회차 vus_peak ≥ vote_max_vus + 1
#     (투표 VU 상한 도달 + probe). vote_dropped_iterations 가 숫자가 아니면 실패. 랭킹 dropped 는 #38 에서 보지 않는다 (회차 경고 몫).
#     옛 판정 vus_peak ≥ vote_max_vus + ranking_max_vus + 1 은 랭킹 VU 전부가 활성이라는 전제라 open 랭킹에서 성립하지 않는다.
#   mixed 투표 VU env VOTE_PRE_VUS · VOTE_MAX_VUS 는 lib.sh MIXED_ENV 로 넘긴다 (#29 · #34).
#
# ── PATH shim (게이트 1 Q7) — WORK_DIR(mktemp, 저장소 밖) 아래 bin 디렉터리의 `k6` bash 스크립트 ──
#   `k6 version` (인자 하나) 만 SHIM_LINE(아래)을 출력하고, 나머지 명령은 실제 k6(검사 시작 때 `command -v k6`)로 그대로 넘긴다.
#   #29 의 shim 은 추가로 `k6 run … mixed_1561.js` 가 끝난 뒤 인자의 SUMMARY_PATH=<경로> 요약(저장소 기준, cwd = 저장소 루트)에서
#   최상위 줄 `  "load_out_of_range": <수>` 를 3 으로 바꿔 쓰고 WORK_DIR/shim.log 에 한 줄 남긴다 (#31 의 전제 — 3줄).
#
# ── 경계 실행 (#35–#40, #49 — 게이트 1 Q3) ──
#   VOTE_RATE = k6 inspect 기본 구성(SMOKE 없이)의 vote.rate · RANKING_RATE = 같은 구성의 ranking.rate (FIX-MIXED-READRATE 기존테스트변경 #43 —
#   옛 RANKING_VUS=20 은 초기화 거부) · SMOKE_DURATION=30s · PROBE_TIMEOUT=30s 로
#   `_fixcalib_edge --base E0 --test mixed --smoke` 를 백그라운드로 실행하고, stdout 을 0.5초마다 읽어 회차마다 `[회차 n] k6 <시간> …`
#   (`[회차 n] k6 exit=` 줄 제외) 이 나오면 LOCK_DELAY(10)초 뒤 별도 psql 세션(kbo_db)에서
#   `BEGIN; LOCK TABLE votes IN SHARE MODE; SELECT pg_sleep(LOCK_SECONDS=4); COMMIT;` 를 백그라운드로 건다 (실제 병렬 — 순차 호출로 대신하지 않는다).
#   잠금 세션마다 시작 · 끝 시각과 exit 를 WORK_DIR/lock<n>.json 에 남긴다. #37 은 그 잠금이 회차 runs[n].started_at ~ ended_at 안에서
#   exit 0 으로 끝났는지도 본다 (부하 중에 걸렸다는 근거).
#
# 주의: 컨테이너와 kbo_db 를 실제로 바꾼다 (리셋 · postgres · app 재생성). 순서:
#         ① 전제 ② 시작 상태 · _smoke/E0 기록 · 정리 무장 ③ 거부 #26 · #27 · #28 (각각 직전 · 직후 상태 비교)
#         ④ shim smoke (#29–#34) ⑤ 경계 smoke + 병렬 잠금 (#35–#40, #49) ⑥ read smoke (#41) ⑦ #42
#       run_experiment.sh 는 저장소 루트에서 `timeout` 으로 감싸 부르고, PG_CONF · 자원 제한 6개 · REDIS_ENABLED · VUS · DURATION · WARMUP ·
#       URL · SMOKE* · SUMMARY_PATH · mixed k6 env 14개 · K6_VERSION_PIN 을 지운 뒤 행이 정한 값만 넣는다 (기본값 판정).
#       거부 행은 VUS=1 DURATION=1s WARMUP=0s 로 부른다. 카드가 없어 늘 거부된다 — 전제(카드 없음)를 시작 때 확인하고, #27 · #28 은 카드 사유
#       `거부:` 줄을, #26–#28 모두 결과 폴더 · lock 이 생기지 않았음을 함께 본다 (거부되지 않은 본 측정이 돌았다면 그 출력은 trap 이 지운다).
#       판정 가능 조건 — smoke 행은 그 실행이 exit 0 이고 _smoke/<ID>/ 아래 폴더가 정확히 1개 · manifest.json 이 있을 때만 통과할 수 있다.
#         아니면 "판정 불가"로 실패한다 (출처: prep5_run.sh smoke_dir).
#       trap 정리: _smoke/_fixcalib_* 출력 · perf/results/_fixcalib_main(전제에서 없음을 확인했다) · 남은 경계 실행 · 잠금 세션.
#         맨 끝(모든 판정 뒤)에 환경 복구 — PG_CONF=base 로 postgres 재생성 → .env 값으로 app-1 · app-2 재생성 → nginx 재시작 → 두 앱 확인
#         (출처: prep5_run.sh restore_env). lock 이 있으면 건너뛴다. 실패해도 판정 · exit 코드는 바꾸지 않고 경고만 한다.
#       이 검사의 임시 파일(shim 포함)은 전부 WORK_DIR(mktemp, 저장소 밖)에 둔다.
#
# RED 기록 (스텁: K6_VERSION_PIN="" · k6_version_ok 미구현, run_experiment.sh 버전 판정 · runs[].load_out_of_range 없음,
#           mixed_1561.js 투표 VU 50/400 고정 · vote_pre_vus · vote_max_vus · vus_peak 없음):
#       실패 예상 — #26(버전 `거부:` 줄 없음) · #29(버전 경고 없음) · #31 · #35(runs[] 키 없음) · #32(경고 없음) · #34 · #38 · #49(키 없음).
#       통과 예상 — #27 · #28(버전 판정이 없어 버전 거부 줄 0) · #30(k6_version 기록은 PREP-4 그대로) · #33(valid 판정 불변) ·
#         #36(요약 load_out_of_range 0 · 경고 없음) · #37 · #39(잠금 · 실패 없음은 구현과 무관) · #40 · #41(요약 형식 회귀) · #42(금지 가드).
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../scripts/lib.sh
source "$ROOT_DIR/perf/scripts/lib.sh"

RUN_TIMEOUT="${RUN_TIMEOUT:-600}"
EDGE_TIMEOUT="${EDGE_TIMEOUT:-900}"
REFUSE_TIMEOUT="${REFUSE_TIMEOUT:-60}"

RUN_SH="perf/scripts/run_experiment.sh"
MIXED_JS="perf/k6/mixed_1561.js"

MAIN_ID="_fixcalib_main"
SHIM_ID="_fixcalib_shim"
EDGE_ID="_fixcalib_edge"
READ_ID="_fixcalib_read"
ALL_IDS=("$MAIN_ID" "$SHIM_ID" "$EDGE_ID" "$READ_ID")
SMOKE_ROOT="perf/results/_smoke"
CARD_MAIN="perf/results/$MAIN_ID/card.md"
# 보정 근거 폴더의 상위 (#42)
CALIB_PARENT="$SMOKE_ROOT/E0"

# shim 이 내는 `k6 version` 첫 줄 (이 머신의 이전 k6 — PREP-5 manifest 의 값)
SHIM_LINE='k6.exe v2.0.0-rc1 (commit/fb943a6a80, go1.26.2, windows/amd64)'
SHIM_VER="2.0.0-rc1"
PIN_EXPECTED="2.3.0"
# 버전 사유 `거부:` 줄 판정 (헤더 계약)
VERSION_REFUSE_RE='K6_VERSION_PIN|2\.3\.0|2\.0\.0|9\.9\.9|버전|[Vv][Ee][Rr][Ss][Ii][Oo][Nn]'
# #29 의 투표 VU env
SHIM_PRE_VUS=40
SHIM_MAX_VUS=60
# 게이트 1 Q3 — 경계 잠금 (회차마다 `[회차 n] k6` 뒤 LOCK_DELAY 초에 LOCK_SECONDS 초 동안)
LOCK_DELAY=10
LOCK_SECONDS=4
LOCK_SQL="BEGIN; LOCK TABLE votes IN SHARE MODE; SELECT pg_sleep($LOCK_SECONDS); COMMIT;"
# 경계 실행 구성 (VOTE_RATE · RANKING_RATE 는 k6 inspect 기본 구성에서 읽는다 — FIX-MIXED-READRATE #43: RANKING_VUS=20 → RANKING_RATE)
EDGE_DURATION=30s
EDGE_PROBE_TIMEOUT=30s

MON_CONTAINERS=(kbo-prometheus kbo-grafana)
STATE_CONTAINERS=(kbo-postgres kbo-app-1 kbo-app-2)
# lib.sh MIXED_ENV 의 사본 (FIX-MIXED-CALIB 의 투표 VU 2개 · FIX-MIXED-READRATE #43 의 랭킹 env 4개 포함 — 없어진 RANKING_VUS 도 지운다)
MIXED_ENV_ALL=(VOTE_RATE RANKING_VUS RANKING_RATE RANKING_PRE_VUS RANKING_MAX_VUS RANKING_ONLY PROBE_INTERVAL POLL_INTERVAL PROBE_TIMEOUT
               PROBE_PLAYER LOAD_USER_START LOAD_USER_END PROBE_USER_START PROBE_USER_END FAULT_VOTE_PLAYER FAULT_POLL_URL VOTE_PRE_VUS VOTE_MAX_VUS)
# run_experiment 호출 전에 지우는 환경변수 (CLEAR_VARS + 측정 파라미터 + mixed k6 env + 버전 핀)
RUN_CLEAR=("${CLEAR_VARS[@]}" REDIS_ENABLED VUS DURATION WARMUP URL SMOKE SMOKE_VUS SMOKE_DURATION SMOKE_WARMUP SUMMARY_PATH
           "${MIXED_ENV_ALL[@]}" K6_VERSION_PIN)

# ──────────────────────────────────────────────
# 정리 (trap)
# ──────────────────────────────────────────────
WORK_DIR="$(mktemp -d)"
OUT_ARMED=0
ENV_RESTORE_ARMED=0
EDGE_PID=""
LOCK_PIDS=()

# restore_env — 측정 상태로 남은 컨테이너를 기본 구성으로 되돌린다 (출처: perf/checks/prep5_run.sh, 판정 없음 · 실패는 경고하고 1)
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

# stop_background — 남은 경계 실행 · 잠금 세션을 끝낸다 (여러 번 불러도 된다)
stop_background() {
  local p
  if [ -n "$EDGE_PID" ] && kill -0 "$EDGE_PID" 2>/dev/null; then
    echo "[정리] 경계 실행(pid $EDGE_PID)을 끝낸다" >&2
    kill "$EDGE_PID" 2>/dev/null || true
    wait "$EDGE_PID" 2>/dev/null || true
  fi
  for p in ${LOCK_PIDS[@]+"${LOCK_PIDS[@]}"}; do
    kill "$p" 2>/dev/null || true
    wait "$p" 2>/dev/null || true
  done
  LOCK_PIDS=()
}

cleanup() {
  local rc=$? id d
  stop_background
  if [ "$OUT_ARMED" = "1" ]; then
    for id in "${ALL_IDS[@]}"; do
      d="$ROOT_DIR/$SMOKE_ROOT/$id"
      [ -e "$d" ] && rm -rf -- "$d"
    done
    if [ -e "$ROOT_DIR/perf/results/$MAIN_ID" ]; then
      echo "[정리] perf/results/$MAIN_ID 를 지운다 (검사 시작 때 없었다)" >&2
      rm -rf -- "${ROOT_DIR:?}/perf/results/$MAIN_ID"
    fi
  fi
  # 환경 복구 — 모든 판정 뒤 (판정 · exit 코드는 바꾸지 않는다, 실패는 경고만)
  if [ "$ENV_RESTORE_ARMED" = "1" ]; then
    restore_env || echo "[정리] 경고: 환경 복구가 끝까지 되지 않았다 (판정 · exit 코드는 그대로)" >&2
  fi
  rm -rf "$WORK_DIR"
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# ──────────────────────────────────────────────
# 공용 함수 (출처: perf/checks/prep5_run.sh)
# ──────────────────────────────────────────────

# native_path <경로> — Windows(Git Bash)면 cygpath -m 으로 바꾼다 (k6 · node 는 네이티브 프로그램). Linux 는 그대로
native_path() {
  if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi
}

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

# script_note <이름> — "exit=<rc> · stderr: <마지막 5줄>"
script_note() { printf 'exit=%s · stderr: %s' "$(rc_of "$1")" "$(err_of "$1")"; }

# db_oid_of <name> — pg_database oid (없으면 빈 문자열)
db_oid_of() { psql_q postgres "SELECT oid FROM pg_database WHERE datname = '$1'"; }

# started_at <컨테이너> — State.StartedAt (없으면 "없음")
started_at() { docker inspect -f '{{.State.StartedAt}}' "$1" 2>/dev/null | tr -d '\r' || echo "없음"; }

# cstatus <컨테이너> — State.Status (없으면 "없음")
cstatus() { docker inspect -f '{{.State.Status}}' "$1" 2>/dev/null | tr -d '\r' || echo "없음"; }

# state_snap <이름> — 상태 기록: lock · kbo_db oid · 컨테이너 StartedAt · 모니터링 상태 (+ perf/ 아래 디렉터리 목록)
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

# state_diff <기준> <비교> — 달라진 상태와 새 디렉터리 (같으면 빈 문자열)
state_diff() {
  local changed newdirs out=""
  changed="$(LC_ALL=C awk -F'=' 'NR == FNR { a[$1] = $0; next } a[$1] != $0 { print a[$1] " → " $0 }' \
    "$WORK_DIR/$1.state" "$WORK_DIR/$2.state" | paste -sd',' -)"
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

# smoke_dir <이름> <ID> — 그 실행이 exit 0 이고 _smoke/<ID>/ 아래 폴더가 정확히 1개 · manifest.json 이 있으면 그 경로, 아니면 빈 출력
smoke_dir() {
  local list n
  list="$(subdirs "$SMOKE_ROOT/$2")"
  n="$(count_lines "$list")"
  if [ "$(rc_of "$1")" = "0" ] && [ "$n" = "1" ] && [ -f "$ROOT_DIR/$list/manifest.json" ]; then printf '%s' "$list"; fi
}

# smoke_note <이름> <ID> — 판정 불가 사유
smoke_note() {
  local n
  n="$(count_lines "$(subdirs "$SMOKE_ROOT/$2")")"
  printf '판정 불가 — 실행 exit 0 · %s 아래 폴더 1개 · manifest.json 이 있어야 판정한다 (%s · 폴더 %s개)' "$SMOKE_ROOT/$2" "$(script_note "$1")" "$n"
}

# refuse_lines <이름> — run_exp stderr 에서 `거부:` 로 시작하는 줄 ("<stderr 줄 번호>:<내용>", CR 제거)
refuse_lines() { tr -d '\r' <"$WORK_DIR/$1.err" | grep -nE '^거부:' || true; }

# version_refuse_lines <이름> — `거부:` 줄 중 버전 사유 줄 (헤더 계약 VERSION_REFUSE_RE)
version_refuse_lines() { refuse_lines "$1" | grep -E -- "$VERSION_REFUSE_RE" || true; }

# refuse_note <이름> — `거부:` 줄 수와 앞 3줄 (판정 메모)
refuse_note() {
  local lines
  lines="$(refuse_lines "$1")"
  printf "거부: 줄 %s개 [%s]" "$(count_lines "$lines")" "$(printf '%s' "$lines" | head -3 | cut -d: -f2- | paste -sd'/' - | cut -c1-300)"
}

# refuse_run <이름> [env 할당...] -- <인자...> — 직전 상태 기록 → 본 측정 실행(REFUSE_TIMEOUT) → 직후 상태 기록
refuse_run() {
  local name="$1"
  shift
  state_snap "$name.before"
  run_exp "$name" "$REFUSE_TIMEOUT" VUS=1 DURATION=1s WARMUP=0s "$@"
  state_snap "$name.after"
}

# refuse_guard <이름> — 거부 행 공통 확인 (exit 1 · 결과 폴더 · lock 없음 · 상태 불변). 맞으면 빈 출력, 아니면 문제 목록
refuse_guard() {
  local name="$1" rc out="" diff
  rc="$(rc_of "$name")"
  [ "$rc" = "1" ] || out="$out exit=$rc(기대 1$([ "$rc" != "124" ] || echo ' — timeout'));"
  [ ! -e "$ROOT_DIR/perf/results/$MAIN_ID" ] || out="$out perf/results/$MAIN_ID 생김(본 측정이 돌았을 수 있음);"
  diff="$(state_diff "$name.before" "$name.after")"
  [ -z "$diff" ] || out="$out$diff"
  printf '%s' "${out# }"
}

# card_refused <이름> — `거부:` 줄 중 카드 경로가 든 줄이 있으면 0 (거부 행의 전제: 카드가 없어 늘 거부된다)
card_refused() { refuse_lines "$1" | grep -qF -- "$CARD_MAIN"; }

# err_lines <이름> <문자열>... — run_exp stderr(CR 제거)에서 모든 문자열이 든 줄
err_lines() {
  local name="$1" sel n
  shift
  sel="$(tr -d '\r' <"$WORK_DIR/$name.err")"
  for n in "$@"; do sel="$(printf '%s\n' "$sel" | grep -F -- "$n" || true)"; done
  printf '%s' "$sel" | sed '/^$/d'
}

# e0_snap <이름> — _smoke/E0/ 아래 폴더 목록 + 폴더마다 manifest.json sha256 (#42)
e0_snap() {
  local d
  {
    for d in $(subdirs "$CALIB_PARENT"); do
      if [ -f "$ROOT_DIR/$d/manifest.json" ]; then
        printf '%s %s\n' "$d" "$(sha256sum -- "$ROOT_DIR/$d/manifest.json" | cut -d' ' -f1)"
      else
        printf '%s (manifest 없음)\n' "$d"
      fi
    done
  } >"$WORK_DIR/$1.e0"
}

# make_shim <디렉터리> <요약 덮어쓰기 0|1> — <디렉터리>/k6 PATH shim (헤더 계약)
make_shim() {
  local dir="$1" rewrite="$2"
  mkdir -p -- "$dir"
  {
    echo '#!/usr/bin/env bash'
    echo '# fixcalib_run.sh 가 만든 PATH shim — `k6 version` 만 바꾸고 나머지는 실제 k6 로 넘긴다 (WORK_DIR 아래, 검사가 끝나면 지운다)'
    printf 'REAL_K6=%q\n' "$REAL_K6"
    printf 'SHIM_LINE=%q\n' "$SHIM_LINE"
    printf 'REWRITE=%q\n' "$rewrite"
    printf 'SHIM_LOG=%q\n' "$WORK_DIR/shim.log"
    cat <<'SH'
if [ "$#" = "1" ] && [ "$1" = "version" ]; then
  printf '%s\n' "$SHIM_LINE"
  exit 0
fi
rc=0
"$REAL_K6" "$@" || rc=$?
if [ "$REWRITE" = "1" ] && [ "${1:-}" = "run" ]; then
  sum=""
  mixed=0
  for a in "$@"; do
    case "$a" in
      SUMMARY_PATH=*) sum="${a#SUMMARY_PATH=}" ;;
      *mixed_1561.js) mixed=1 ;;
    esac
  done
  if [ "$mixed" = "1" ] && [ -n "$sum" ] && [ -f "$sum" ]; then
    before="$(sed -nE 's/^  "load_out_of_range": ([0-9]+).*/\1/p' "$sum" | head -n 1)"
    sed -E 's/^(  "load_out_of_range": )[0-9]+/\13/' "$sum" >"$sum.shimtmp" && mv -f -- "$sum.shimtmp" "$sum"
    after="$(sed -nE 's/^  "load_out_of_range": ([0-9]+).*/\1/p' "$sum" | head -n 1)"
    echo "rewrite $sum before=${before:-없음} after=${after:-없음}" >>"$SHIM_LOG"
  fi
fi
exit "$rc"
SH
  } >"$dir/k6"
  chmod +x "$dir/k6"
}

# lock_job <회차> — LOCK_DELAY 초 뒤 별도 psql 세션(kbo_db)에서 votes SHARE 잠금 LOCK_SECONDS 초. 결과 → WORK_DIR/lock<n>.json
lock_job() {
  local n="$1" rc=0 t0 t1
  sleep "$LOCK_DELAY"
  t0="$(now_iso)"
  printf '%s\n' "$LOCK_SQL" \
    | (cd "$ROOT_DIR" && timeout -k 5 60 docker compose exec -T postgres psql -X -q -v ON_ERROR_STOP=1 -U "$PG_USER" -d "$MEASURE_DB") \
    >"$WORK_DIR/lock$n.out" 2>"$WORK_DIR/lock$n.err" || rc=$?
  t1="$(now_iso)"
  printf '{"n": %s, "rc": %s, "start": %s, "end": %s, "err": %s}\n' "$n" "$rc" "$(json_str "$t0")" "$(json_str "$t1")" \
    "$(json_str "$(tr -d '\r' <"$WORK_DIR/lock$n.err" | tail -n 2 | tr '\n' ' ')")" >"$WORK_DIR/lock$n.json"
}

# edge_run — 경계 실행을 백그라운드로 띄우고 stdout 을 따라가며 회차마다 lock_job 을 병렬로 건다 (헤더 계약).
#   stdout → edge.out, stderr → edge.err, 종료 코드 → edge.rc. 건 잠금 회차는 edge.locks 에 줄마다
edge_run() {
  local unset_args=() v rc=0 n alive started=" "
  for v in "${RUN_CLEAR[@]}"; do unset_args+=("-u" "$v"); done
  : >"$WORK_DIR/edge.out"
  : >"$WORK_DIR/edge.err"
  : >"$WORK_DIR/edge.locks"
  (cd "$ROOT_DIR" && env "${unset_args[@]}" "VOTE_RATE=$R_MAIN" ${EDGE_RANK_ASSIGN[@]+"${EDGE_RANK_ASSIGN[@]}"} "SMOKE_DURATION=$EDGE_DURATION" \
      "PROBE_TIMEOUT=$EDGE_PROBE_TIMEOUT" timeout -k 15 "$EDGE_TIMEOUT" bash "$RUN_SH" "$EDGE_ID" --base E0 --test mixed --smoke) \
    >"$WORK_DIR/edge.out" 2>"$WORK_DIR/edge.err" &
  EDGE_PID=$!
  while :; do
    alive=0
    kill -0 "$EDGE_PID" 2>/dev/null && alive=1
    for n in $(tr -d '\r' <"$WORK_DIR/edge.out" | grep -E '^\[회차 [0-9]+\] k6 ' | grep -vF '] k6 exit=' \
               | sed -E 's/^\[[^0-9]*([0-9]+)\].*/\1/' || true); do
      case "$started" in *" $n "*) continue ;; esac
      started="$started$n "
      echo "$n" >>"$WORK_DIR/edge.locks"
      echo "[경계] 회차 $n k6 시작 확인 — ${LOCK_DELAY}초 뒤 votes SHARE 잠금 ${LOCK_SECONDS}초 (별도 세션, 병렬)"
      lock_job "$n" &
      LOCK_PIDS+=("$!")
    done
    [ "$alive" = "1" ] || break
    sleep 0.5
  done
  wait "$EDGE_PID" || rc=$?
  EDGE_PID=""
  echo "$rc" >"$WORK_DIR/edge.rc"
  for n in ${LOCK_PIDS[@]+"${LOCK_PIDS[@]}"}; do wait "$n" 2>/dev/null || true; done
  LOCK_PIDS=()
}

# ──────────────────────────────────────────────
# 판정기 (node) — manifest · k6 요약을 읽어 "ok<TAB>요약" 또는 "ng<TAB>실제" 를 출력한다
# ──────────────────────────────────────────────
cat >"$WORK_DIR/judge.js" <<'JS'
const fs = require("fs");
const path = require("path");

const out = (ok, msg) =>
  process.stdout.write((ok ? "ok" : "ng") + "\t" + String(msg).replace(/[\t\r\n]+/g, " ").slice(0, 900));
const readJSON = (p) => JSON.parse(fs.readFileSync(p, "utf8"));
const man = (dir) => readJSON(path.join(dir, "manifest.json"));
const num = (x) => (typeof x === "number" ? x : typeof x === "string" && x.trim() !== "" ? Number(x) : NaN);
const obj = (x) => (x && typeof x === "object" && !Array.isArray(x) ? x : null);
const J = JSON.stringify;
const RUNS = ["run1", "run2", "run3"];
const runsOf = (m) => (Array.isArray(m.runs) ? m.runs : null);
const sumText = (dir, r) => fs.readFileSync(path.join(dir, r, "k6_summary.json"), "utf8");
const sums = (dir) => RUNS.map((r) => JSON.parse(sumText(dir, r)));
const need3 = (runs, bad) => { if (!runs || runs.length !== 3) bad.push("runs " + (runs ? runs.length + "개" : "배열 아님")); };
// toMs — ISO 시각 → epoch ms (출처: prep5_run.sh)
function toMs(v) {
  let s = String(v == null ? "" : v).trim();
  s = s.replace(/^(\d{4}-\d{2}-\d{2})[ T]/, "$1T").replace(/(\.\d{3})\d+/, "$1");
  return Date.parse(s);
}
// metric — k6 요약에서 지표 (최상위 <이름> 또는 metrics.<이름>.values) (출처: prep5_run.sh)
function metric(s, name) {
  if (s == null) return undefined;
  if (s[name] !== undefined) return s[name];
  const m = s.metrics && s.metrics[name];
  if (m) return m.values || m;
  return undefined;
}
function rateOf(x) {
  if (typeof x === "number") return x;
  if (x && typeof x === "object" && typeof x.rate === "number") return x.rate;
  return NaN;
}
// stdFmt — CR 제거 텍스트가 JSON.stringify(JSON.parse(t), null, 2) + "\n" 과 같은지 (#40 · #41)
function stdFmt(dir, bad, note) {
  RUNS.forEach((r) => {
    let t;
    try { t = sumText(dir, r).replace(/\r/g, ""); } catch (e) { bad.push(r + " 요약 없음"); return; }
    let want;
    try { want = JSON.stringify(JSON.parse(t), null, 2) + "\n"; } catch (e) { bad.push(r + " JSON 아님: " + e.message.slice(0, 80)); return; }
    if (t !== want) {
      let i = 0;
      while (i < t.length && t[i] === want[i]) i++;
      const ln = t.slice(0, i).split("\n").length;
      bad.push(r + " 표준 2칸 형식과 다름 (줄 " + ln + ": 실제 " + J(t.split("\n")[ln - 1]) + " · 기대 " + J(want.split("\n")[ln - 1]) + ")");
    } else note.push(r + " " + t.length + "자 표준");
  });
}

const H = {
  // #29 — completed
  r29(dir) {
    const m = man(dir);
    m.status === "completed" ? out(true, "status=completed") : out(false, "status=" + J(m.status));
  },
  // #30 — manifest k6_version = shim 첫 줄
  r30(dir, line) {
    const m = man(dir);
    m.k6_version === line ? out(true, "k6_version=" + J(m.k6_version)) : out(false, "k6_version=" + J(m.k6_version) + " (기대 " + J(line) + ")");
  },
  // #31 — runs[0..2].load_out_of_range = 3
  r31(dir, want) {
    const runs = runsOf(man(dir));
    const bad = [];
    need3(runs, bad);
    (runs || []).forEach((r, i) => { if (r.load_out_of_range !== num(want)) bad.push("runs[" + i + "].load_out_of_range=" + J(r.load_out_of_range)); });
    bad.length ? out(false, bad.join(", ")) : out(true, "runs 3개 load_out_of_range=" + want);
  },
  // #33 — 회차 valid = true
  r33(dir) {
    const runs = runsOf(man(dir));
    const bad = [];
    need3(runs, bad);
    (runs || []).forEach((r, i) => { if (r.valid !== true) bad.push("runs[" + i + "].valid=" + J(r.valid)); });
    bad.length ? out(false, bad.join(", ")) : out(true, "runs 3개 valid=true");
  },
  // #34 — params.mixed.vote_pre_vus · vote_max_vus
  r34(dir, pre, max) {
    const x = obj((obj(man(dir).params) || {}).mixed);
    const bad = [];
    if (!x) bad.push("params.mixed=" + J(x));
    else {
      if (x.vote_pre_vus !== num(pre)) bad.push("params.mixed.vote_pre_vus=" + J(x.vote_pre_vus) + " (기대 " + pre + ")");
      if (x.vote_max_vus !== num(max)) bad.push("params.mixed.vote_max_vus=" + J(x.vote_max_vus) + " (기대 " + max + ")");
    }
    bad.length ? out(false, bad.join(", ")) : out(true, "params.mixed.vote_pre_vus=" + x.vote_pre_vus + " · vote_max_vus=" + x.vote_max_vus);
  },
  // #35 — runs[] load_out_of_range · dropped_iterations 정수
  r35(dir) {
    const runs = runsOf(man(dir));
    const bad = [], note = [];
    need3(runs, bad);
    (runs || []).forEach((r, i) => {
      for (const k of ["load_out_of_range", "dropped_iterations"]) if (!Number.isInteger(r[k])) bad.push("runs[" + i + "]." + k + "=" + J(r[k]));
      note.push("run" + (i + 1) + " load_out_of_range " + r.load_out_of_range + " · dropped " + r.dropped_iterations);
    });
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / "));
  },
  // #36 — 요약 load_out_of_range 0 (회차마다)
  r36(dir) {
    const bad = [];
    sums(dir).forEach((s, i) => { if (s.load_out_of_range !== 0) bad.push(RUNS[i] + " 요약 load_out_of_range=" + J(s.load_out_of_range)); });
    bad.length ? out(false, bad.join(", ")) : out(true, "run1~3 요약 load_out_of_range 0");
  },
  // #37 — 회차마다 lock_sessions > 0 · vote.max ≥ (잠금 − 1s) · 잠금 세션이 그 회차 안에서 exit 0
  r37(dir, lockSec, ...lockFiles) {
    const runs = runsOf(man(dir));
    const S = sums(dir);
    const bad = [], note = [];
    need3(runs, bad);
    const minMax = (num(lockSec) - 1) * 1000;
    (runs || []).forEach((r, i) => {
      const t = RUNS[i];
      const lw = obj(r.lock_wait) || {};
      if (!(num(lw.lock_sessions) > 0)) bad.push("runs[" + i + "].lock_wait=" + J(r.lock_wait));
      const vmax = num((obj(metric(S[i], "vote")) || {}).max);
      if (!(vmax >= minMax)) bad.push(t + " vote.max=" + J((obj(metric(S[i], "vote")) || {}).max) + " (기대 ≥ " + minMax + ")");
      let lk = null;
      try { lk = readJSON(lockFiles[i]); } catch (e) { bad.push(t + " 잠금 세션 기록 없음 (회차 " + (i + 1) + " 의 '[회차 n] k6' 줄을 못 봤거나 잠금이 끝나지 않음)"); }
      if (lk) {
        if (lk.rc !== 0) bad.push(t + " 잠금 세션 exit=" + lk.rc + " " + J(lk.err));
        const a = toMs(r.started_at), b = toMs(r.ended_at), s = toMs(lk.start), e = toMs(lk.end);
        if (!(s >= a && e <= b)) bad.push(t + " 잠금 " + lk.start + "~" + lk.end + " 이 회차 " + r.started_at + "~" + r.ended_at + " 밖");
      }
      note.push(t + " lock_sessions " + lw.lock_sessions + " · vote.max " + (Number.isFinite(vmax) ? vmax.toFixed(0) : vmax) + "ms" + (lk ? " · 잠금 " + lk.start + "~" + lk.end : ""));
    });
    bad.length ? out(false, bad.join(", ") + " | " + note.join(" / ")) : out(true, note.join(" / "));
  },
  // #38 — 투표 dropped 0 이거나 vus_peak ≥ vote_max_vus + 1 · params.mixed pre = max = 기본값
  //   (FIX-MIXED-READRATE 게이트 3 — 기존테스트변경 #43: 투표 VU 상한 도달 + probe. 랭킹 dropped 는 보지 않는다)
  r38(dir, wantPre, wantMax) {
    const m = man(dir);
    const runs = runsOf(m);
    const S = sums(dir);
    const x = obj((obj(m.params) || {}).mixed) || {};
    const bad = [], note = [];
    need3(runs, bad);
    if (x.vote_pre_vus !== num(wantPre)) bad.push("params.mixed.vote_pre_vus=" + J(x.vote_pre_vus) + " (기대 " + wantPre + ")");
    if (x.vote_max_vus !== num(wantMax)) bad.push("params.mixed.vote_max_vus=" + J(x.vote_max_vus) + " (기대 " + wantMax + ")");
    const cap = num(x.vote_max_vus) + 1;
    (runs || []).forEach((r, i) => {
      const d = r.vote_dropped_iterations, vp = S[i] ? S[i].vus_peak : undefined;
      if (typeof d !== "number" || !Number.isFinite(d)) bad.push("runs[" + i + "].vote_dropped_iterations=" + J(d) + " (숫자 아님)");
      else if (d > 0 && !(num(vp) >= cap)) bad.push("runs[" + i + "] vote_dropped " + d + " 인데 " + RUNS[i] + " vus_peak=" + J(vp) + " < vote_max_vus + 1 = " + cap + " (투표 VU 상한 전 dropped — k6 쪽 VU 부족)");
      note.push(RUNS[i] + " vote_dropped " + J(d) + " · vus_peak " + J(vp));
    });
    if (!Number.isFinite(cap)) bad.push("params.mixed vote_max_vus=" + J(x.vote_max_vus) + " (상한 계산 불가)");
    bad.length ? out(false, bad.join(", ") + " | " + note.join(" / ")) : out(true, "params.mixed pre " + x.vote_pre_vus + " = max " + x.vote_max_vus + " · " + note.join(" / ") + " (상한 " + cap + ")");
  },
  // #39 — vote_failed_rate 0 · vote_status 201 뿐 · 1561 등식 true
  r39(dir) {
    const runs = runsOf(man(dir));
    const S = sums(dir);
    const bad = [], note = [];
    need3(runs, bad);
    (runs || []).forEach((r, i) => {
      if (num(r.vote_failed_rate) !== 0) bad.push("runs[" + i + "].vote_failed_rate=" + J(r.vote_failed_rate));
      const st = obj(metric(S[i], "vote_status"));
      if (!st || J(Object.keys(st)) !== J(["201"])) bad.push(RUNS[i] + " vote_status=" + J(metric(S[i], "vote_status")));
      if (r.votes_1561_consistent !== true) bad.push("runs[" + i + "].votes_1561_consistent=" + J(r.votes_1561_consistent));
      note.push(RUNS[i] + " " + J(st));
    });
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / ") + " · vote_failed_rate 0 · votes_1561_consistent true");
  },
  // #40 — 혼합 요약 표준 2칸 JSON
  r40(dir) {
    const bad = [], note = [];
    stdFmt(dir, bad, note);
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / "));
  },
  // #41 — read 요약 표준 형식 · runs[].ranking_failed_rate = 요약 ranking_failed.rate
  r41(dir) {
    const m = man(dir);
    const runs = runsOf(m);
    const bad = [], note = [];
    need3(runs, bad);
    stdFmt(dir, bad, note);
    (runs || []).forEach((r, i) => {
      let s = null;
      try { s = JSON.parse(sumText(dir, RUNS[i])); } catch (e) { return; }
      const want = rateOf(metric(s, "ranking_failed"));
      if (!(Number.isFinite(want) && r.ranking_failed_rate === want)) bad.push("runs[" + i + "].ranking_failed_rate=" + J(r.ranking_failed_rate) + " ≠ 요약 ranking_failed.rate " + J(want));
      note.push("run" + (i + 1) + " ranking_failed_rate " + r.ranking_failed_rate);
    });
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / "));
  },
  // #49 — 요약 최상위 vus_peak 정수 · 1 ≤ vus_peak ≤ vote_max_vus + ranking_max_vus + 1
  //   (FIX-MIXED-READRATE 기존테스트변경 #43 — 랭킹이 open 이라 하한은 고정 VU 수가 아니라 1 · 상한의 랭킹 몫은 ranking_max_vus)
  r49(dir) {
    const x = obj((obj(man(dir).params) || {}).mixed) || {};
    const lo = 1, hi = num(x.vote_max_vus) + num(x.ranking_max_vus) + 1;
    const bad = [], note = [];
    if (!Number.isFinite(hi)) bad.push("params.mixed ranking_max_vus=" + J(x.ranking_max_vus) + " · vote_max_vus=" + J(x.vote_max_vus));
    sums(dir).forEach((s, i) => {
      const v = s.vus_peak;
      if (!Number.isInteger(v)) bad.push(RUNS[i] + " vus_peak=" + J(v));
      else if (!(v >= lo && v <= hi)) bad.push(RUNS[i] + " vus_peak=" + v + " (기대 " + lo + "~" + hi + ")");
      note.push(RUNS[i] + " vus_peak " + J(v));
    });
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / ") + " (" + lo + "~" + hi + ")");
  },
  // inspect_kv — k6 inspect 출력에서 vote 시나리오 "rate pre max" + ranking 시나리오 rate (FIX-MIXED-READRATE #43, 없으면 '-') (못 읽으면 빈 출력)
  inspect_kv(file) {
    const s = fs.readFileSync(file, "utf8");
    const i = s.indexOf("{");
    try {
      const sc = JSON.parse(i < 0 ? s : s.slice(i)).scenarios || {};
      const v = sc.vote || {}, k = sc.ranking || {};
      process.stdout.write([v.rate, v.preAllocatedVUs, v.maxVUs, k.rate === undefined ? "-" : k.rate].join(" "));
    } catch (e) { /* 빈 출력 */ }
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

# dir_row <행> <동작> <기대> <폴더> <판정 불가 사유> <판정> [인자...] — 폴더가 없으면 판정 불가로 실패
dir_row() {
  local row="$1" act="$2" want="$3" dir="$4" why="$5"
  shift 5
  if [ -z "$dir" ]; then
    fail "$row" "$act" "$want" "$why"
    return 0
  fi
  judge_row "$row" "$act" "$want" "$@"
}

# ──────────────────────────────────────────────
# ① 전제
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
if [ ! -f "$ROOT_DIR/perf/bases/E0.list" ]; then
  echo "[전제] perf/bases/E0.list 가 없습니다" >&2
  exit 2
fi
for id in "${ALL_IDS[@]}"; do
  for f in "perf/results/$id" "$SMOKE_ROOT/$id" "perf/pg/$id.conf" "perf/sql/experiments/$id.sql"; do
    if [ -e "$ROOT_DIR/$f" ]; then
      echo "[전제] $f 가 이미 있습니다 — 이 검사가 만든 것이 아니므로 지우지 않는다" >&2
      exit 2
    fi
  done
done
# 거부 행의 전제 — 카드가 없어 본 측정이 늘 거부된다 (위에서 perf/results/$MAIN_ID 가 없음을 확인했다)
if [ "$(card_state "$ROOT_DIR" "$MAIN_ID")" != "missing" ]; then
  echo "[전제] $CARD_MAIN 이 있다 — 거부 행(#26–#28)이 본 측정을 실제로 돌릴 수 있어 시작하지 않는다" >&2
  exit 2
fi
REAL_K6="$(command -v k6)"
case "$REAL_K6" in
  /*) ;;
  *) echo "[전제] 실제 k6 의 절대 경로를 찾지 못했습니다 (command -v k6 = '$REAL_K6')" >&2; exit 2 ;;
esac

# k6 inspect 기본 구성 (SMOKE 없이) — 경계 실행 VOTE_RATE · RANKING_RATE · #38 의 기본 투표 VU
(cd "$ROOT_DIR" && MSYS_NO_PATHCONV=1 k6 inspect "$MIXED_JS") >"$WORK_DIR/inspect_base.out" 2>&1 || true
read -r R_MAIN PRE_MAIN MAX_MAIN RANK_MAIN <<<"$(jsj inspect_kv "$(native_path "$WORK_DIR/inspect_base.out")")"
# 경계 실행의 랭킹 도착률 (FIX-MIXED-READRATE #43) — 기본 구성 ranking.rate 를 못 읽으면(구현 전) 넘기지 않고 경고만 한다
#   (그러면 경계 실행은 mixed_1561.js 의 기본 랭킹 구성으로 돌고, #38 · #49 가 params.mixed.ranking_max_vus 로 판정한다)
EDGE_RANK_ASSIGN=()
if [[ "${RANK_MAIN:-}" =~ ^[1-9][0-9]*$ ]]; then
  EDGE_RANK_ASSIGN=("RANKING_RATE=$RANK_MAIN")
else
  echo "[준비] 경고: k6 inspect 기본 구성의 ranking.rate 를 읽지 못했다 ('${RANK_MAIN:-}') — 경계 실행에 RANKING_RATE 를 넘기지 않는다" >&2
fi
if ! [[ "${R_MAIN:-}" =~ ^[1-9][0-9]*$ ]]; then
  echo "[전제] k6 inspect $MIXED_JS 기본 구성의 vote.rate 를 읽지 못했습니다 ($(tr -d '\r' <"$WORK_DIR/inspect_base.out" | tail -2 | tr '\n' ' ' | cut -c1-200))" >&2
  exit 2
fi

# ──────────────────────────────────────────────
# ② 시작 상태 · _smoke/E0 기록 · 정리 무장
# ──────────────────────────────────────────────
HEAD0="$(git -C "$ROOT_DIR" rev-parse HEAD | tr -d '\r')"
e0_snap e0_before
OUT_ARMED=1          # 전제에서 출력 경로가 없음을 확인했다 — 이후 생기면 trap 이 지운다
ENV_RESTORE_ARMED=1  # 여기부터 컨테이너를 바꿀 수 있다 — trap 이 끝에서 기본 구성으로 되돌린다
SHIM_VER_DIR="$WORK_DIR/shim_version/bin"
SHIM_SUM_DIR="$WORK_DIR/shim_summary/bin"
make_shim "$SHIM_VER_DIR" 0
make_shim "$SHIM_SUM_DIR" 1
SHIM_CHECK="$(PATH="$SHIM_VER_DIR:$PATH" k6 version 2>&1 | head -n 1 | tr -d '\r' || true)"
echo "[준비] 검사 시작 $(date -u +%Y-%m-%dT%H:%M:%SZ) · HEAD=$HEAD0 · 실제 k6 $REAL_K6 ($(k6 version 2>&1 | head -n 1 | tr -d '\r'))"
echo "[준비] shim k6 version → '$SHIM_CHECK' · k6 기본 구성 vote rate=$R_MAIN · pre=$PRE_MAIN · max=$MAX_MAIN · _smoke/E0 폴더 $(count_lines "$(cat "$WORK_DIR/e0_before.e0")")개"
if [ "$SHIM_CHECK" != "$SHIM_LINE" ]; then
  echo "[전제] PATH shim 이 동작하지 않습니다 (k6 version → '$SHIM_CHECK')" >&2
  exit 2
fi

# ──────────────────────────────────────────────
# ③ 본 측정 거부 #26 · #27 · #28 (카드 없음 — 늘 거부)
# ──────────────────────────────────────────────

# 행 #26: 다른 k6 면 본 측정 거부
refuse_run r26 "PATH=$SHIM_VER_DIR:$PATH" -- "$MAIN_ID" --base E0
BAD26="$(refuse_guard r26)"
VL26="$(refuse_lines r26 | grep -F -- "$SHIM_VER" | grep -F -- "$PIN_EXPECTED" || true)"
[ -n "$VL26" ] || BAD26="$BAD26 \`거부:\` 줄 하나에 '$SHIM_VER' 와 '$PIN_EXPECTED' 가 함께 없음;"
if [ -z "$BAD26" ]; then
  pass 26 "shim k6('$SHIM_VER') + 카드 없음 → exit 1 · '$(printf '%s' "$VL26" | head -n 1 | cut -d: -f2- | cut -c1-200)' · lock · 결과 폴더 없음 · 상태 불변"
else
  fail 26 "다른 k6 면 본 측정 거부" \
    "PATH shim(k6 version → '$SHIM_LINE') · 카드 없음 · VUS=1 DURATION=1s WARMUP=0s $MAIN_ID --base E0 → exit 1 · stderr \`거부:\` 줄 하나에 '$SHIM_VER' 와 '$PIN_EXPECTED' · lock 없음 · perf/results/$MAIN_ID 없음 · kbo_db oid · 컨테이너 StartedAt 불변" \
    "$BAD26 · $(refuse_note r26) · $(script_note r26)"
fi

# 행 #27: 고정 버전이면 버전 거부 줄 없음 (#26 의 짝)
refuse_run r27 -- "$MAIN_ID" --base E0
BAD27="$(refuse_guard r27)"
card_refused r27 || BAD27="$BAD27 카드 사유 \`거부:\` 줄 없음(전제 — 카드가 없어 거부되어야 한다);"
VL27="$(version_refuse_lines r27)"
[ -z "$VL27" ] || BAD27="$BAD27 버전 사유 \`거부:\` 줄 $(count_lines "$VL27")개: $(printf '%s' "$VL27" | head -n 1 | cut -d: -f2- | cut -c1-160);"
if [ -z "$BAD27" ]; then
  pass 27 "실제 k6 + 카드 없음 → exit 1 (카드 사유 $CARD_MAIN) · 버전 사유 \`거부:\` 줄 0 · 상태 불변"
else
  fail 27 "고정 버전이면 버전 거부 줄 없음" \
    "실제 k6 · 카드 없음 · 같은 명령 → exit 1 · \`거부:\` 줄에 카드 경로 $CARD_MAIN · 버전 사유 \`거부:\` 줄 0 · lock · 결과 폴더 없음 · 상태 불변" \
    "$BAD27 · $(refuse_note r27) · $(script_note r27)"
fi

# 행 #28: env 로 핀을 바꿀 수 없다
refuse_run r28 K6_VERSION_PIN=9.9.9 -- "$MAIN_ID" --base E0
BAD28="$(refuse_guard r28)"
card_refused r28 || BAD28="$BAD28 카드 사유 \`거부:\` 줄 없음(전제 — 카드가 없어 거부되어야 한다);"
VL28="$(version_refuse_lines r28)"
[ -z "$VL28" ] || BAD28="$BAD28 버전 사유 \`거부:\` 줄 $(count_lines "$VL28")개: $(printf '%s' "$VL28" | head -n 1 | cut -d: -f2- | cut -c1-160);"
if [ -z "$BAD28" ]; then
  pass 28 "실제 k6 + K6_VERSION_PIN=9.9.9 + 카드 없음 → exit 1 (카드 사유) · 버전 사유 \`거부:\` 줄 0 · 상태 불변"
else
  fail 28 "env 로 핀을 바꿀 수 없다" \
    "실제 k6 · 호출 환경 K6_VERSION_PIN=9.9.9 · 카드 없음 · 같은 명령 → exit 1 · \`거부:\` 줄에 카드 경로 · 버전 사유 \`거부:\` 줄 0 · 상태 불변" \
    "$BAD28 · $(refuse_note r28) · $(script_note r28)"
fi

# ──────────────────────────────────────────────
# ④ shim smoke — 버전 경고 · load_out_of_range 3 (#29–#34)
# ──────────────────────────────────────────────
echo "[실행] shim smoke ($SHIM_ID --base E0 --test mixed --smoke · shim k6 '$SHIM_VER' + 요약 load_out_of_range → 3 · VOTE_PRE_VUS=$SHIM_PRE_VUS VOTE_MAX_VUS=$SHIM_MAX_VUS) — 약 4분"
: >"$WORK_DIR/shim.log"
run_exp shim "$RUN_TIMEOUT" "PATH=$SHIM_SUM_DIR:$PATH" "VOTE_PRE_VUS=$SHIM_PRE_VUS" "VOTE_MAX_VUS=$SHIM_MAX_VUS" -- \
  "$SHIM_ID" --base E0 --test mixed --smoke
SH="$(smoke_dir shim "$SHIM_ID")"
SH_NOTE="$(smoke_note shim "$SHIM_ID")"
N_REWRITE="$(grep -c '^rewrite ' "$WORK_DIR/shim.log" || true)"
echo "[실행] shim smoke $(script_note shim | cut -c1-120) · 대상=${SH:-없음} · shim 요약 덮어쓰기 ${N_REWRITE}회"

# 행 #29: smoke 는 버전이 달라도 경고만
WARN29="$(err_lines shim '경고' "$SHIM_VER")"
if [ -z "$SH" ]; then
  fail 29 "smoke 는 버전이 달라도 경고만" "exit 0 · stderr '경고' + '$SHIM_VER' 줄 · completed" "$SH_NOTE"
else
  RES29="$(jsj r29 "$SH")"
  if [ "${RES29%%$'\t'*}" = "ok" ] && [ -n "$WARN29" ]; then
    pass 29 "shim smoke exit=0 · ${RES29#*$'\t'} · 경고 줄 '$(printf '%s' "$WARN29" | head -n 1 | cut -c1-200)'"
  else
    fail 29 "smoke 는 버전이 달라도 경고만" \
      "shim k6('$SHIM_LINE') · --smoke → exit 0 · stderr 한 줄에 '경고' 와 '$SHIM_VER' · manifest status completed" \
      "stderr '경고'+'$SHIM_VER' 줄 $(count_lines "$WARN29")개 · manifest: ${RES29#*$'\t'}"
  fi
fi

dir_row 30 "manifest k6_version = 첫 줄 그대로" \
  "shim smoke manifest k6_version = '$SHIM_LINE'" \
  "$SH" "$SH_NOTE" r30 "$SH" "$SHIM_LINE"

# 행 #31: runs[] 에 load_out_of_range — shim 이 세 회차 요약을 3 으로 덮어썼을 때만 판정한다
if [ -n "$SH" ] && [ "$N_REWRITE" != "3" ]; then
  fail 31 "runs[] 에 load_out_of_range" "runs[0..2].load_out_of_range = 3" \
    "판정 불가 — shim 요약 덮어쓰기 ${N_REWRITE}회 (기대 3): $(tr -d '\r' <"$WORK_DIR/shim.log" | paste -sd'/' - | cut -c1-240)"
else
  dir_row 31 "runs[] 에 load_out_of_range" \
    "shim 이 회차 요약 load_out_of_range 를 3 으로 바꾼 smoke → manifest runs[0..2].load_out_of_range = 3" \
    "$SH" "$SH_NOTE" r31 "$SH" 3
fi

# 행 #32: ≠ 0 이면 회차마다 경고
BAD32=()
WARN32="$(err_lines shim '경고' 'load_out_of_range')"
for n in 1 2 3; do
  printf '%s\n' "$WARN32" | grep -qE "회차 $n([^0-9]|$)" || BAD32+=("회차 $n 줄 없음")
done
if [ -z "$SH" ]; then
  fail 32 "≠ 0 이면 회차마다 경고" "stderr '경고' · 'load_out_of_range' · '회차 n' 줄 3개 (n = 1 · 2 · 3)" "$SH_NOTE"
elif [ "${#BAD32[@]}" = "0" ] && [ "$(count_lines "$WARN32")" = "3" ]; then
  pass 32 "stderr '경고' + 'load_out_of_range' 줄 3개 — 회차 1 · 2 · 3"
else
  fail 32 "≠ 0 이면 회차마다 경고" \
    "shim smoke(회차마다 load_out_of_range 3) stderr 에 '경고' · 'load_out_of_range' 가 든 줄 정확히 3개 · 각각 '회차 1' · '회차 2' · '회차 3'" \
    "그런 줄 $(count_lines "$WARN32")개 · ${BAD32[*]:-회차 번호는 맞음} · '$(printf '%s' "$WARN32" | head -n 1 | cut -c1-160)'"
fi

dir_row 33 "유효 판정에 넣지 않는다" \
  "shim smoke manifest runs 3개 valid = true (load_out_of_range 3 이어도)" \
  "$SH" "$SH_NOTE" r33 "$SH"

dir_row 34 "env 투표 VU 가 구성 기록에 남는다" \
  "VOTE_PRE_VUS=$SHIM_PRE_VUS VOTE_MAX_VUS=$SHIM_MAX_VUS → manifest params.mixed.vote_pre_vus $SHIM_PRE_VUS · vote_max_vus $SHIM_MAX_VUS" \
  "$SH" "$SH_NOTE" r34 "$SH" "$SHIM_PRE_VUS" "$SHIM_MAX_VUS"

# ──────────────────────────────────────────────
# ⑤ 경계 smoke — 회차마다 쓰기 잠금 병렬 (#35–#40, #49)
# ──────────────────────────────────────────────
echo "[실행] 경계 smoke ($EDGE_ID --base E0 --test mixed --smoke · VOTE_RATE=$R_MAIN ${EDGE_RANK_ASSIGN[*]:-RANKING_RATE 없음} SMOKE_DURATION=$EDGE_DURATION PROBE_TIMEOUT=$EDGE_PROBE_TIMEOUT · 회차마다 ${LOCK_DELAY}초 뒤 잠금 ${LOCK_SECONDS}초) — 약 5분"
edge_run
EG="$(smoke_dir edge "$EDGE_ID")"
EG_NOTE="$(smoke_note edge "$EDGE_ID")"
LOCK_ARGS=()
for n in 1 2 3; do LOCK_ARGS+=("$(native_path "$WORK_DIR/lock$n.json")"); done
echo "[실행] 경계 smoke $(script_note edge | cut -c1-120) · 대상=${EG:-없음} · 잠금 건 회차: $(paste -sd',' - <"$WORK_DIR/edge.locks")"
for n in 1 2 3; do [ -f "$WORK_DIR/lock$n.json" ] && echo "[실행]   잠금 $(tr -d '\r\n' <"$WORK_DIR/lock$n.json")"; done

dir_row 35 "runs[] 두 키가 숫자" \
  "경계 실행 manifest 회차마다 runs[].load_out_of_range · dropped_iterations 정수" \
  "$EG" "$EG_NOTE" r35 "$EG"

# 행 #36: 0 이면 경고 없음 (#32 의 짝)
WARN36="$(err_lines edge '경고' 'load_out_of_range')"
if [ -z "$EG" ]; then
  fail 36 "0 이면 경고 없음" "경계 실행 요약 load_out_of_range 0 · stderr '경고' + 'load_out_of_range' 줄 0" "$EG_NOTE"
else
  RES36="$(jsj r36 "$EG")"
  if [ "${RES36%%$'\t'*}" = "ok" ] && [ -z "$WARN36" ]; then
    pass 36 "${RES36#*$'\t'} · stderr '경고' + 'load_out_of_range' 줄 0"
  else
    fail 36 "0 이면 경고 없음" \
      "경계 실행(요약 load_out_of_range 0) stderr 에 '경고' 와 'load_out_of_range' 가 함께 든 줄 0" \
      "요약: ${RES36#*$'\t'} · 그런 줄 $(count_lines "$WARN36")개 '$(printf '%s' "$WARN36" | head -n 1 | cut -c1-160)'"
  fi
fi

dir_row 37 "경계 실행에서 잠금이 부하 중에 걸렸다" \
  "회차마다 runs[].lock_wait.lock_sessions > 0 · 요약 vote.max ≥ $(( (LOCK_SECONDS - 1) * 1000 ))ms · 잠금 세션(${LOCK_SECONDS}초)이 그 회차 started_at~ended_at 안에서 exit 0" \
  "$EG" "$EG_NOTE" r37 "$EG" "$LOCK_SECONDS" "${LOCK_ARGS[@]}"

dir_row 38 "경계 실행에서 k6 쪽 VU 부족 dropped 없음" \
  "params.mixed vote_pre_vus = vote_max_vus = 기본값(k6 inspect 기본 구성 pre ${PRE_MAIN:-?} · max ${MAX_MAIN:-?}) · 회차마다 runs[].vote_dropped_iterations 숫자 · 0, 또는 > 0 이면 그 회차 요약 vus_peak ≥ vote_max_vus + 1 (랭킹 dropped 는 보지 않음)" \
  "$EG" "$EG_NOTE" r38 "$EG" "${PRE_MAIN:-}" "${MAX_MAIN:-}"

dir_row 39 "잠금은 지연만, 실패 없음" \
  "회차마다 runs[].vote_failed_rate 0 · 요약 vote_status 키 '201' 뿐 · runs[].votes_1561_consistent true" \
  "$EG" "$EG_NOTE" r39 "$EG"

dir_row 40 "v2.3.0 혼합 요약은 표준 2칸 JSON" \
  "경계 실행 run1~3 k6_summary.json — CR 제거 텍스트 = JSON.stringify(JSON.parse(t), null, 2) + \"\\n\"" \
  "$EG" "$EG_NOTE" r40 "$EG"

dir_row 49 "혼합 요약에 활성 VU 최댓값이 있다" \
  "경계 실행 run1~3 요약 최상위 vus_peak 정수 · 1 ≤ vus_peak ≤ vote_max_vus + ranking_max_vus + 1 (params.mixed)" \
  "$EG" "$EG_NOTE" r49 "$EG"

# ──────────────────────────────────────────────
# ⑥ read smoke (#41)
# ──────────────────────────────────────────────
echo "[실행] read smoke ($READ_ID --base E0 --smoke · SMOKE_DURATION=5s SMOKE_WARMUP=0s)"
run_exp read41 "$RUN_TIMEOUT" SMOKE_DURATION=5s SMOKE_WARMUP=0s -- "$READ_ID" --base E0 --smoke
RD="$(smoke_dir read41 "$READ_ID")"
RD_NOTE="$(smoke_note read41 "$READ_ID")"
echo "[실행] read smoke $(script_note read41 | cut -c1-120) · 대상=${RD:-없음}"
dir_row 41 "v2.3.0 read 요약도 표준 형식 · 실패율 판정 같음" \
  "read smoke run1~3 요약이 #40 등식 · runs[].ranking_failed_rate = node 로 읽은 요약 ranking_failed.rate" \
  "$RD" "$RD_NOTE" r41 "$RD"

# ──────────────────────────────────────────────
# ⑦ #42 — 보정 근거 폴더를 건드리지 않는다
# ──────────────────────────────────────────────
e0_snap e0_after
if cmp -s "$WORK_DIR/e0_before.e0" "$WORK_DIR/e0_after.e0"; then
  pass 42 "$CALIB_PARENT/ 폴더 $(count_lines "$(cat "$WORK_DIR/e0_after.e0")")개 · manifest sha256 시작과 같음"
else
  fail 42 "보정 근거 폴더를 건드리지 않는다" \
    "검사 시작 전과 끝의 $CALIB_PARENT/ 폴더 목록 · 폴더마다 manifest.json sha256 이 같다" \
    "달라진 줄: $(diff "$WORK_DIR/e0_before.e0" "$WORK_DIR/e0_after.e0" | grep -E '^[<>]' | head -5 | paste -sd'/' - | cut -c1-300 || true)"
fi

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "FIX-MIXED-CALIB run: 전 행 통과 (#26–#42, #49)"
  exit 0
fi
echo "FIX-MIXED-CALIB run: 실패 행 ${FAILED_ROWS[*]}"
exit 1
