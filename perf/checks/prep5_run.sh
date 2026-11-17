#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-5 인수 검사 — 혼합 측정 실행 · 산출물 · 본 측정 거부 · nginx 공용 재시작
#   (명세표 행 #26–#45, #47, #48, #52, #54, #55 · #56 의 smoke A 부분, 위치 PR)
#
# 사용법:  bash perf/checks/prep5_run.sh
# 전제:    perf/.experiment.lock 이 없다. docker 데몬이 응답한다. 저장소 루트에 .env 가 있다.
#          curl · git · k6 · node · timeout · sha256sum 이 있다 (node 는 JSON 판정용).
#          override 구성(bash perf/scripts/compose.sh up …)으로 postgres · app-1 · app-2 · nginx · redis 가 실행 중이다.
#          kbo_db 가 있고 TEMPLATE_DB 가 템플릿(datistemplate)으로 있다. perf/bases/E0.list 가 있다.
#          kbo-postgres 의 이미지가 로컬에 있다 (probe 컨테이너를 그 이미지로 띄운다 — 이미지를 받지 않는다, --pull never).
#          컨테이너 prep5-probe 가 없다. 이 검사의 fixture 경로(perf/sql/experiments/_prep5_bad.sql · _prep5_dirty.sql ·
#          perf/results/_prep5_card/card.md), 실험 ID 의 자기 적용물(perf/pg/_prep5_*.conf · perf/sql/experiments/_prep5_{main,card,mix,read}.sql),
#          출력 경로(perf/results/_smoke/_prep5_* · perf/results/_prep5_main · perf/results/_prep5_card)가 없다.
# 환경변수 (기본값):
#   PG_USER=kbo_user                컨테이너 안 psql 사용자
#   APP_URL=http://localhost        nginx 주소 (/check/db · smoke B 의 반영 불가 URL <APP_URL>/health)
#   APP_WAIT=60                     앱이 /check/db 200 을 낼 때까지 기다리는 최대 시간(초)
#   TEMPLATE_DB=kbo_perf_template   리셋 원본 템플릿 DB
#   RUN_TIMEOUT=600                 smoke 실행 1회의 상한(초) — 넘으면 TERM (혼합 smoke 는 약 2.5–3분 예상)
#   REFUSE_TIMEOUT=60               본 측정 거부 행(#26–#28) 실행 1회의 상한(초)
#   RESET_TIMEOUT=300               행 #47 의 reset_db.sh 상한(초)
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 행:   거부      #26 kbo-* 외 컨테이너면 본 측정 거부 · #27 카드 없음 · untracked 면 본 측정 거부 · #28 거부 사유 전부 출력
#       smoke A   #29 외부 컨테이너는 경고만 · #30 카드 확인 안 함 · #31 투표 · 랭킹 지표 · #32 락 대기 · #33 반영 지연 ·
#                 #34 DB live 반영 지연 0 근처 · #35 회차마다 1561 = 200,000 에서 시작 · #36 끝 = 시작 + 성공 투표 ·
#                 #37 투표 500 · 409 없음 · #38 정상 회차 유효 · #39 유저 200,001~300,000 만 · #40 부하 투표는 P 에 안 감 ·
#                 #41 측정 요청은 부하 지표에서 빠짐 · #52 dropped · 샘플러 소요 · 혼합 구성 ·
#                 #55 dropped 0 이면 dropped 경고 없음 (smoke A 부분) · #56 1561 등식 일치 키 true (smoke A 부분)
#       smoke B   #42 투표 실패율 > 1% 회차는 무효 · #43 투표 500 을 code 별로 · #44 반영 불가 = 미반영 · #45 회차마다 DDL 재적용
#       nginx     #47 리셋은 nginx 를 재시작해 두 앱으로 보낸다
#       read      #48 read 는 실험 시작 때 한 번만 리셋 · 재생성 (회귀 + postmaster_start_time 확인) · #54 read 회차에도 락 대기
#       (#46 은 perf/checks/prep4_run.sh 의 기존테스트변경, #49–#51 은 prep4_static · prep4_run · prep3_* 재실행,
#        #53 · #57 과 #55 · #56 의 정적 부분은 prep5_static.sh 다 — 이 파일에 없다)
#
# 운영 규칙 (게이트 2 보강): RED 커밋 뒤 GREEN 구현 순서 5(본 측정 거부)가 끝나기 전에는 이 검사를 실행하지 않는다 —
#       거부가 없으면 #26–#28 이 짧은 본 측정(VUS=1 · 1s)을 실제로 돌린다.
#
# smoke A = `_prep5_mix --base E0 --test mixed --smoke` (env 없음 = 기본값, prep5-probe 실행 중, 카드 없음)
# smoke B = `_prep5_bad --base E0 --test mixed --smoke` + fixture perf/sql/experiments/_prep5_bad.sql
#           (CREATE INDEX _prep5_probe_vidx ON votes(player_id, game_id);) + 실패 유도 env —
#           FAULT_VOTE_PLAYER=999999 (부하 투표를 없는 선수로 → 500 23503) · FAULT_POLL_URL=<APP_URL>/health (반영을 볼 수 없는 조회) ·
#           PROBE_TIMEOUT=1s (짧은 타임아웃)
#
# ── 계약 (이 검사가 읽는 이름 — GREEN 은 이 이름을 그대로 쓴다. k6 env 이름 · 기본값은 prep5_static.sh 헤더 표) ──
#   run_experiment --test mixed 는 아래 k6 env 가 호출 환경에 있으면 그 값을 mixed_1561.js 에 -e 로 넘긴다:
#     VOTE_RATE RANKING_RATE PROBE_INTERVAL POLL_INTERVAL PROBE_TIMEOUT PROBE_PLAYER LOAD_USER_START LOAD_USER_END
#     PROBE_USER_START PROBE_USER_END FAULT_VOTE_PLAYER FAULT_POLL_URL  (없으면 k6 기본값 — --smoke 면 SMOKE=1 기본값)
#     (FIX-MIXED-CALIB 기존테스트변경: VOTE_PRE_VUS VOTE_MAX_VUS 도 MIXED_ENV 에 있다 — 이 검사는 아래 사본에서 함께 지운다)
#     (FIX-MIXED-READRATE 기존테스트변경 #42: 랭킹 RANKING_VUS(closed) → RANKING_RATE · RANKING_PRE_VUS · RANKING_MAX_VUS(open) ·
#      워밍업용 RANKING_ONLY — 아래 사본에서 새 env 4개와 없어진 RANKING_VUS 를 함께 지운다)
#   run<n>/k6_summary.json (mixed, 2칸 들여쓴 JSON) 최상위 키:
#     http_reqs{count, rate} — 모든 요청 (부하 투표 + 부하 랭킹 + 측정 투표 + 측정 조회)
#     vote{count, rate, avg, min, med, max, p(90), p(95), p(99)} — 부하 투표만 · ranking{…같음} — 부하 랭킹만
#     vote_failed{rate, passes = 실패 수, fails = 성공 수} — 부하 투표, 201 만 성공 · ranking_failed{rate, passes, fails} — 부하 랭킹
#     vote_status{"<HTTP status>": 수} — 부하 투표 응답 status 별 · vote_fail_codes{"<error.code>": 수} — 부하 투표 실패의 code 별
#     dropped_iterations — 투표 시나리오가 시작하지 못한 반복 수
#     reflect_lag{player, poll_interval_ms, timeout_ms, samples(= reflected + unreflected), reflected, unreflected, incomplete,
#                 first_poll(첫 조회에서 반영된 표본 수), votes(측정 투표 요청 수), votes_created(측정 투표 201 수), polls(측정 조회 요청 수),
#                 lag_request_ms{avg, max}(요청 시작 기준), lag_response_ms{avg, max}(응답 기준), resolution_ms{avg, max},
#                 response_minus_request_ms{min}(표본마다 응답 기준 − 요청 시작 기준의 최솟값)}
#   manifest.json (mixed):
#     test="mixed" · card{path, checked(smoke false · 본 측정 true), sha256(값 | null)} ·
#     params.mixed{vote_rate, ranking_rate, ranking_pre_vus, ranking_max_vus (FIX-MIXED-READRATE #42 — ranking_vus 대신), probe_interval, poll_interval, probe_timeout, probe_player,
#                  load_users{start, end}, probe_users{start, end}} · params.duration · params.warmup ·
#     runs[]{n, k6_exit, ranking_failed_rate, vote_failed_rate, health_before, health_after, valid,
#            votes_1561_start(k6 직전), votes_1561_end, votes_load_created, votes_probe_created, postmaster_start_time,
#            votes_indexes(이름 배열 또는 {name, …} 배열), lock_wait(= lock_wait_summary <그 회차 wait_events.csv> 출력),
#            dropped_iterations, docker_stats_ms{avg, max}(docker stats 1회 소요),
#            votes_1561_consistent(boolean — votes_1561_end = votes_1561_start + votes_load_created + votes_probe_created)}
#   manifest.json (read, 기존 키에 더해): runs[]{postmaster_start_time(그 회차의 pg_postmaster_start_time()), lock_wait(위와 같음)}
#   lock_wait_summary 출력 = {"samples", "lock_sessions", "by_event": {<wait_event>: 수}} (prep5_static.sh #10–#12)
#   경고 (stderr): dropped 경고 줄은 '경고' 와 'dropped_iterations' 를 함께 담는다 (prep5_static.sh 의 run_experiment 계약과 같음)
#   본 측정 거부 (stderr, 게이트 2 보강): 사유마다 `거부:` 로 시작하는 줄 하나 (줄 맨 앞, CR 제거 뒤). 그 줄에 사유의 대상을 함께 담는다 —
#     외부 컨테이너 줄에 이름(prep5-probe) · 카드 줄에 카드 경로(perf/results/<ID>/card.md) · 커밋 안 된 변경 줄에 '커밋' 과 변경 경로.
#     사유가 여럿이면 사유마다 다른 `거부:` 줄이다 (#28). 대상을 다음 줄에 따로 늘어놓는 것은 계약 밖이다.
#
# 주의: 컨테이너와 kbo_db 를 실제로 바꾼다 (리셋 · postgres · app 재생성 · probe 컨테이너). 순서:
#         ① 전제 ② 시작 상태 기록 · 정리 무장 ③ probe 시작 → 거부 #26 · #27(a 카드 없음 · b untracked) · #28 (각각 직전 · 직후 상태 비교)
#         ④ smoke A → 직후 kbo_db 조회(#39–#41) → probe 제거 ⑤ fixture → smoke B → 직후 pg_indexes(#45) → fixture 제거
#         ⑥ #47 reset_db.sh ⑦ #48 read smoke
#       run_experiment.sh 는 저장소 루트에서 `timeout` 으로 감싸 부르고, PG_CONF · 자원 제한 6개 · REDIS_ENABLED · VUS · DURATION ·
#       WARMUP · URL · SMOKE* · SUMMARY_PATH · 위 mixed k6 env 14개(FIX-MIXED-CALIB 의 투표 VU 2개 포함)를 지운 뒤 행이 정한 값만 넣는다 (기본값 판정).
#       거부 행은 VUS=1 DURATION=1s WARMUP=0s 로 부른다 — 거부되지 않으면 짧은 본 측정이 돌고, 그 출력은 trap 이 지운다.
#       상태 비교(state_snap)는 lock · kbo_db oid · kbo-postgres · kbo-app-1 · kbo-app-2 StartedAt · prometheus · grafana 상태 · perf/ 아래 디렉터리 목록.
#       판정 가능 조건 — smoke A · B · read 행은 그 실행이 exit 0 이고 _smoke/<ID>/ 아래 폴더가 정확히 1개 · 그 안에 manifest.json 이 있을 때만
#         통과할 수 있다 (실행이 일어나지 않은 채 통과하지 않게). 아니면 "판정 불가"로 실패한다.
#       #32 · #54 는 manifest runs[i].lock_wait 와, 이 검사가 lib.sh lock_wait_summary 로 그 회차 wait_events.csv 를 다시 센 값을 비교한다 (samples ≥ 1).
#       #26–#28 의 사유는 stderr 의 `거부:` 줄에서만 찾는다 (#28 은 세 사유가 서로 다른 `거부:` 줄에 있어야 한다).
#       #48 의 postmaster_start_time 확인 — runs[] 세 값이 같은 시각 · manifest postgres_started_at(docker StartedAt) 이후
#         PM_TOL_MS(5000ms) 안. postmaster 는 컨테이너 시작 직후 뜬다 (PREP-4 smoke 실측 약 180ms) — 회차 사이 재시작이면 세 값이 달라진다.
#       #55 (smoke A 부분) 은 smoke A stderr 에 '경고' 와 'dropped_iterations' 가 함께 든 줄이 없는지 본다 (smoke A dropped 0 은 #52 가 본다).
#       #39–#41 의 P 와 구간은 게이트 1 기본값(806 · 부하 200,001–299,000 · 측정 299,001–300,000)으로 조회한다.
#       trap 정리: 이 검사가 만든 fixture 파일 · 디렉터리(비었을 때), probe 컨테이너(이 검사가 띄운 것), _smoke/_prep5_* 출력,
#         perf/results/_prep5_main · _prep5_card (전제에서 없음을 확인했다 — 거부되지 않은 본 측정 출력 포함)를 지운다.
#         맨 끝(모든 판정 뒤)에 환경 복구 — PG_CONF=base 로 postgres 재생성 → .env 값으로 app-1 · app-2 재생성 → nginx 재시작 → 두 앱 확인
#         (출처: prep4_run.sh restore_env). lock 이 있으면 건너뛴다. 실패해도 판정 · exit 코드는 바꾸지 않고 경고만 한다.
#       이 검사의 임시 파일은 전부 WORK_DIR(mktemp, 저장소 밖)에 둔다.
#
# RED 기록 (스텁 상태, 실행하지 않고 예상): 전 행 실패 —
#       #26–#28 은 `거부:` 줄이 없어서 (지금 거부 문구는 'run_experiment: …' 형식이고 외부 컨테이너 · 카드 사유가 없다),
#       smoke A · B 행(#29–#45, #52, #55, #56)은 --test mixed 가 거부되어(exit 1) 판정 불가로, #47 은 reset_db.sh 가 nginx 를
#       재시작하지 않아서, #48 은 read runs[] 에 postmaster_start_time 이 없어서 (보강 전에는 회귀라 통과했다),
#       #54 는 read runs[] 에 lock_wait 가 없어서.
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../scripts/lib.sh
source "$ROOT_DIR/perf/scripts/lib.sh"

RUN_TIMEOUT="${RUN_TIMEOUT:-600}"
REFUSE_TIMEOUT="${REFUSE_TIMEOUT:-60}"
RESET_TIMEOUT="${RESET_TIMEOUT:-300}"
# #48 — postmaster_start_time 이 docker StartedAt 뒤 이 안이어야 한다 (ms, PREP-4 smoke 실측 약 180ms)
PM_TOL_MS=5000

RUN_SH="perf/scripts/run_experiment.sh"
RESET_SH="perf/scripts/reset_db.sh"

MAIN_ID="_prep5_main"
CARD_ID="_prep5_card"
MIX_ID="_prep5_mix"
BAD_ID="_prep5_bad"
READ_ID="_prep5_read"
SMOKE_ROOT="perf/results/_smoke"
MAIN_DIRS=("perf/results/$MAIN_ID" "perf/results/$CARD_ID")

# fixture (저장소 기준 경로)
FX_BAD_SQL="perf/sql/experiments/$BAD_ID.sql"
FX_DIRTY_SQL="perf/sql/experiments/_prep5_dirty.sql"
FX_CARD="perf/results/$CARD_ID/card.md"
CARD_MAIN="perf/results/$MAIN_ID/card.md"
CARD_MIX="perf/results/$MIX_ID/card.md"
BAD_INDEX="_prep5_probe_vidx"

PROBE_NAME="prep5-probe"
# 게이트 1 기본값 — #39–#41 의 조회 조건
P_PLAYER=806
LOAD_START=200001
LOAD_END=299000
PROBE_START=299001
PROBE_END=300000

MON_CONTAINERS=(kbo-prometheus kbo-grafana)
STATE_CONTAINERS=(kbo-postgres kbo-app-1 kbo-app-2)
# lib.sh MIXED_ENV 의 사본 (FIX-MIXED-READRATE 기존테스트변경 #42 — 랭킹 env 4개 추가, 없어진 RANKING_VUS 도 지운다)
MIXED_ENV=(VOTE_RATE RANKING_VUS RANKING_RATE RANKING_PRE_VUS RANKING_MAX_VUS RANKING_ONLY PROBE_INTERVAL POLL_INTERVAL PROBE_TIMEOUT
           PROBE_PLAYER LOAD_USER_START LOAD_USER_END PROBE_USER_START PROBE_USER_END FAULT_VOTE_PLAYER FAULT_POLL_URL VOTE_PRE_VUS VOTE_MAX_VUS)
# run_experiment · reset_db 호출 전에 지우는 환경변수 (CLEAR_VARS + 측정 파라미터 + mixed k6 env)
RUN_CLEAR=("${CLEAR_VARS[@]}" REDIS_ENABLED VUS DURATION WARMUP URL SMOKE SMOKE_VUS SMOKE_DURATION SMOKE_WARMUP SUMMARY_PATH "${MIXED_ENV[@]}")

# ──────────────────────────────────────────────
# 정리 (trap)
# ──────────────────────────────────────────────
WORK_DIR="$(mktemp -d)"
CREATED_FILES=()
CREATED_DIRS=()
PROBE_ARMED=0
OUT_ARMED=0
ENV_RESTORE_ARMED=0

# restore_env — 측정 상태로 남은 컨테이너를 기본 구성으로 되돌린다 (출처: perf/checks/prep4_run.sh, 판정 없음 · 실패는 경고하고 1)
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

# remove_probe — 이 검사가 띄운 probe 컨테이너를 지운다 (여러 번 불러도 된다)
remove_probe() {
  if [ "$PROBE_ARMED" = "1" ]; then
    docker rm -f "$PROBE_NAME" >/dev/null 2>&1 || true
  fi
}

cleanup() {
  local rc=$? d
  remove_probe
  remove_fixtures
  if [ "$OUT_ARMED" = "1" ]; then
    for d in "$ROOT_DIR/$SMOKE_ROOT"/_prep5_*; do
      [ -e "$d" ] && rm -rf -- "$d"
    done
    for d in "${MAIN_DIRS[@]}"; do
      if [ -e "$ROOT_DIR/$d" ]; then
        echo "[정리] $d 를 지운다 (검사 시작 때 없었다)" >&2
        rm -rf -- "${ROOT_DIR:?}/$d"
      fi
    done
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
# 공용 함수 (출처: perf/checks/prep4_run.sh)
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

# ensure_dir <저장소 기준 디렉터리> — 없으면 만들고 정리 대상으로 기록한다
ensure_dir() {
  if [ ! -d "$ROOT_DIR/$1" ]; then
    mkdir -- "$ROOT_DIR/$1"
    CREATED_DIRS+=("$1")
  fi
}

# put_fixture <저장소 기준 경로> <printf 형식> [인자...] — 그 파일을 쓴다 (정리 대상으로 먼저 기록)
put_fixture() {
  local p="$1"
  shift
  CREATED_FILES+=("$p")
  # shellcheck disable=SC2059
  printf "$@" >"$ROOT_DIR/$p"
}

# drop_fixture <저장소 기준 경로> — fixture 하나를 지운다 (정리 목록에서도 뺀다)
drop_fixture() {
  local f keep=()
  rm -f -- "$ROOT_DIR/$1"
  for f in ${CREATED_FILES[@]+"${CREATED_FILES[@]}"}; do [ "$f" = "$1" ] || keep+=("$f"); done
  CREATED_FILES=(${keep[@]+"${keep[@]}"})
}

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
const num = (x) => (typeof x === "number" ? x : typeof x === "string" && x.trim() !== "" ? Number(x) : NaN);
const fin = (x) => Number.isFinite(num(x));
const RUNS = ["run1", "run2", "run3"];
const RUN_FILES = ["k6_summary.json", "pgss.csv", "pg_stat_io.csv", "wait_events.csv", "docker_stats.csv"];

// toMs — ISO · "YYYY-MM-DD HH:MM:SS.ffffff+00" 등 시각 문자열 → epoch ms (출처: prep4_run.sh)
function toMs(v) {
  if (typeof v === "number") return v > 1e12 ? v : v * 1000;
  let s = String(v == null ? "" : v).trim();
  s = s.replace(/^(\d{4}-\d{2}-\d{2})[ T]/, "$1T");
  s = s.replace(/(\.\d{3})\d+/, "$1");
  s = s.replace(/([+-]\d{2})$/, "$1:00").replace(/([+-]\d{2})(\d{2})$/, "$1:$2");
  return Date.parse(s);
}
// metric — k6 요약에서 지표 (최상위 <이름> 또는 metrics.<이름>.values) (출처: prep4_run.sh)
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
const runsOf = (m) => (Array.isArray(m.runs) ? m.runs : null);
const sums = (dir) => RUNS.map((r) => readJSON(path.join(dir, r, "k6_summary.json")));
const obj = (x) => (x && typeof x === "object" && !Array.isArray(x) ? x : null);
// cnt — 객체의 키 값 (키가 없으면 0)
const cnt = (o, k) => (!obj(o) ? NaN : o[k] === undefined || o[k] === null ? 0 : num(o[k]));
const RL = (s) => obj(metric(s, "reflect_lag")) || {};
const idxNames = (x) => (Array.isArray(x) ? x.map((i) => (i && typeof i === "object" ? i.name : i)) : null);
const J = JSON.stringify;
// need3 — runs 가 3개인지 (아니면 bad 에 사유)
const need3 = (runs, bad) => { if (!runs || runs.length !== 3) bad.push("runs " + (runs ? runs.length + "개" : "배열 아님")); };

const H = {
  // #29 — running_containers 에 이름
  r29(dir, name) {
    const m = man(dir);
    const toks = new Set(textOf(m.running_containers).split(/[^A-Za-z0-9_.-]+/).filter(Boolean));
    toks.has(name) ? out(true, "running_containers 에 " + name) : out(false, "running_containers=" + textOf(m.running_containers).slice(0, 300));
  },
  // #30 — 카드 확인 안 함
  r30(dir, cardPath) {
    const m = man(dir);
    const c = obj(m.card);
    const bad = [];
    if (!c) bad.push("card=" + J(m.card));
    else {
      if (c.checked !== false) bad.push("card.checked=" + J(c.checked));
      if (c.path !== cardPath) bad.push("card.path=" + J(c.path) + " (기대 " + cardPath + ")");
    }
    bad.length ? out(false, bad.join(", ")) : out(true, "card.path=" + c.path + " · checked=false · sha256=" + J(c.sha256));
  },
  // #31 — completed · mixed · 파일 · 회차 요약의 투표 · 랭킹 지표
  r31(dir) {
    const m = man(dir);
    const bad = [], note = [];
    if (m.status !== "completed") bad.push("status=" + J(m.status));
    if (m.test !== "mixed") bad.push("test=" + J(m.test));
    const need = ["manifest.json", "explain.txt"];
    for (const r of RUNS) for (const f of RUN_FILES) need.push(r + "/" + f);
    for (const f of need) {
      const p = path.join(dir, f);
      if (!fs.existsSync(p)) bad.push(f + " 없음");
      else if (fs.statSync(p).size === 0) bad.push(f + " 빈 파일");
    }
    RUNS.forEach((r) => {
      const p = path.join(dir, r, "k6_summary.json");
      if (!fs.existsSync(p)) return;
      const s = readJSON(p);
      for (const name of ["vote", "ranking"]) {
        const b = obj(metric(s, name)) || {};
        if (!(num(b.count) > 0)) bad.push(r + " " + name + ".count=" + J(b.count));
        for (const k of ["rate", "med", "p(95)"]) if (!fin(b[k])) bad.push(r + " " + name + "." + k + "=" + J(b[k]));
      }
      for (const name of ["vote_failed", "ranking_failed"]) {
        if (!Number.isFinite(rateOf(metric(s, name)))) bad.push(r + " " + name + ".rate=" + J(metric(s, name)));
      }
      note.push(r + " vote " + (metric(s, "vote") || {}).count + " · ranking " + (metric(s, "ranking") || {}).count);
    });
    bad.length ? out(false, bad.join(", ")) : out(true, "completed · test=mixed · 파일 " + need.length + "개 · " + note.join(" / "));
  },
  // #32 — runs[i].lock_wait = 그 회차 wait_events.csv 재집계
  r32(dir, ...lw) {
    const m = man(dir);
    const runs = runsOf(m);
    const bad = [], note = [];
    need3(runs, bad);
    const key = (o) => {
      const b = obj(o) && obj(o.by_event);
      if (!b) return null;
      return J([num(o.samples), num(o.lock_sessions), Object.keys(b).sort().map((k) => [k, num(b[k])])]);
    };
    (runs || []).forEach((r, i) => {
      let want = null;
      try { want = JSON.parse(fs.readFileSync(lw[i], "utf8").trim()); } catch (e) { bad.push("run" + (i + 1) + " 재집계(lock_wait_summary) 실패: " + e.message.slice(0, 80)); return; }
      const g = key(r.lock_wait), w = key(want);
      if (g === null) bad.push("runs[" + i + "].lock_wait=" + J(r.lock_wait));
      else if (g !== w) bad.push("runs[" + i + "].lock_wait=" + J(r.lock_wait) + " ≠ 재집계 " + J(want));
      if (!(num(want && want.samples) >= 1)) bad.push("run" + (i + 1) + " 재집계 samples=" + J(want && want.samples));
      note.push("run" + (i + 1) + " " + J(r.lock_wait));
    });
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / ") + " · 재집계와 같음");
  },
  // #33 — 반영 지연 블록
  r33(dir) {
    const bad = [], note = [];
    sums(dir).forEach((s, i) => {
      const r = RL(s), t = RUNS[i];
      if (!(num(r.samples) >= 3)) bad.push(t + " reflect_lag.samples=" + J(r.samples));
      for (const b of ["lag_request_ms", "lag_response_ms", "resolution_ms"]) {
        const x = obj(r[b]) || {};
        for (const k of ["avg", "max"]) if (!fin(x[k])) bad.push(t + " reflect_lag." + b + "." + k + "=" + J(x[k]));
      }
      for (const k of ["unreflected", "incomplete", "timeout_ms", "player", "poll_interval_ms"]) if (!fin(r[k])) bad.push(t + " reflect_lag." + k + "=" + J(r[k]));
      note.push(t + " 표본 " + r.samples + " · 요청 기준 max " + (r.lag_request_ms || {}).max + "ms");
    });
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / "));
  },
  // #34 — DB live 반영 지연 0 근처
  r34(dir) {
    const bad = [], note = [];
    sums(dir).forEach((s, i) => {
      const r = RL(s), t = RUNS[i];
      const n = num(r.samples), lr = obj(r.lag_request_ms) || {}, d = obj(r.response_minus_request_ms) || {};
      if (!(n >= 1)) bad.push(t + " samples=" + J(r.samples));
      if (num(r.unreflected) !== 0) bad.push(t + " unreflected=" + J(r.unreflected));
      if (num(r.first_poll) !== n) bad.push(t + " first_poll=" + J(r.first_poll) + " ≠ samples " + J(r.samples));
      if (!(num(lr.max) < num(r.poll_interval_ms))) bad.push(t + " lag_request_ms.max=" + J(lr.max) + " (조회 간격 " + J(r.poll_interval_ms) + ")");
      if (!(num(d.min) >= 0)) bad.push(t + " response_minus_request_ms.min=" + J(d.min));
      note.push(t + " 표본 " + n + " · 요청 기준 max " + lr.max + "ms < " + r.poll_interval_ms + "ms");
    });
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / ") + " · 미반영 0 · 모두 첫 조회 반영 · 응답 기준 ≥ 요청 시작 기준");
  },
  // #35 — 회차 시작 1561 = 200000 · postmaster 시작 시각 증가
  r35(dir) {
    const runs = runsOf(man(dir));
    const bad = [];
    need3(runs, bad);
    let prev = -Infinity;
    (runs || []).forEach((r, i) => {
      if (num(r.votes_1561_start) !== 200000) bad.push("runs[" + i + "].votes_1561_start=" + J(r.votes_1561_start));
      const t = toMs(r.postmaster_start_time);
      if (!(Number.isFinite(t) && t > prev)) bad.push("runs[" + i + "].postmaster_start_time=" + J(r.postmaster_start_time) + " (직전 회차 이후가 아님)");
      prev = Number.isFinite(t) ? t : prev;
    });
    bad.length ? out(false, bad.join(", ")) : out(true, "runs 3개 · votes_1561_start=200000 · postmaster_start_time " + runs.map((r) => r.postmaster_start_time).join(" < "));
  },
  // #36 — 끝 = 시작 + 부하 성공 + 측정 성공
  r36(dir) {
    const runs = runsOf(man(dir));
    const S = sums(dir);
    const bad = [], note = [];
    need3(runs, bad);
    (runs || []).forEach((r, i) => {
      const st = num(r.votes_1561_start), en = num(r.votes_1561_end), ld = num(r.votes_load_created), pr = num(r.votes_probe_created);
      const k201 = cnt(metric(S[i], "vote_status"), "201"), kpr = num(RL(S[i]).votes_created);
      if (!(en === st + ld + pr)) bad.push("runs[" + i + "] 끝 " + J(r.votes_1561_end) + " ≠ 시작 " + J(r.votes_1561_start) + " + 부하 " + J(r.votes_load_created) + " + 측정 " + J(r.votes_probe_created));
      if (!(ld > 0)) bad.push("runs[" + i + "].votes_load_created=" + J(r.votes_load_created));
      if (!(pr >= 3)) bad.push("runs[" + i + "].votes_probe_created=" + J(r.votes_probe_created));
      if (ld !== k201) bad.push("runs[" + i + "].votes_load_created " + ld + " ≠ 요약 vote_status.201 " + k201);
      if (pr !== kpr) bad.push("runs[" + i + "].votes_probe_created " + pr + " ≠ 요약 reflect_lag.votes_created " + kpr);
      note.push("run" + (i + 1) + " " + en + " = " + st + " + " + ld + " + " + pr);
    });
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / "));
  },
  // #37 — 부하 투표 500 · 409 0 · vote_failed 0
  r37(dir) {
    const bad = [], note = [];
    sums(dir).forEach((s, i) => {
      const st = metric(s, "vote_status"), t = RUNS[i];
      if (!obj(st)) bad.push(t + " vote_status=" + J(st));
      else {
        if (cnt(st, "500") !== 0) bad.push(t + " vote_status.500=" + J(st["500"]));
        if (cnt(st, "409") !== 0) bad.push(t + " vote_status.409=" + J(st["409"]));
      }
      if (rateOf(metric(s, "vote_failed")) !== 0) bad.push(t + " vote_failed.rate=" + J(metric(s, "vote_failed")));
      note.push(t + " " + J(st));
    });
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / ") + " · 500 0 · 409 0 · vote_failed 0");
  },
  // #38 — 정상 회차: 두 실패율 0 · valid true
  r38(dir) {
    const runs = runsOf(man(dir));
    const bad = [];
    need3(runs, bad);
    (runs || []).forEach((r, i) => {
      if (num(r.ranking_failed_rate) !== 0) bad.push("runs[" + i + "].ranking_failed_rate=" + J(r.ranking_failed_rate));
      if (num(r.vote_failed_rate) !== 0) bad.push("runs[" + i + "].vote_failed_rate=" + J(r.vote_failed_rate));
      if (r.valid !== true) bad.push("runs[" + i + "].valid=" + J(r.valid));
    });
    bad.length ? out(false, bad.join(", ")) : out(true, "runs 3개 · ranking_failed_rate 0 · vote_failed_rate 0 · valid=true");
  },
  // #39 — kbo_db: user ≤ 200000 = 200000 · > 200000 = 회차 3 끝 − 200000 · 전부 200001~300000
  r39(dir, row) {
    const runs = runsOf(man(dir));
    const [le, gt, inr] = String(row).split("|").map(num);
    const bad = [];
    need3(runs, bad);
    const end3 = runs && runs[2] ? num(runs[2].votes_1561_end) : NaN;
    if (le !== 200000) bad.push("user_id ≤ 200000 행=" + le);
    if (!(gt === end3 - 200000)) bad.push("user_id > 200000 행=" + gt + " ≠ 회차 3 끝 " + end3 + " − 200000");
    if (inr !== gt) bad.push("200001~300000 행=" + inr + " ≠ > 200000 행 " + gt);
    bad.length ? out(false, bad.join(", ") + " (조회=" + row + ")") : out(true, "≤200000 " + le + " · >200000 " + gt + " = 회차 3 끝 " + end3 + " − 200000 · 모두 200001~300000");
  },
  // #40 — P 표: user > 200000 = 측정 구간 = 회차 3 측정 성공 · 부하 구간 0
  r40(dir, row) {
    const runs = runsOf(man(dir));
    const [gt, pr, ld] = String(row).split("|").map(num);
    const bad = [];
    need3(runs, bad);
    const p3 = runs && runs[2] ? num(runs[2].votes_probe_created) : NaN;
    if (gt !== pr) bad.push("P · user>200000 " + gt + " ≠ 측정 구간 " + pr);
    if (gt !== p3) bad.push("P · user>200000 " + gt + " ≠ 회차 3 votes_probe_created " + p3);
    if (ld !== 0) bad.push("P · 부하 구간 " + ld);
    bad.length ? out(false, bad.join(", ") + " (조회=" + row + ")") : out(true, "P 새 표 " + gt + " = 측정 구간 " + pr + " = 회차 3 측정 성공 · 부하 구간 0");
  },
  // #41 — http_reqs = 부하 투표 + 부하 랭킹 + 측정 투표 + 측정 조회 · 회차 3 비-P 새 표 = 부하 201
  r41(dir, nonP) {
    const S = sums(dir);
    const bad = [], note = [];
    S.forEach((s, i) => {
      const t = RUNS[i], r = RL(s);
      const all = num((metric(s, "http_reqs") || {}).count);
      const v = num((metric(s, "vote") || {}).count), k = num((metric(s, "ranking") || {}).count);
      const pv = num(r.votes), pp = num(r.polls);
      if (!(all === v + k + pv + pp)) bad.push(t + " http_reqs " + all + " ≠ vote " + v + " + ranking " + k + " + 측정 투표 " + pv + " + 측정 조회 " + pp);
      note.push(t + " " + all + "=" + v + "+" + k + "+" + pv + "+" + pp);
    });
    const k201 = cnt(metric(S[2], "vote_status"), "201");
    if (num(nonP) !== k201) bad.push("회차 3 비-P 새 표 " + nonP + " ≠ 요약 vote_status.201 " + k201);
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / ") + " · 회차 3 비-P 새 표 " + nonP + " = 부하 201");
  },
  // #52 — 회차 dropped · docker stats 소요 · params.mixed (FIX-MIXED-READRATE #42 — ranking_vus → ranking_rate · ranking_pre_vus · ranking_max_vus)
  r52(dir) {
    const m = man(dir);
    const runs = runsOf(m);
    const bad = [];
    need3(runs, bad);
    (runs || []).forEach((r, i) => {
      if (num(r.dropped_iterations) !== 0) bad.push("runs[" + i + "].dropped_iterations=" + J(r.dropped_iterations));
      const d = obj(r.docker_stats_ms) || {};
      if (!fin(d.avg) || !fin(d.max)) bad.push("runs[" + i + "].docker_stats_ms=" + J(r.docker_stats_ms));
    });
    const p = obj(m.params) || {}, x = obj(p.mixed);
    if (!x) bad.push("params.mixed=" + J(p.mixed));
    else {
      for (const k of ["vote_rate", "ranking_rate", "ranking_pre_vus", "ranking_max_vus", "probe_player"]) if (!fin(x[k])) bad.push("params.mixed." + k + "=" + J(x[k]));
      for (const k of ["probe_interval", "poll_interval", "probe_timeout"]) if (!(fin(x[k]) || (typeof x[k] === "string" && x[k].trim() !== ""))) bad.push("params.mixed." + k + "=" + J(x[k]));
      for (const k of ["load_users", "probe_users"]) { const u = obj(x[k]) || {}; if (!fin(u.start) || !fin(u.end)) bad.push("params.mixed." + k + "=" + J(x[k])); }
    }
    for (const k of ["duration", "warmup"]) if (p[k] === undefined || p[k] === null || String(p[k]).trim() === "") bad.push("params." + k + "=" + J(p[k]));
    bad.length ? out(false, bad.join(", ")) : out(true, "runs dropped_iterations 0 · docker_stats_ms " + runs.map((r) => J(r.docker_stats_ms)).join(" ") + " · params.mixed=" + J(x));
  },
  // #42 — 투표 실패율 > 1% 회차는 무효
  r42(dir) {
    const m = man(dir);
    const runs = runsOf(m);
    const bad = [];
    if (m.status !== "completed") bad.push("status=" + J(m.status));
    need3(runs, bad);
    (runs || []).forEach((r, i) => {
      if (r.valid !== false) bad.push("runs[" + i + "].valid=" + J(r.valid));
      if (num(r.vote_failed_rate) !== 1) bad.push("runs[" + i + "].vote_failed_rate=" + J(r.vote_failed_rate));
      if (!(r.k6_exit === 0 || r.k6_exit === "0")) bad.push("runs[" + i + "].k6_exit=" + J(r.k6_exit));
    });
    bad.length ? out(false, bad.join(", ")) : out(true, "status=completed · runs 3개 · valid=false · vote_failed_rate=1 · k6_exit=0");
  },
  // #43 — 부하 투표 실패를 code 별로
  r43(dir) {
    const bad = [], note = [];
    sums(dir).forEach((s, i) => {
      const t = RUNS[i], codes = metric(s, "vote_fail_codes"), vf = metric(s, "vote_failed") || {};
      if (!obj(codes)) { bad.push(t + " vote_fail_codes=" + J(codes)); return; }
      const total = Object.values(codes).reduce((a, v) => a + num(v), 0);
      if (!(cnt(codes, "23503") > 0)) bad.push(t + " vote_fail_codes.23503=" + J(codes["23503"]));
      if (!(cnt(metric(s, "vote_status"), "500") > 0)) bad.push(t + " vote_status.500=" + J((metric(s, "vote_status") || {})["500"]));
      if (total !== num(vf.passes)) bad.push(t + " code 별 합 " + total + " ≠ vote_failed.passes(부하 투표 실패) " + J(vf.passes));
      note.push(t + " " + J(codes));
    });
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / ") + " · 23503 > 0 · 합 = 부하 투표 실패 수");
  },
  // #44 — 반영을 볼 수 없으면 미반영 (실패 아님)
  r44(dir) {
    const runs = runsOf(man(dir));
    const bad = [], note = [];
    need3(runs, bad);
    sums(dir).forEach((s, i) => {
      const r = RL(s), t = RUNS[i];
      if (!(num(r.samples) >= 1)) bad.push(t + " reflect_lag.samples=" + J(r.samples));
      if (num(r.unreflected) !== num(r.samples)) bad.push(t + " unreflected=" + J(r.unreflected) + " ≠ samples " + J(r.samples));
      note.push(t + " 미반영 " + r.unreflected + "/" + r.samples);
    });
    (runs || []).forEach((r, i) => {
      if (num(r.ranking_failed_rate) !== 0) bad.push("runs[" + i + "].ranking_failed_rate=" + J(r.ranking_failed_rate));
      if (!(r.k6_exit === 0 || r.k6_exit === "0")) bad.push("runs[" + i + "].k6_exit=" + J(r.k6_exit));
    });
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / ") + " · ranking_failed_rate 0 · k6_exit 0");
  },
  // #45 — 회차마다 DDL 재적용
  r45(dir, idx) {
    const m = man(dir);
    const runs = runsOf(m);
    const bad = [];
    if (m.status !== "completed") bad.push("status=" + J(m.status));
    need3(runs, bad);
    (runs || []).forEach((r, i) => {
      const names = idxNames(r.votes_indexes);
      if (!names || !names.includes(idx)) bad.push("runs[" + i + "].votes_indexes=" + J(names));
    });
    bad.length ? out(false, bad.join(", ")) : out(true, "status=completed · runs 1~3 votes_indexes 에 " + idx);
  },
  // #56 — 회차마다 votes_1561_consistent === true
  r56(dir) {
    const runs = runsOf(man(dir));
    const bad = [];
    need3(runs, bad);
    (runs || []).forEach((r, i) => { if (r.votes_1561_consistent !== true) bad.push("runs[" + i + "].votes_1561_consistent=" + J(r.votes_1561_consistent)); });
    bad.length ? out(false, bad.join(", ")) : out(true, "runs 3개 votes_1561_consistent=true");
  },
  // #48 — read: postgres StartedAt = manifest postgres_started_at · runs 3 valid ·
  //        runs[].postmaster_start_time 세 값이 같고 postgres_started_at 이후 tol ms 안
  r48(dir, pgStarted, tol) {
    const m = man(dir);
    const runs = runsOf(m);
    const bad = [];
    if (m.status !== "completed") bad.push("status=" + J(m.status));
    need3(runs, bad);
    (runs || []).forEach((r, i) => { if (r.valid !== true) bad.push("runs[" + i + "].valid=" + J(r.valid)); });
    const a = toMs(m.postgres_started_at), b = toMs(pgStarted);
    if (!(Number.isFinite(a) && a === b)) bad.push("postgres_started_at=" + J(m.postgres_started_at) + " ≠ 실행 후 StartedAt " + pgStarted);
    const pms = (runs || []).map((r) => toMs(r.postmaster_start_time));
    const raw = (runs || []).map((r) => r.postmaster_start_time);
    if (!pms.length || !pms.every(Number.isFinite)) bad.push("runs[].postmaster_start_time=" + J(raw));
    else {
      if (!pms.every((t) => t === pms[0])) bad.push("runs[].postmaster_start_time 이 회차마다 다름 " + J(raw));
      const d = pms[0] - a;
      if (!(Number.isFinite(d) && d >= 0 && d <= num(tol))) bad.push("postmaster_start_time − postgres_started_at = " + d + "ms (기대 0~" + tol + "ms)");
    }
    bad.length ? out(false, bad.join(", ")) : out(true, "postgres StartedAt " + pgStarted + " = manifest postgres_started_at · runs 3개 valid=true · postmaster_start_time 3회 같음 " + raw[0] + " (StartedAt + " + (pms[0] - a) + "ms)");
  },
  // gt <시각 A> <시각 B> — A > B
  gt(a, b) {
    toMs(a) > toMs(b) ? out(true, a + " > " + b) : out(false, a + " ≤ " + b);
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
PG_IMAGE="$(docker inspect -f '{{.Config.Image}}' kbo-postgres 2>/dev/null | tr -d '\r' || true)"
if [ -z "$PG_IMAGE" ] || ! docker image inspect "$PG_IMAGE" >/dev/null 2>&1; then
  echo "[전제] kbo-postgres 의 이미지 '${PG_IMAGE:-없음}' 가 로컬에 없습니다 (probe 컨테이너용 — 이미지를 받지 않는다)" >&2
  exit 2
fi
if docker inspect "$PROBE_NAME" >/dev/null 2>&1; then
  echo "[전제] 컨테이너 $PROBE_NAME 가 이미 있습니다 — 이 검사가 만든 것이 아니므로 지우지 않는다" >&2
  exit 2
fi
for f in "$FX_BAD_SQL" "$FX_DIRTY_SQL" "$FX_CARD" \
         "perf/sql/experiments/$MAIN_ID.sql" "perf/sql/experiments/$CARD_ID.sql" \
         "perf/sql/experiments/$MIX_ID.sql" "perf/sql/experiments/$READ_ID.sql" \
         "perf/pg/$MAIN_ID.conf" "perf/pg/$CARD_ID.conf" "perf/pg/$MIX_ID.conf" "perf/pg/$BAD_ID.conf" "perf/pg/$READ_ID.conf"; do
  if [ -e "$ROOT_DIR/$f" ]; then
    echo "[전제] $f 가 이미 있습니다 — 이 검사가 만든 것이 아니므로 지우지 않는다" >&2
    exit 2
  fi
done
for d in "$ROOT_DIR/$SMOKE_ROOT"/_prep5_* "${MAIN_DIRS[@]/#/$ROOT_DIR/}" \
         "$ROOT_DIR/perf/results/$MIX_ID" "$ROOT_DIR/perf/results/$BAD_ID" "$ROOT_DIR/perf/results/$READ_ID"; do
  if [ -e "$d" ]; then
    echo "[전제] ${d#"$ROOT_DIR"/} 가 이미 있습니다 — 이 검사가 만든 것이 아니므로 지우지 않는다" >&2
    exit 2
  fi
done

# ──────────────────────────────────────────────
# ② 시작 상태 기록 · 정리 무장
# ──────────────────────────────────────────────
HEAD0="$(git -C "$ROOT_DIR" rev-parse HEAD | tr -d '\r')"
OUT_ARMED=1          # 전제에서 출력 경로가 없음을 확인했다 — 이후 생기면 trap 이 지운다
ENV_RESTORE_ARMED=1  # 여기부터 컨테이너를 바꿀 수 있다 — trap 이 끝에서 기본 구성으로 되돌린다
echo "[준비] 검사 시작 $(date -u +%Y-%m-%dT%H:%M:%SZ) · HEAD=$HEAD0 · $MEASURE_DB oid=$(db_oid_of "$MEASURE_DB") · probe 이미지 $PG_IMAGE"

# ──────────────────────────────────────────────
# ③ probe 시작 → 본 측정 거부 #26 · #27 · #28
# ──────────────────────────────────────────────
PROBE_ARMED=1
PROBE_RC=0
docker run -d --rm --pull never --name "$PROBE_NAME" --entrypoint sleep "$PG_IMAGE" 1800 \
  >"$WORK_DIR/probe.out" 2>"$WORK_DIR/probe.err" || PROBE_RC=$?
PROBE_STATE="$(cstatus "$PROBE_NAME")"
PROBE_NOTE=""
[ "$PROBE_RC" = "0" ] && [ "$PROBE_STATE" = "running" ] \
  || PROBE_NOTE="probe 컨테이너 실행 실패 (docker run exit=$PROBE_RC · 상태 $PROBE_STATE · $(tr -d '\r' <"$WORK_DIR/probe.err" | tail -2 | tr '\n' ' ' | cut -c1-160))"
echo "[준비] $PROBE_NAME 상태=$PROBE_STATE"

# refuse_run <이름> [env 할당...] -- <인자...> — 직전 상태 기록 → 본 측정 실행(REFUSE_TIMEOUT) → 직후 상태 기록
refuse_run() {
  local name="$1"
  shift
  state_snap "$name.before"
  run_exp "$name" "$REFUSE_TIMEOUT" VUS=1 DURATION=1s WARMUP=0s "$@"
  state_snap "$name.after"
}

# refuse_lines <이름> — run_exp stderr 에서 `거부:` 로 시작하는 줄 ("<stderr 줄 번호>:<내용>", CR 제거)
refuse_lines() { tr -d '\r' <"$WORK_DIR/$1.err" | grep -nE '^거부:' || true; }

# refuse_note <이름> — `거부:` 줄 수와 앞 3줄 (판정 메모)
refuse_note() {
  local lines
  lines="$(refuse_lines "$1")"
  printf "거부: 줄 %s개 [%s]" "$(count_lines "$lines")" "$(printf '%s' "$lines" | head -3 | cut -d: -f2- | paste -sd'/' - | cut -c1-240)"
}

# distinct_lines <i> <쓴 줄 번호들> — REFUSE_CANDS[i..] 에서 서로 다른 줄을 하나씩 고를 수 있으면 0 (사유 ≤ 3 이라 전수 탐색)
REFUSE_CANDS=()
distinct_lines() {
  local i="$1" used="$2" c
  [ "$i" -ge "${#REFUSE_CANDS[@]}" ] && return 0
  for c in ${REFUSE_CANDS[$i]}; do
    case " $used " in *" $c "*) continue ;; esac
    distinct_lines $((i + 1)) "$used $c" && return 0
  done
  return 1
}

# refuse_check <이름> <사유들> — 거부 · 사유 · 상태 불변이면 빈 출력, 아니면 문제 목록 (요약은 script_note · refuse_note <이름>)
#   <사유들> = '|' 로 나눈 사유, 사유 하나 = '&' 로 나눈 문자열 (모두 같은 `거부:` 줄에 있어야 한다).
#   사유가 둘 이상이면 서로 다른 `거부:` 줄이어야 한다 (게이트 2 보강 — 사유마다 `거부:` 줄 하나)
refuse_check() {
  local name="$1" specs="$2" rc spec n sel nums lines missing=() diff out=""
  rc="$(rc_of "$name")"
  lines="$(refuse_lines "$name")"
  REFUSE_CANDS=()
  IFS='|' read -r -a _specs <<<"$specs"
  for spec in "${_specs[@]}"; do
    sel="$lines"
    IFS='&' read -r -a _needles <<<"$spec"
    for n in "${_needles[@]}"; do sel="$(printf '%s\n' "$sel" | grep -F -- "$n" || true)"; done
    nums="$(printf '%s\n' "$sel" | sed '/^$/d' | cut -d: -f1 | paste -sd' ' -)"
    [ -n "$nums" ] || missing+=("'${spec//&/' + '}'")
    REFUSE_CANDS+=("$nums")
  done
  diff="$(state_diff "$name.before" "$name.after")"
  if [ "$rc" = "0" ] || [ "$rc" = "124" ] || [ "$rc" = "137" ]; then out="$out exit=$rc(거부 아님$([ "$rc" = "0" ] || echo ' — timeout'));"; fi
  [ "${#missing[@]}" = "0" ] || out="$out \`거부:\` 줄에 없음 ${missing[*]};"
  if [ "${#missing[@]}" = "0" ] && [ "${#_specs[@]}" -gt 1 ] && ! distinct_lines 0 ""; then
    out="$out 사유 ${#_specs[@]}개가 서로 다른 \`거부:\` 줄에 있지 않음 (사유별 후보 줄: $(printf '[%s] ' "${REFUSE_CANDS[@]}"));"
  fi
  [ -z "$diff" ] || out="$out$diff"
  printf '%s' "${out# }"
}

# 행 #26: kbo-* 외 컨테이너가 있으면 본 측정 거부
if [ -n "$PROBE_NOTE" ]; then
  fail 26 "kbo-* 외 컨테이너가 있으면 본 측정 거부" "probe 실행 중 본 측정 → exit≠0 · stderr 의 \`거부:\` 줄 하나에 '$PROBE_NAME' · 상태 불변" "$PROBE_NOTE"
else
  refuse_run r26 -- "$MAIN_ID" --base E0
  BAD26="$(refuse_check r26 "$PROBE_NAME")"
  [ ! -e "$ROOT_DIR/perf/results/$MAIN_ID" ] || BAD26="$BAD26 perf/results/$MAIN_ID 생김;"
  if [ -z "$BAD26" ]; then
    pass 26 "VUS=1 DURATION=1s WARMUP=0s $MAIN_ID --base E0 (본 측정) → exit=$(rc_of r26) · \`거부:\` 줄에 '$PROBE_NAME' · perf/results/$MAIN_ID 없음 · lock 없음 · $MEASURE_DB oid · postgres/app StartedAt 불변"
  else
    fail 26 "kbo-* 외 컨테이너가 있으면 본 측정 거부" \
      "$PROBE_NAME 실행 중 본 측정($MAIN_ID, ${REFUSE_TIMEOUT}초 안) → exit≠0 · stderr 의 \`거부:\` 로 시작하는 줄 하나에 '$PROBE_NAME' · perf/results/$MAIN_ID 없음 · lock 없음 · $MEASURE_DB oid · postgres · app StartedAt 불변" \
      "$BAD26 · $(refuse_note r26) · $(script_note r26)"
  fi
fi

# 행 #27: 카드가 없거나 추적 안 되면 본 측정 거부 — (a) 카드 없음 (b) untracked 카드
refuse_run r27a -- "$MAIN_ID" --base E0
BAD27A="$(refuse_check r27a "$CARD_MAIN")"
NOTE27A="$(refuse_note r27a) · $(script_note r27a)"
ensure_dir "perf/results/$CARD_ID"
put_fixture "$FX_CARD" '# _prep5_card — prep5_run 검사용 (untracked)\n'
refuse_run r27b -- "$CARD_ID" --base E0
BAD27B="$(refuse_check r27b "$FX_CARD")"
NOTE27B="$(refuse_note r27b) · $(script_note r27b)"
drop_fixture "$FX_CARD"
if [ -z "$BAD27A" ] && [ -z "$BAD27B" ]; then
  pass 27 "(a) 카드 없음 $MAIN_ID → exit=$(rc_of r27a) · \`거부:\` 줄에 $CARD_MAIN / (b) untracked $FX_CARD → exit=$(rc_of r27b) · \`거부:\` 줄에 그 경로 · 둘 다 상태 불변"
else
  fail 27 "카드가 없거나 추적 안 되면 본 측정 거부" \
    "(a) 카드 없음 · (b) untracked 카드로 본 측정 각각 → exit≠0 · stderr 의 \`거부:\` 로 시작하는 줄 하나에 카드 경로($CARD_MAIN · $FX_CARD) · 상태 불변" \
    "(a) ${BAD27A:-맞음} · $NOTE27A / (b) ${BAD27B:-맞음} · $NOTE27B"
fi

# 행 #28: 거부 사유가 여럿이어도 커밋 안 된 변경 사유가 나온다 (dirty fixture + probe + 카드 없음)
#   세 사유가 각각 별도 `거부:` 줄 — 커밋 줄('커밋' + fixture 경로) · 외부 컨테이너 줄(prep5-probe) · 카드 줄(카드 경로)
ensure_dir perf/sql/experiments
put_fixture "$FX_DIRTY_SQL" 'SELECT 1; -- prep5_run 검사용 (커밋 안 된 변경)\n'
refuse_run r28 -- "$MAIN_ID" --base E0
BAD28="$(refuse_check r28 "커밋&$FX_DIRTY_SQL|$PROBE_NAME|$CARD_MAIN")"
NOTE28="$(refuse_note r28) · $(script_note r28)"
drop_fixture "$FX_DIRTY_SQL"
if [ -z "$PROBE_NOTE" ] && [ -z "$BAD28" ]; then
  pass 28 "dirty fixture + $PROBE_NAME + 카드 없음 → exit=$(rc_of r28) · 서로 다른 \`거부:\` 줄 3개에 '커밋' + $FX_DIRTY_SQL · $PROBE_NAME · $CARD_MAIN · 상태 불변"
else
  fail 28 "거부 사유가 여럿이어도 커밋 안 된 변경 사유가 나온다" \
    "dirty fixture($FX_DIRTY_SQL) + $PROBE_NAME + 카드 없음으로 본 측정 → exit≠0 · 서로 다른 \`거부:\` 줄 3개 — '커밋' 과 '$FX_DIRTY_SQL' 이 든 줄 · '$PROBE_NAME' 이 든 줄 · '$CARD_MAIN' 이 든 줄 · 상태 불변" \
    "${PROBE_NOTE:+$PROBE_NOTE · }${BAD28:-맞음} · $NOTE28"
fi

# ──────────────────────────────────────────────
# ④ smoke A — probe 실행 중 · 카드 없음 · env 없음 (#29–#41, #52)
# ──────────────────────────────────────────────
echo "[실행] smoke A ($MIX_ID --base E0 --test mixed --smoke, $PROBE_NAME 실행 중) — 약 2.5–3분"
run_exp smokeA "$RUN_TIMEOUT" -- "$MIX_ID" --base E0 --test mixed --smoke
A="$(smoke_dir smokeA "$MIX_ID")"
A_NOTE="$(smoke_note smokeA "$MIX_ID")"
# 직후 kbo_db (다음 실행 전) — #39–#41
Q39="$(psql_q "$MEASURE_DB" "SELECT COUNT(*) FILTER (WHERE user_id <= 200000), COUNT(*) FILTER (WHERE user_id > 200000), COUNT(*) FILTER (WHERE user_id BETWEEN 200001 AND 300000) FROM votes WHERE game_id = 1561")"
Q40="$(psql_q "$MEASURE_DB" "SELECT COUNT(*) FILTER (WHERE user_id > 200000), COUNT(*) FILTER (WHERE user_id BETWEEN $PROBE_START AND $PROBE_END), COUNT(*) FILTER (WHERE user_id BETWEEN $LOAD_START AND $LOAD_END) FROM votes WHERE game_id = 1561 AND player_id = $P_PLAYER")"
Q41="$(psql_q "$MEASURE_DB" "SELECT COUNT(*) FROM votes WHERE game_id = 1561 AND user_id > 200000 AND player_id <> $P_PLAYER")"
# #32 재집계 — lib.sh lock_wait_summary 로 그 회차 wait_events.csv 를 다시 센다
LW_ARGS=()
for n in 1 2 3; do
  : >"$WORK_DIR/lw$n.json"
  if [ -n "$A" ] && [ -f "$ROOT_DIR/$A/run$n/wait_events.csv" ]; then
    lock_wait_summary "$ROOT_DIR/$A/run$n/wait_events.csv" >"$WORK_DIR/lw$n.json" 2>"$WORK_DIR/lw$n.err" || true
  fi
  LW_ARGS+=("$(native_path "$WORK_DIR/lw$n.json")")
done
remove_probe
PROBE_ARMED=0
echo "[실행] smoke A $(script_note smokeA | cut -c1-120) · 대상=${A:-없음} · probe 제거"

# 행 #29: smoke 는 외부 컨테이너를 경고만 하고 진행
WARN29=0
err_has smokeA "$PROBE_NAME" && WARN29=1
if [ -z "$A" ] || [ -n "$PROBE_NOTE" ]; then
  fail 29 "smoke 는 외부 컨테이너를 경고만 하고 진행" "smoke A exit 0 · stderr 경고에 '$PROBE_NAME' · manifest running_containers 에 $PROBE_NAME" "${PROBE_NOTE:-$A_NOTE}"
else
  RES29="$(jsj r29 "$A" "$PROBE_NAME")"
  if [ "${RES29%%$'\t'*}" = "ok" ] && [ "$WARN29" = "1" ]; then
    pass 29 "smoke A exit=0 · stderr 에 '$PROBE_NAME' · ${RES29#*$'\t'}"
  else
    fail 29 "smoke 는 외부 컨테이너를 경고만 하고 진행" "smoke A exit 0 · stderr 경고에 '$PROBE_NAME' · manifest running_containers 에 $PROBE_NAME" \
      "stderr 에 '$PROBE_NAME' $([ "$WARN29" = "1" ] && echo 있음 || echo 없음) · manifest: ${RES29#*$'\t'}"
  fi
fi

dir_row 30 "smoke 는 카드를 확인하지 않는다" \
  "카드 없는 $MIX_ID 의 smoke A exit 0 · manifest card.path=$CARD_MIX · card.checked=false" \
  "$A" "$A_NOTE" r30 "$A" "$CARD_MIX"

dir_row 31 "1회 실행으로 투표 · 랭킹 지표가 남는다" \
  "status=completed · test=mixed · run1~3 요약 vote{count>0 · rate · med · p(95)} · ranking{같음} · vote_failed.rate · ranking_failed.rate 숫자 · run 파일 5종 · explain.txt" \
  "$A" "$A_NOTE" r31 "$A"

dir_row 32 "락 대기가 회차마다 남는다" \
  "runs[i].lock_wait = 그 회차 wait_events.csv 를 lock_wait_summary 로 다시 센 값 (samples ≥ 1)" \
  "$A" "$A_NOTE" r32 "$A" "${LW_ARGS[@]}"

dir_row 33 "반영 지연이 회차마다 남는다" \
  "run1~3 요약 reflect_lag: samples ≥ 3 · lag_request_ms · lag_response_ms · resolution_ms 의 avg/max · unreflected · incomplete · timeout_ms · player · poll_interval_ms 숫자" \
  "$A" "$A_NOTE" r33 "$A"

dir_row 34 "DB live 반영 지연은 0 근처 (측정기 자체 검증)" \
  "run1~3 reflect_lag: unreflected 0 · first_poll = samples · lag_request_ms.max < poll_interval_ms · response_minus_request_ms.min ≥ 0" \
  "$A" "$A_NOTE" r34 "$A"

dir_row 35 "세 회차 모두 1561 = 200,000 에서 시작" \
  "runs[n].votes_1561_start = 200000 · runs[n].postmaster_start_time 이 회차마다 증가" \
  "$A" "$A_NOTE" r35 "$A"

dir_row 36 "끝 = 시작 + 성공 부하 + 성공 측정" \
  "회차마다 votes_1561_end = votes_1561_start + votes_load_created + votes_probe_created · 부하 > 0 · 측정 ≥ 3 · 부하 = 요약 vote_status.201 · 측정 = reflect_lag.votes_created" \
  "$A" "$A_NOTE" r36 "$A"

dir_row 37 "동시 투표 · 랭킹 중 투표 500 · 409 없음" \
  "run1~3 요약 vote_status 의 500 · 409 = 0 · vote_failed.rate = 0" \
  "$A" "$A_NOTE" r37 "$A"

dir_row 38 "정상 회차는 두 실패율과 함께 유효" \
  "runs 3개 · ranking_failed_rate 0 · vote_failed_rate 0 · valid=true" \
  "$A" "$A_NOTE" r38 "$A"

dir_row 39 "투표는 유저 200,001~300,000 만" \
  "smoke A 직후 $MEASURE_DB 1561: user_id ≤ 200000 행 = 200000 · > 200000 행 = 회차 3 votes_1561_end − 200000 · 그 행이 모두 200001~300000" \
  "$A" "$A_NOTE · 조회=$Q39" r39 "$A" "$Q39"

dir_row 40 "부하 투표는 P 에 가지 않는다" \
  "1561 · P($P_PLAYER) · user_id > 200000 행 = 측정 구간($PROBE_START~$PROBE_END) 행 = 회차 3 votes_probe_created · 부하 구간($LOAD_START~$LOAD_END)의 P 표 0" \
  "$A" "$A_NOTE · 조회=$Q40" r40 "$A" "$Q40"

dir_row 41 "측정 요청은 부하 지표에서 빠진다" \
  "run1~3 http_reqs.count = vote.count + ranking.count + reflect_lag.votes + reflect_lag.polls · 회차 3 비-P 새 표(user_id > 200000) = run3 vote_status.201" \
  "$A" "$A_NOTE · 조회=$Q41" r41 "$A" "$Q41"

dir_row 52 "회차 manifest 에 dropped · 샘플러 소요 · 혼합 구성" \
  "runs[].dropped_iterations = 0 · runs[].docker_stats_ms{avg, max} 숫자 · params.mixed{vote_rate, ranking_rate, ranking_pre_vus, ranking_max_vus, probe_interval, poll_interval, probe_timeout, probe_player, load_users, probe_users} · params.duration · params.warmup" \
  "$A" "$A_NOTE" r52 "$A"

# 행 #55 (smoke A 부분): dropped 0 인 회차는 dropped 경고를 내지 않는다 (경고 분기 · valid 판정식은 prep5_static.sh #55)
WARN55="$(tr -d '\r' <"$WORK_DIR/smokeA.err" | grep -F '경고' | grep -F 'dropped_iterations' | head -3 | paste -sd'/' - | cut -c1-240 || true)"
if [ -z "$A" ]; then
  fail 55 "dropped > 0 이면 회차를 유효로 둔 채 경고한다 (smoke A 부분)" "smoke A exit 0 · stderr 에 '경고' + 'dropped_iterations' 줄 0" "$A_NOTE"
elif [ -z "$WARN55" ]; then
  pass 55 "(smoke A) stderr 에 '경고' + 'dropped_iterations' 줄 0 (회차 dropped 0 은 #52)"
else
  fail 55 "dropped > 0 이면 회차를 유효로 둔 채 경고한다 (smoke A 부분)" \
    "smoke A (dropped 0) stderr 에 '경고' 와 'dropped_iterations' 가 함께 든 줄 0" \
    "그런 줄: $WARN55"
fi

dir_row 56 "1561 등식이 어긋나면 회차에 기록하고 경고한다 (smoke A 부분)" \
  "smoke A manifest runs 3개 · runs[].votes_1561_consistent = true (boolean)" \
  "$A" "$A_NOTE" r56 "$A"

# ──────────────────────────────────────────────
# ⑤ smoke B — DDL fixture + 실패 유도 env (#42–#45)
# ──────────────────────────────────────────────
ensure_dir perf/sql/experiments
put_fixture "$FX_BAD_SQL" 'CREATE INDEX %s ON votes(player_id, game_id);\n' "$BAD_INDEX"
echo "[실행] smoke B ($BAD_ID --base E0 --test mixed --smoke · FAULT_VOTE_PLAYER=999999 · FAULT_POLL_URL=$APP_URL/health · PROBE_TIMEOUT=1s)"
run_exp smokeB "$RUN_TIMEOUT" FAULT_VOTE_PLAYER=999999 "FAULT_POLL_URL=$APP_URL/health" PROBE_TIMEOUT=1s -- \
  "$BAD_ID" --base E0 --test mixed --smoke
B="$(smoke_dir smokeB "$BAD_ID")"
B_NOTE="$(smoke_note smokeB "$BAD_ID")"
IDX45="$(psql_q "$MEASURE_DB" "SELECT COUNT(*) FROM pg_indexes WHERE schemaname = 'public' AND tablename = 'votes' AND indexname = '$BAD_INDEX'")"
drop_fixture "$FX_BAD_SQL"
remove_fixtures
echo "[실행] smoke B $(script_note smokeB | cut -c1-120) · 대상=${B:-없음}"

# 행 #42: 투표 실패율 > 1% 회차는 무효
INV42=0
err_has smokeB "무효 회차" && INV42=1
if [ -z "$B" ]; then
  fail 42 "투표 실패율 > 1% 회차는 무효" "smoke B exit 0 · completed · stderr '무효 회차' · runs 3개 valid=false · vote_failed_rate 1 · k6_exit 0" "$B_NOTE"
else
  RES42="$(jsj r42 "$B")"
  if [ "${RES42%%$'\t'*}" = "ok" ] && [ "$INV42" = "1" ]; then
    pass 42 "smoke B exit=0 · stderr 에 '무효 회차' · ${RES42#*$'\t'}"
  else
    fail 42 "투표 실패율 > 1% 회차는 무효" "smoke B exit 0 · completed · stderr '무효 회차' · runs 3개 valid=false · vote_failed_rate 1 · k6_exit 0" \
      "stderr 에 '무효 회차' $([ "$INV42" = "1" ] && echo 있음 || echo 없음) · manifest: ${RES42#*$'\t'}"
  fi
fi

dir_row 43 "투표 500 을 code 별로 센다" \
  "run1~3 요약 vote_fail_codes.23503 > 0 · vote_status.500 > 0 · vote_fail_codes 합 = vote_failed.passes(부하 투표 실패 수)" \
  "$B" "$B_NOTE" r43 "$B"

dir_row 44 "반영을 볼 수 없으면 실패가 아니라 미반영" \
  "run1~3 reflect_lag.unreflected = samples ≥ 1 · runs[].ranking_failed_rate 0 · k6_exit 0" \
  "$B" "$B_NOTE" r44 "$B"

# 행 #45: mixed 는 회차마다 DDL 을 다시 적용
if [ -z "$B" ]; then
  fail 45 "mixed 는 회차마다 DDL 을 다시 적용" "runs[1..3].votes_indexes 에 $BAD_INDEX · completed · 실행 직후 pg_indexes 1행" "$B_NOTE · pg_indexes=$IDX45"
else
  RES45="$(jsj r45 "$B" "$BAD_INDEX")"
  if [ "${RES45%%$'\t'*}" = "ok" ] && [ "$IDX45" = "1" ]; then
    pass 45 "${RES45#*$'\t'} · 실행 직후 pg_indexes votes.$BAD_INDEX 1행"
  else
    fail 45 "mixed 는 회차마다 DDL 을 다시 적용" "runs[1..3].votes_indexes 에 $BAD_INDEX · completed · 실행 직후 pg_indexes 1행" \
      "manifest: ${RES45#*$'\t'} · pg_indexes=${IDX45:-출력 없음}행"
  fi
fi

# ──────────────────────────────────────────────
# ⑥ #47 — 리셋은 nginx 를 재시작하고 두 앱으로 보낸다
# ──────────────────────────────────────────────
NGX0="$(started_at kbo-nginx)"
RC47=0
(
  cd "$ROOT_DIR"
  for v in "${RUN_CLEAR[@]}"; do unset "$v"; done
  timeout -k 15 "$RESET_TIMEOUT" bash "$RESET_SH"
) >"$WORK_DIR/r47.out" 2>"$WORK_DIR/r47.err" || RC47=$?
echo "$RC47" >"$WORK_DIR/r47.rc"
NGX1="$(started_at kbo-nginx)"
APP1_47="$(started_at kbo-app-1)"
APP2_47="$(started_at kbo-app-2)"
IFS=$'\t' read -r V47 S47 <<<"$(check_db_6)"
BAD47=()
[ "$RC47" = "0" ] || BAD47+=("$(script_note r47)")
for pair in "리셋 전 nginx|$NGX0" "app-1|$APP1_47" "app-2|$APP2_47"; do
  res="$(jsj gt "$NGX1" "${pair#*|}")"
  [ "${res%%$'\t'*}" = "ok" ] || BAD47+=("nginx StartedAt ≤ ${pair%%|*} (${res#*$'\t'})")
done
[ "$V47" = "ok" ] || BAD47+=("check_db_6 $V47 ($S47)")
if [ "${#BAD47[@]}" = "0" ]; then
  pass 47 "reset_db.sh exit=0 · nginx StartedAt $NGX1 > 리셋 전 $NGX0 · > app-1 $APP1_47 · > app-2 $APP2_47 · /check/db — $S47"
else
  fail 47 "리셋은 nginx 를 재시작하고 두 앱으로 보낸다" \
    "bash $RESET_SH exit 0 · nginx StartedAt > 리셋 전 · > app-1 · app-2 StartedAt · check_db_6 ok (app-1 · app-2)" \
    "$(printf '%s / ' "${BAD47[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# ⑦ #48 · #54 — read 는 실험 시작 때 한 번만 리셋 · 재생성 (회귀 + postmaster_start_time) · read 회차에도 락 대기
# ──────────────────────────────────────────────
echo "[실행] read smoke ($READ_ID --base E0 --smoke)"
run_exp read48 "$RUN_TIMEOUT" -- "$READ_ID" --base E0 --smoke
R48="$(smoke_dir read48 "$READ_ID")"
R48_NOTE="$(smoke_note read48 "$READ_ID")"
PG48="$(started_at kbo-postgres)"
dir_row 48 "read 는 실험 시작 때 한 번만 리셋 · 재생성" \
  "$READ_ID --base E0 --smoke exit 0 · 실행 후 kbo-postgres StartedAt = manifest postgres_started_at · runs 3개 valid=true · runs[].postmaster_start_time 세 값이 같고 postgres_started_at 이후 ${PM_TOL_MS}ms 안" \
  "$R48" "$R48_NOTE" r48 "$R48" "$PG48" "$PM_TOL_MS"

# 행 #54: read 회차에도 락 대기가 남는다 — #32 와 같은 재집계 비교
LW54_ARGS=()
for n in 1 2 3; do
  : >"$WORK_DIR/lw54_$n.json"
  if [ -n "$R48" ] && [ -f "$ROOT_DIR/$R48/run$n/wait_events.csv" ]; then
    lock_wait_summary "$ROOT_DIR/$R48/run$n/wait_events.csv" >"$WORK_DIR/lw54_$n.json" 2>"$WORK_DIR/lw54_$n.err" || true
  fi
  LW54_ARGS+=("$(native_path "$WORK_DIR/lw54_$n.json")")
done
dir_row 54 "read 회차에도 락 대기가 남는다" \
  "read smoke manifest runs[i].lock_wait = 그 회차 wait_events.csv 를 lock_wait_summary 로 다시 센 값 (samples ≥ 1)" \
  "$R48" "$R48_NOTE" r32 "$R48" "${LW54_ARGS[@]}"

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "PREP-5 run: 전 행 통과 (#26–#45, #47, #48, #52, #54, #55 · #56 smoke A 부분)"
  exit 0
fi
echo "PREP-5 run: 실패 행 ${FAILED_ROWS[*]}"
exit 1
