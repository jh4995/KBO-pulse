#!/usr/bin/env bash
# ──────────────────────────────────────────────
# FIX-MIXED-READRATE 인수 검사 — 회차 집계 구간 = k6 부하 구간 · 랭킹 고정 도착률 실행 · 랭킹 dropped 경고 · 혼합 워밍업 ·
#   k6 조기 종료 (명세표 행 #24–#39, #49, 위치 FRR — 컨테이너와 kbo_db 를 바꾼다)
#
# 사용법:  bash perf/checks/fixreadrate_run.sh
# 전제:    perf/.experiment.lock 이 없다. docker 데몬이 응답한다. 저장소 루트에 .env 가 있다.
#          curl · git · k6 · node · timeout 이 있다 (node 는 JSON 판정용).
#          override 구성(bash perf/scripts/compose.sh up …)으로 postgres · app-1 · app-2 · nginx · redis 가 실행 중이다.
#          kbo_db 가 있고 TEMPLATE_DB 가 템플릿(datistemplate)으로 있다. perf/bases/E0.list 가 있다.
#          이 검사의 실험 ID(_fixread_mix · _fixread_drop · _fixread_k6fail · _fixread_read)의 출력 경로
#          (perf/results/<ID> · perf/results/_smoke/<ID>)와 자기 적용물(perf/pg/<ID>.conf · perf/sql/experiments/<ID>.sql)이 없다.
# 환경변수 (기본값):
#   PG_USER=kbo_user                컨테이너 안 psql 사용자
#   APP_URL=http://localhost        nginx 주소
#   APP_WAIT=60                     앱이 /check/db 200 을 낼 때까지 기다리는 최대 시간(초)
#   TEMPLATE_DB=kbo_perf_template   리셋 원본 템플릿 DB
#   RUN_TIMEOUT=600                 smoke 실행 1회의 상한(초) — 넘으면 TERM (exit 124 — #49 의 "전체 제한 시간")
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 행:   smoke A   #24 회차 시작 시각은 k6 초기화 뒤 · #25 샘플 첫 행은 부하 시작 이후 · #26 뺀 시간을 남긴다 ·
#                 #27 실제 부하 시작을 잘라내지 않는다 · #28 회차 끝 = k6 부하 끝 · #29 lock_wait 는 집계 구간 파일 그대로 ·
#                 #31 랭킹이 고정 도착률로 돈다 · #32 요약 · params.mixed 에 랭킹 구성 · #33 혼합 워밍업은 같은 도착률로 랭킹만 ·
#                 #34 워밍업은 투표하지 않는다 · #35 dropped 0 이면 경고 없음
#       smoke B   #36 랭킹 dropped 는 회차마다 경고한다 · #37 랭킹 dropped 를 투표 몫으로 세지 않는다 · #38 랭킹 dropped 는 유효 판정 밖
#       smoke C   #49 k6 가 일시정지 상태에 오지 못하고 끝나도 멈추지 않는다
#       read      #30 read 에도 같은 구간 규칙 · #39 read 워밍업은 ranking.js 그대로
#       (#1–#23 은 perf/checks/fixreadrate_static.sh 다 — 이 파일에 없다)
#
# smoke A = `_fixread_mix --base E0 --test mixed --smoke` (env 없음 = 기본값) + 지연 shim
# smoke B = `_fixread_drop --base E0 --test mixed --smoke` · RANKING_RATE=200 RANKING_PRE_VUS=1 RANKING_MAX_VUS=1 (shim 없음 — 랭킹 dropped 유도)
# smoke C = `_fixread_k6fail --base E0 --test mixed --smoke` + 조기 종료 shim
# read    = `_fixread_read --base E0 --smoke` + 지연 shim
#
# ── PATH shim — WORK_DIR(mktemp, 저장소 밖) 아래 bin 디렉터리의 `k6` bash 스크립트 ──
#   `k6 run` 이 아닌 하위 명령(version · inspect …)은 실제 k6(검사 시작 때 `command -v k6`)로 그대로 넘긴다.
#   `k6 run` 은 호출마다 로그 디렉터리에 <L>.<pid>.args(인자 한 줄에 하나) · .env(호출 환경의 k6 env — RANKING_* · VOTE_* · SMOKE ·
#   DURATION · SUMMARY_PATH · VUS · URL · PROBE_* · POLL_* · LOAD_* · FAULT_*) · .times("L L′ E rc") 를 남긴다.
#   측정 회차 호출 = 인자 중 하나에 'SUMMARY_PATH=' 가 든 호출 (요약 경로 …/run<n>/k6_summary.json 으로 회차 n 을 안다). 나머지 = 워밍업.
#   지연 shim: 호출 시각 L 을 적고 SHIM_DELAY(3)초 뒤(L′) 실제 k6 에 인자를 그대로(--paused · --address 포함) 넘긴다. 실제 k6 가 끝난
#     시각이 E. TERM · INT · HUP 을 받으면 실제 k6 에 넘기고 끝날 때까지 기다린다.
#   조기 종료 shim: 측정 회차 호출만 실제 k6 없이 즉시 exit 1 (워밍업은 실제 k6 그대로).
#
# ── run_experiment.sh 계약 (이 검사가 읽는 형식 — GREEN 은 이 형식을 그대로 쓴다) ──
#   회차 집계 구간 = k6 부하 구간 (게이트 1 Q1 · Q2): runs[].started_at = 부하 시작(일시정지 해제) 무렵 · ended_at = k6 종료 무렵.
#     wait_events.csv · docker_stats.csv 의 행은 그 구간 안의 샘플만, runs[].lock_wait 는 그 wait_events.csv 를 lock_wait_summary 로 센 값.
#   runs[].excluded_start_s = k6 를 부른 뒤 부하 시작까지 뺀 시간(초, 숫자) · runs[].excluded_end_s = 끝에서 뺀 시간(초, 숫자 ≥ 0).
#     read · mixed 모두.
#   mixed runs[]: vote_dropped_iterations · ranking_dropped_iterations (정수, 시나리오별) · dropped_iterations = k6 합계.
#     ranking_dropped_iterations > 0 이면 회차마다 stderr 경고 줄 하나 — '경고' · 'ranking_dropped_iterations' · '회차 <n>' 을 함께 담는다.
#     투표 dropped 경고 줄은 'vote_dropped_iterations' 를 담는다 (fixreadrate 의 투표 dropped 경고 판정 = '경고' + 'dropped_iterations' 가
#     든 줄 중 'ranking_dropped_iterations' 가 없는 줄). 둘 다 유효 판정에 넣지 않는다.
#   mixed 워밍업 = `k6 run … perf/k6/mixed_1561.js` (SUMMARY_PATH 없음) · 랭킹만 모드 RANKING_ONLY=1 · DURATION=<워밍업 시간> ·
#     실효 랭킹 도착률 = params.mixed.ranking_rate (이 검사는 그 호출의 -e 인자 · 기록된 env 로 실제 k6 inspect 를 다시 돌려 확인한다).
#   params.mixed (= 회차 1 요약 config) 에 ranking_rate · ranking_pre_vus · ranking_max_vus (ranking_vus 키 없음) · ranking_url(끝 limit=5).
#     mixed manifest params.vus = null (Q7).
#   k6 가 일시정지 상태에 오지 못하고 끝나면 대기를 멈추고 그 회차를 무효(k6_exit ≠ 0 · valid false)로 남긴 채 다음 회차로 간다 (#49).
#
# 판정 기준 (계획 §6):
#   #24 회차 i 의 started_at ≥ 그 회차 측정 k6 의 L′ᵢ
#   #25 run i 의 wait_events.csv · docker_stats.csv 첫 데이터 행 ts ≥ started_at 이고 ≥ L′ᵢ
#       (wait_events.csv 는 postgres 시계 — 허용 폭 PG_TOL_MS, docker_stats.csv 는 호스트 시계라 엄격. 게이트 2)
#   #26 excluded_start_s 숫자 ≥ 3.0 · |excluded_start_s − (started_at − Lᵢ)| ≤ 0.5 s
#   #27 smoke A 직후 kbo_db 1561 · user_id > 200000 의 min(voted_at) (회차 3) — runs[2].started_at ≤ min + 300 ms + PG_TOL_MS (게이트 2)
#   #28 −500 ≤ (ended_at − started_at) − test_run_duration_ms ≤ 1000 ms · ended_at ≤ Eᵢ + 1000 ms · 두 CSV 마지막 행 ts ≤ ended_at ·
#       excluded_end_s 숫자 ≥ 0 (마지막 행 비교 중 wait_events.csv 만 허용 폭 PG_TOL_MS — 게이트 2)
#   #29 runs[i].lock_wait = lock_wait_summary(run i wait_events.csv) · samples ≤ ⌈(ended_at − started_at) 초⌉ + 1
#   #31 회차마다 runs[].ranking_dropped_iterations 0 · |요약 ranking.count − config.ranking_rate × config.duration(초)| ≤ 1
#   #32 params.mixed · 회차 요약 config 의 ranking_rate · ranking_pre_vus · ranking_max_vus = k6 inspect -e SMOKE=1 의 ranking rate ·
#       preAllocatedVUs · maxVUs · ranking_vus 키 없음 · params.mixed.ranking_url 끝 'limit=5' · params.vus null
#   #33 SUMMARY_PATH 없는 k6 run 3개 — 모두 mixed_1561.js · RANKING_ONLY=1 · DURATION=5s · 실효 ranking.rate = params.mixed.ranking_rate ·
#       smoke A 의 ranking.js 호출 0
#   #34 runs[].votes_1561_start 세 회차 200000
#   #35 stderr '경고' + 'ranking_dropped_iterations' 줄 0 · 투표 dropped 경고 줄 0 (#37 과 같은 식 — '경고' + 'dropped_iterations' 가 든 줄 중
#       'ranking_dropped_iterations' 없는 줄, 게이트 2) · runs[] 두 키 정수 0
#   #36 회차마다 ranking_dropped_iterations > 0 · '경고' + 'ranking_dropped_iterations' + '회차 n' 줄이 n = 1 · 2 · 3 마다 정확히 1개
#   #37 vote_dropped_iterations 0 · 투표 dropped 경고 줄 0 · dropped_iterations = vote + ranking
#   #38 세 회차 ranking_dropped_iterations > 0 · vote_failed_rate · ranking_failed_rate 0 · k6_exit 0 (판정 전제 — 아니면 판정 불가,
#       게이트 2) 이고 valid true
#   #49 (축 회귀 — 게이트 2) exit 0(timeout 아님) · manifest completed · 세 회차 k6_exit ≠ 0 · valid false · stderr '무효 회차' · 끝난 뒤 lock 없음
#   #30 read 실행에 #24 · #25 · #26 · #28 같은 판정
#   #39 read shim 로그의 워밍업 k6 run 모두 ranking.js · VUS=10
#
# 주의: 컨테이너와 kbo_db 를 실제로 바꾼다 (리셋 · postgres · app 재생성). 순서:
#         ① 전제 ② 시작 상태 · 정리 무장 · shim ③ smoke A → 직후 kbo_db min(voted_at)(#27) ④ smoke B ⑤ smoke C ⑥ read ⑦ 판정
#       run_experiment.sh 는 저장소 루트에서 `timeout` 으로 감싸 부르고, PG_CONF · 자원 제한 6개 · REDIS_ENABLED · VUS · DURATION · WARMUP ·
#       URL · SMOKE* · SUMMARY_PATH · mixed k6 env(새 RANKING_* 4개 · 없어진 RANKING_VUS 포함) · K6_VERSION_PIN 을 지운 뒤 행이 정한 값만 넣는다.
#       판정 가능 조건 — 행은 그 실행이 exit 0 이고 _smoke/<ID>/ 아래 폴더가 정확히 1개 · manifest.json 이 있을 때만 통과할 수 있다
#         (출처: prep5_run.sh smoke_dir). 아니면 "판정 불가"로 실패한다.
#       wait_events.csv 의 ts 와 voted_at 은 postgres 컨테이너 시계, 나머지 시각은 호스트 시계다 (게이트 2 — 계획 Q9).
#         검사 준비에서 두 시계 차를 CLOCK_SAMPLES(5)번 재(호스트 시각 → psql clock_timestamp() → 호스트 시각) 왕복이 가장 짧은 표본을 쓴다 —
#         시계 차 = postgres − 왕복 중간, 불확도 = 왕복 ÷ 2, 허용 폭 PG_TOL_MS = |시계 차| + 불확도 (ms, 올림). 이 허용 폭은
#         postgres 시계 값과 호스트 시각을 비교하는 판정(#25 · #28 의 wait_events.csv 부분, #27, #30 의 같은 판정)에만 쓰고 판정 출력에 남긴다.
#         호스트 시계끼리(docker_stats.csv · shim L/L′/E · started_at/ended_at) 판정은 엄격하다. 시계 차를 재지 못하면 전제 불충족(exit 2).
#       trap 정리: _smoke/_fixread_* 출력. 맨 끝(모든 판정 뒤)에 환경 복구 — PG_CONF=base 로 postgres 재생성 → .env 값으로 app-1 · app-2
#         재생성 → nginx 재시작 → 두 앱 확인 (출처: fixcalib_run.sh restore_env). lock 이 있으면 건너뛴다. 실패해도 판정 · exit 코드는 바꾸지 않는다.
#       이 검사의 임시 파일(shim · shim 로그 포함)은 전부 WORK_DIR(mktemp, 저장소 밖)에 둔다.
#
# RED 기록 (구현 전 — run_experiment.sh 는 R_START 를 k6 호출 전에 찍고 샘플러 정지 뒤 R_END 를 찍는다 · --paused 없음 ·
#           mixed 워밍업 = ranking.js · runs[] 에 excluded_* · 시나리오별 dropped 없음, mixed_1561.js 랭킹 constant-vus):
#       실패 예상 — #24 · #25 · #26 · #28 · #30(지연 shim 3초 때문에 결정적) · #31 · #32 · #33 · #35 · #36 · #37 (키 · 구성 없음).
#       통과 가능 — #27(남김 행) · #29 · #34 · #39(회귀 · 금지 가드) · #49(축 회귀 — 일시정지 대기가 없어 지금도 멈추지 않는다).
#       #38 은 게이트 2 이후 판정 불가로 실패한다 (지금 코드는 runs[].ranking_dropped_iterations 가 없어 전제 — 랭킹 dropped > 0 — 를 확인할 수 없다).
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../scripts/lib.sh
source "$ROOT_DIR/perf/scripts/lib.sh"

RUN_TIMEOUT="${RUN_TIMEOUT:-600}"

RUN_SH="perf/scripts/run_experiment.sh"
MIXED_JS="perf/k6/mixed_1561.js"

MIX_ID="_fixread_mix"
DROP_ID="_fixread_drop"
FAIL_ID="_fixread_k6fail"
READ_ID="_fixread_read"
ALL_IDS=("$MIX_ID" "$DROP_ID" "$FAIL_ID" "$READ_ID")
SMOKE_ROOT="perf/results/_smoke"

# 지연 shim 의 `k6 run` 지연 (초)
SHIM_DELAY=3
# smoke B — 랭킹 dropped 유도 (도착률 200/s 를 VU 1개로)
DROP_ENV=(RANKING_RATE=200 RANKING_PRE_VUS=1 RANKING_MAX_VUS=1)
# 계획 §6 판정 한계
EXCL_MIN_S=3.0
EXCL_TOL_S=0.5
VOTE_LAG_TOL_MS=300
END_DIFF_MIN_MS=-500
END_DIFF_MAX_MS=1000
END_AFTER_K6_MS=1000
# smoke 기본 워밍업 (run_experiment.sh SMOKE_WARMUP 기본값) · read smoke VU (SMOKE_VUS 기본값)
SMOKE_WARMUP_DEFAULT=5s
READ_SMOKE_VUS=10

# lib.sh MIXED_ENV 의 사본 + FIX-MIXED-READRATE 의 랭킹 env 4개 (스텁 lib.sh 에 없어도 지운다)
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

# restore_env — 측정 상태로 남은 컨테이너를 기본 구성으로 되돌린다 (출처: perf/checks/fixcalib_run.sh, 판정 없음 · 실패는 경고하고 1)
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

cleanup() {
  local rc=$? id d
  if [ "$OUT_ARMED" = "1" ]; then
    for id in "${ALL_IDS[@]}"; do
      d="$ROOT_DIR/$SMOKE_ROOT/$id"
      [ -e "$d" ] && rm -rf -- "$d"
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
# 공용 함수 (출처: perf/checks/fixcalib_run.sh · prep5_run.sh)
# ──────────────────────────────────────────────

# native_path <경로> — Windows(Git Bash)면 cygpath -m 으로 바꾼다 (k6 · node 는 네이티브 프로그램). Linux 는 그대로
native_path() {
  if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi
}

# unset_args — RUN_CLEAR 를 지우는 env 인자 (-u 이름 …) 를 UNSET_ARGS 배열에
UNSET_ARGS=()
for v in "${RUN_CLEAR[@]}"; do UNSET_ARGS+=("-u" "$v"); done

# run_exp <이름> <timeout 초> [env 할당...] -- <run_experiment 인자...>
#   RUN_CLEAR 를 지우고 할당한 값만 넣어 저장소 루트에서 `timeout <초> bash perf/scripts/run_experiment.sh …` 를 실행한다.
#   stdout → $WORK_DIR/<이름>.out, stderr → <이름>.err, 종료 코드 → <이름>.rc (124 = timeout)
run_exp() {
  local name="$1" to="$2"; shift 2
  local assigns=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do assigns+=("$1"); shift; done
  shift
  local rc=0
  (cd "$ROOT_DIR" && env "${UNSET_ARGS[@]}" ${assigns[@]+"${assigns[@]}"} timeout -k 15 "$to" bash "$RUN_SH" "$@") \
    >"$WORK_DIR/$name.out" 2>"$WORK_DIR/$name.err" || rc=$?
  echo "$rc" >"$WORK_DIR/$name.rc"
}

# script_note <이름> — "exit=<rc> · stderr: <마지막 5줄>"
script_note() { printf 'exit=%s · stderr: %s' "$(rc_of "$1")" "$(err_of "$1")"; }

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

# err_lines <이름> <문자열>... — run_exp stderr(CR 제거)에서 모든 문자열이 든 줄
err_lines() {
  local name="$1" sel n
  shift
  sel="$(tr -d '\r' <"$WORK_DIR/$name.err")"
  for n in "$@"; do sel="$(printf '%s\n' "$sel" | grep -F -- "$n" || true)"; done
  printf '%s' "$sel" | sed '/^$/d'
}

# vote_drop_warn_lines <이름> — 투표 dropped 경고 줄 = '경고' + 'dropped_iterations' 가 든 줄 중 'ranking_dropped_iterations' 가 없는 줄
vote_drop_warn_lines() { err_lines "$1" '경고' 'dropped_iterations' | grep -vF 'ranking_dropped_iterations' || true; }

# make_shim <디렉터리> <모드 delay|fail> <로그 디렉터리> — <디렉터리>/k6 PATH shim (헤더 계약)
make_shim() {
  local dir="$1" mode="$2" log="$3"
  mkdir -p -- "$dir" "$log"
  {
    echo '#!/usr/bin/env bash'
    echo '# fixreadrate_run.sh 가 만든 PATH shim — `k6 run` 만 기록 · 지연(delay) 또는 측정 회차 조기 종료(fail), 나머지는 실제 k6 (WORK_DIR 아래, 검사가 끝나면 지운다)'
    printf 'REAL_K6=%q\n' "$REAL_K6"
    printf 'MODE=%q\n' "$mode"
    printf 'LOG_DIR=%q\n' "$log"
    printf 'DELAY=%q\n' "$SHIM_DELAY"
    cat <<'SH'
if [ "${1:-}" != "run" ]; then
  exec "$REAL_K6" "$@"
fi
L="$(date +%s%3N)"
base="$LOG_DIR/$L.$$"
printf '%s\n' "$@" >"$base.args"
env | grep -E '^(RANKING_[A-Z_]*|VOTE_[A-Z_]*|SMOKE|DURATION|SUMMARY_PATH|VUS|URL|PROBE_[A-Z_]*|POLL_[A-Z_]*|LOAD_[A-Z_]*|FAULT_[A-Z_]*)=' >"$base.env" || true
measure=0
[ -z "${SUMMARY_PATH:-}" ] || measure=1
for a in "$@"; do
  case "$a" in *SUMMARY_PATH=*) measure=1 ;; esac
done
if [ "$MODE" = "fail" ]; then
  if [ "$measure" = "1" ]; then
    echo "$L - $(date +%s%3N) 1" >"$base.times"
    exit 1
  fi
  exec "$REAL_K6" "$@"
fi
sleep "$DELAY"
L2="$(date +%s%3N)"
"$REAL_K6" "$@" &
child=$!
trap 'kill "$child" 2>/dev/null || true' TERM INT HUP
rc=0
wait "$child" || rc=$?
while kill -0 "$child" 2>/dev/null; do wait "$child" || rc=$?; done
E="$(date +%s%3N)"
echo "$L $L2 $E $rc" >"$base.times"
exit "$rc"
SH
  } >"$dir/k6"
  chmod +x "$dir/k6"
}

# ──────────────────────────────────────────────
# 판정기 (node) — manifest · k6 요약 · CSV · shim 로그를 읽어 "ok<TAB>요약" 또는 "ng<TAB>실제" 를 출력한다
# ──────────────────────────────────────────────
cat >"$WORK_DIR/judge.js" <<'JS'
const fs = require("fs");
const path = require("path");

const out = (ok, msg) =>
  process.stdout.write((ok ? "ok" : "ng") + "\t" + String(msg).replace(/[\t\r\n]+/g, " ").slice(0, 1200));
const readJSON = (p) => JSON.parse(fs.readFileSync(p, "utf8"));
const man = (dir) => readJSON(path.join(dir, "manifest.json"));
const num = (x) => (typeof x === "number" ? x : typeof x === "string" && x.trim() !== "" ? Number(x) : NaN);
const obj = (x) => (x && typeof x === "object" && !Array.isArray(x) ? x : null);
const J = JSON.stringify;
const RUNS = ["run1", "run2", "run3"];
const runsOf = (m) => (Array.isArray(m.runs) ? m.runs : null);
const sumOf = (dir, i) => { try { return readJSON(path.join(dir, RUNS[i], "k6_summary.json")); } catch (e) { return null; } };
const need3 = (runs, bad) => { if (!runs || runs.length !== 3) bad.push("runs " + (runs ? runs.length + "개" : "배열 아님")); };
// toMs — ISO 시각 → epoch ms (출처: fixcalib_run.sh)
function toMs(v) {
  let s = String(v == null ? "" : v).trim();
  s = s.replace(/^(\d{4}-\d{2}-\d{2})[ T]/, "$1T").replace(/(\.\d{3})\d+/, "$1");
  return Date.parse(s);
}
// durationMs — k6 시간 문자열 → ms (출처: mixed_1561.js durationMs)
function durationMs(v) {
  if (typeof v === "number") return v;
  const s = String(v == null ? "" : v).trim();
  const unit = { ms: 1, s: 1000, m: 60000, h: 3600000 };
  const re = /(\d+(?:\.\d+)?)(ms|s|m|h)/g;
  let total = 0, consumed = "", m;
  while ((m = re.exec(s)) !== null) { total += parseFloat(m[1]) * unit[m[2]]; consumed += m[0]; }
  return consumed !== "" && consumed === s ? total : NaN;
}
const iso = (ms) => (Number.isFinite(ms) ? new Date(ms).toISOString() : String(ms));
// ePairs — k6 인자 배열에서 -e / --env 값 (K=V) 목록
function ePairs(args) {
  const outp = [];
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if ((a === "-e" || a === "--env") && i + 1 < args.length) { outp.push(args[++i]); continue; }
    if (a.startsWith("--env=")) outp.push(a.slice(6));
    else if (/^-e[^-]/.test(a)) outp.push(a.slice(2));
  }
  return outp;
}
// shimCalls — shim 로그 디렉터리의 k6 run 호출 (L 순)
function shimCalls(dir) {
  const files = fs.existsSync(dir) ? fs.readdirSync(dir) : [];
  const bases = [...new Set(files.filter((f) => f.endsWith(".args")).map((f) => f.slice(0, -5)))];
  return bases.map((b) => {
    const rd = (ext) => { try { return fs.readFileSync(path.join(dir, b + ext), "utf8").replace(/\r/g, ""); } catch (e) { return null; } };
    const args = (rd(".args") || "").split("\n").filter((x) => x !== "");
    const env = (rd(".env") || "").split("\n").filter((x) => x !== "");
    const t = (rd(".times") || "").trim().split(/\s+/);
    const pairs = ePairs(args);
    const sp = pairs.concat(env).find((p) => p.startsWith("SUMMARY_PATH=")) || args.find((a) => a.indexOf("SUMMARY_PATH=") >= 0) || "";
    const rm = /run(\d+)[\\/]k6_summary\.json/.exec(sp);
    const script = args.filter((a) => /\.js$/.test(a)).pop() || "";
    return {
      base: b, args, env, pairs, script,
      L: num(t[0]), L2: num(t[1]), E: num(t[2]), rc: t[3],
      measure: args.some((a) => a.indexOf("SUMMARY_PATH=") >= 0) || env.some((p) => p.startsWith("SUMMARY_PATH=")),
      run: rm ? Number(rm[1]) : null,
    };
  }).sort((a, b) => num(a.base.split(".")[0]) - num(b.base.split(".")[0]));
}
// measureOf — 회차 n(1~3) 의 측정 k6 호출 (없거나 둘 이상이면 문자열 사유)
function measureOf(calls, n) {
  const c = calls.filter((x) => x.measure && x.run === n);
  if (c.length !== 1) return "회차 " + n + " 측정 k6 run 호출 " + c.length + "개 (shim 로그)";
  if (!Number.isFinite(c[0].L) || !Number.isFinite(c[0].L2) || !Number.isFinite(c[0].E)) return "회차 " + n + " shim 시각 기록 불완전 " + J([c[0].L, c[0].L2, c[0].E]);
  return c[0];
}
// csvTs — CSV 첫 칸(ts) 목록 (헤더 제외, 빈 줄 제외)
function csvTs(file) {
  let lines;
  try { lines = fs.readFileSync(file, "utf8").replace(/\r/g, "").split("\n"); } catch (e) { return null; }
  return lines.slice(1).filter((l) => l !== "").map((l) => toMs(l.split(",")[0]));
}
// interval — 회차 집계 구간 판정 (#24 · #25 · #26 · #28 — read 의 #30 도 같은 함수)
//   pgTol — postgres 시계 값(wait_events.csv ts)과 호스트 시각 비교에만 쓰는 허용 폭(ms). docker_stats.csv 는 호스트 시계라 0
function interval(dir, logDir, rows, pgTol) {
  const tolOf = (f) => (f === "wait_events.csv" ? num(pgTol) || 0 : 0);
  const m = man(dir);
  const runs = runsOf(m);
  const calls = shimCalls(logDir);
  const res = {};
  for (const r of rows) res[r] = { bad: [], note: [] };
  if (!runs || runs.length !== 3) { for (const r of rows) res[r].bad.push("runs " + (runs ? runs.length + "개" : "배열 아님")); return res; }
  runs.forEach((run, i) => {
    const t = RUNS[i];
    const c = measureOf(calls, i + 1);
    const S = toMs(run.started_at), En = toMs(run.ended_at);
    for (const r of rows) if (typeof c === "string") res[r].bad.push(c);
    if (typeof c === "string") return;
    if (res["24"]) {
      if (!(S >= c.L2)) res["24"].bad.push(t + " started_at " + run.started_at + " < k6 실제 시작 L′ " + iso(c.L2) + " (" + (S - c.L2) + "ms)");
      res["24"].note.push(t + " started_at − L′ = " + (S - c.L2) + "ms");
    }
    if (res["25"]) {
      for (const f of ["wait_events.csv", "docker_stats.csv"]) {
        const ts = csvTs(path.join(dir, t, f));
        if (!ts) { res["25"].bad.push(t + "/" + f + " 없음"); continue; }
        if (!ts.length) { res["25"].bad.push(t + "/" + f + " 데이터 행 없음"); continue; }
        const tl = tolOf(f), tn = " (허용 " + tl + "ms)";
        if (!(ts[0] >= S - tl)) res["25"].bad.push(t + "/" + f + " 첫 행 " + iso(ts[0]) + " < started_at " + run.started_at + " (" + (ts[0] - S) + "ms" + tn + ")");
        if (!(ts[0] >= c.L2 - tl)) res["25"].bad.push(t + "/" + f + " 첫 행 " + iso(ts[0]) + " < L′ " + iso(c.L2) + " (" + (ts[0] - c.L2) + "ms" + tn + ")");
        res["25"].note.push(t + "/" + f.split("_")[0] + " 첫 행 − started_at = " + (ts[0] - S) + "ms (허용 " + tl + "ms)");
      }
    }
    if (res["26"]) {
      const x = run.excluded_start_s, want = (S - c.L) / 1000;
      if (typeof x !== "number") res["26"].bad.push("runs[" + i + "].excluded_start_s=" + J(x) + " (started_at − L = " + want.toFixed(3) + "s)");
      else {
        if (!(x >= 3.0)) res["26"].bad.push("runs[" + i + "].excluded_start_s=" + x + " < 3.0");
        if (!(Math.abs(x - want) <= 0.5)) res["26"].bad.push("runs[" + i + "].excluded_start_s=" + x + " vs started_at − L = " + want.toFixed(3) + "s (차 > 0.5)");
      }
      res["26"].note.push(t + " excluded_start_s " + J(x) + " · started_at − L " + want.toFixed(3) + "s");
    }
    if (res["28"]) {
      const s = sumOf(dir, i);
      const trd = s ? num(s.test_run_duration_ms) : NaN;
      const diff = En - S - trd;
      if (!Number.isFinite(diff)) res["28"].bad.push(t + " 구간 − test_run_duration_ms 계산 불가 (" + run.started_at + " ~ " + run.ended_at + " · " + J(s && s.test_run_duration_ms) + ")");
      else if (!(diff >= -500 && diff <= 1000)) res["28"].bad.push(t + " (ended_at − started_at) − test_run_duration_ms = " + diff.toFixed(0) + "ms (기대 −500~1000)");
      if (!(En <= c.E + 1000)) res["28"].bad.push(t + " ended_at " + run.ended_at + " > k6 종료 E " + iso(c.E) + " + 1000ms (" + (En - c.E) + "ms)");
      for (const f of ["wait_events.csv", "docker_stats.csv"]) {
        const ts = csvTs(path.join(dir, t, f));
        if (!ts || !ts.length) { res["28"].bad.push(t + "/" + f + " 데이터 행 없음"); continue; }
        const last = ts[ts.length - 1];
        const tl = tolOf(f);
        if (!(last <= En + tl)) res["28"].bad.push(t + "/" + f + " 마지막 행 " + iso(last) + " > ended_at " + run.ended_at + " (" + (last - En) + "ms · 허용 " + tl + "ms)");
      }
      const xe = run.excluded_end_s;
      if (!(typeof xe === "number" && xe >= 0)) res["28"].bad.push("runs[" + i + "].excluded_end_s=" + J(xe));
      res["28"].note.push(t + " 구간 − k6 = " + (Number.isFinite(diff) ? diff.toFixed(0) : "?") + "ms · ended_at − E = " + (En - c.E) + "ms · excluded_end_s " + J(xe));
    }
  });
  return res;
}
function emit(res, row) {
  const r = res[row];
  r.bad.length ? out(false, r.bad.join(", ") + " | " + r.note.join(" / ")) : out(true, r.note.join(" / "));
}
// numsEq — lock_wait 객체 비교 (samples · lock_sessions · by_event)
function lwEq(a, b) {
  if (!obj(a) || !obj(b)) return false;
  if (num(a.samples) !== num(b.samples) || num(a.lock_sessions) !== num(b.lock_sessions)) return false;
  const ea = obj(a.by_event) || {}, eb = obj(b.by_event) || {};
  const ka = Object.keys(ea).sort(), kb = Object.keys(eb).sort();
  return J(ka) === J(kb) && ka.every((k) => num(ea[k]) === num(eb[k]));
}

const H = {
  r24(dir, logDir) { emit(interval(dir, logDir, ["24"]), "24"); },
  r25(dir, logDir, pgTol) { emit(interval(dir, logDir, ["25"], pgTol), "25"); },
  r26(dir, logDir) { emit(interval(dir, logDir, ["26"]), "26"); },
  r28(dir, logDir, pgTol) { emit(interval(dir, logDir, ["28"], pgTol), "28"); },
  // #30 — read 에 #24 · #25 · #26 · #28 같은 판정
  r30(dir, logDir, pgTol) {
    const res = interval(dir, logDir, ["24", "25", "26", "28"], pgTol);
    const bad = [], note = [];
    for (const k of ["24", "25", "26", "28"]) {
      if (res[k].bad.length) bad.push("[#" + k + "] " + res[k].bad.join(", "));
      note.push("[#" + k + "] " + res[k].note.join(" / "));
    }
    bad.length ? out(false, bad.join(" ") + " | " + note.join(" ")) : out(true, note.join(" "));
  },
  // #27 — runs[2].started_at ≤ min(voted_at) + tol + pgTol (voted_at 은 postgres 시계 — 게이트 2)
  r27(dir, minMs, tol0, pgTol) {
    const tol = num(tol0) + (num(pgTol) || 0);
    const runs = runsOf(man(dir));
    const bad = [];
    need3(runs, bad);
    const mv = num(minMs);
    if (!Number.isFinite(mv)) bad.push("min(voted_at) 조회 결과가 숫자가 아님: " + J(minMs));
    if (bad.length) return out(false, bad.join(", "));
    const S = toMs(runs[2].started_at);
    const d = S - mv;
    const tn = tol0 + "ms + 시계 허용 " + (num(pgTol) || 0) + "ms = " + tol + "ms";
    d <= tol ? out(true, "runs[2].started_at " + runs[2].started_at + " − min(voted_at) " + iso(mv) + " = " + d + "ms (≤ " + tn + ")")
      : out(false, "runs[2].started_at " + runs[2].started_at + " 이 min(voted_at) " + iso(mv) + " 보다 " + d + "ms 늦다 (허용 " + tn + ")");
  },
  // #29 — lock_wait = 다시 센 값 · samples ≤ ⌈구간 초⌉ + 1
  r29(dir, ...lwFiles) {
    const runs = runsOf(man(dir));
    const bad = [], note = [];
    need3(runs, bad);
    (runs || []).forEach((r, i) => {
      let lw = null;
      try { lw = JSON.parse(fs.readFileSync(lwFiles[i], "utf8")); } catch (e) { bad.push(RUNS[i] + " 다시 센 lock_wait 없음"); return; }
      if (!lwEq(r.lock_wait, lw)) bad.push("runs[" + i + "].lock_wait=" + J(r.lock_wait) + " ≠ 다시 센 값 " + J(lw));
      const secs = (toMs(r.ended_at) - toMs(r.started_at)) / 1000;
      const cap = Math.ceil(secs) + 1;
      if (!(num(lw.samples) <= cap)) bad.push(RUNS[i] + " samples " + lw.samples + " > ⌈" + secs.toFixed(3) + "⌉ + 1 = " + cap);
      note.push(RUNS[i] + " " + J(lw) + " · 구간 " + secs.toFixed(3) + "s");
    });
    bad.length ? out(false, bad.join(", ") + " | " + note.join(" / ")) : out(true, note.join(" / "));
  },
  // #31 — 랭킹 dropped 0 · |ranking.count − rate × duration| ≤ 1
  r31(dir) {
    const runs = runsOf(man(dir));
    const bad = [], note = [];
    need3(runs, bad);
    (runs || []).forEach((r, i) => {
      if (r.ranking_dropped_iterations !== 0) bad.push("runs[" + i + "].ranking_dropped_iterations=" + J(r.ranking_dropped_iterations));
      const s = sumOf(dir, i) || {};
      const c = obj(s.config) || {};
      const want = num(c.ranking_rate) * durationMs(c.duration) / 1000;
      const got = num((obj(s.ranking) || {}).count);
      if (!(Math.abs(got - want) <= 1)) bad.push(RUNS[i] + " ranking.count " + J(got) + " vs config.ranking_rate " + J(c.ranking_rate) + " × " + J(c.duration) + " = " + want);
      note.push(RUNS[i] + " ranking.count " + got + " (기대 " + want + ") · ranking dropped " + J(r.ranking_dropped_iterations));
    });
    bad.length ? out(false, bad.join(", ") + " | " + note.join(" / ")) : out(true, note.join(" / "));
  },
  // #32 — params.mixed · 회차 요약 config 의 랭킹 구성
  r32(dir, rate, pre, max) {
    const m = man(dir);
    const p = obj(m.params) || {};
    const bad = [];
    const want = { ranking_rate: num(rate), ranking_pre_vus: num(pre), ranking_max_vus: num(max) };
    const check = (label, x) => {
      if (!obj(x)) { bad.push(label + "=" + J(x)); return; }
      for (const k of Object.keys(want)) if (!(Number.isFinite(want[k]) && x[k] === want[k])) bad.push(label + "." + k + "=" + J(x[k]) + " (기대 " + want[k] + ")");
      if (Object.prototype.hasOwnProperty.call(x, "ranking_vus")) bad.push(label + " 에 ranking_vus 키 (" + J(x.ranking_vus) + ")");
    };
    check("params.mixed", p.mixed);
    RUNS.forEach((r, i) => { const s = sumOf(dir, i); check(r + " 요약 config", s && s.config); });
    const url = obj(p.mixed) ? p.mixed.ranking_url : undefined;
    if (!(typeof url === "string" && url.endsWith("limit=5"))) bad.push("params.mixed.ranking_url=" + J(url));
    if (p.vus !== null) bad.push("params.vus=" + J(p.vus) + " (기대 null)");
    bad.length ? out(false, bad.join(", ")) : out(true, "params.mixed · run1~3 config ranking_rate " + rate + " · pre " + pre + " · max " + max + " · ranking_vus 키 없음 · ranking_url " + url + " · params.vus null");
  },
  // warmups — 워밍업(측정 아닌) k6 run 호출의 base 이름을 줄마다, 호출마다 <base>.epairs (-e 값 · 한 줄에 하나) 를 쓴다
  warmups(logDir) {
    const calls = shimCalls(logDir).filter((c) => !c.measure);
    for (const c of calls) fs.writeFileSync(path.join(logDir, c.base + ".epairs"), c.pairs.join("\n") + (c.pairs.length ? "\n" : ""));
    process.stdout.write(calls.map((c) => c.base + "\t" + path.basename(c.script)).join("\n"));
  },
  // #33 — 혼합 워밍업 3개: mixed_1561.js · RANKING_ONLY=1 · DURATION=<warm> · 실효 rate = params.mixed.ranking_rate · ranking.js 0
  r33(dir, logDir, warm) {
    const m = man(dir);
    const x = obj((obj(m.params) || {}).mixed) || {};
    const calls = shimCalls(logDir);
    const w = calls.filter((c) => !c.measure);
    const bad = [], note = [];
    if (w.length !== 3) bad.push("워밍업 k6 run " + w.length + "개 (기대 3)");
    const rj = calls.filter((c) => /ranking\.js$/.test(c.script)).length;
    if (rj !== 0) bad.push("ranking.js 호출 " + rj + "개");
    w.forEach((c, i) => {
      const toks = c.pairs.concat(c.env);
      const t = "워밍업 " + (i + 1);
      if (!/mixed_1561\.js$/.test(c.script)) bad.push(t + " 스크립트 " + J(c.script));
      if (!toks.includes("RANKING_ONLY=1")) bad.push(t + " RANKING_ONLY=1 없음");
      if (!toks.includes("DURATION=" + warm)) bad.push(t + " DURATION=" + warm + " 없음 (" + J(toks.filter((p) => p.startsWith("DURATION="))) + ")");
      let eff = "";
      try { eff = fs.readFileSync(path.join(logDir, c.base + ".eff"), "utf8").trim(); } catch (e) { eff = "-"; }
      const [rate, cnt] = eff.split(/\s+/);
      if (!(num(rate) === num(x.ranking_rate))) bad.push(t + " 실효 ranking.rate " + J(rate) + " ≠ params.mixed.ranking_rate " + J(x.ranking_rate) + " (inspect 시나리오 " + J(cnt) + "개)");
      note.push(t + " " + path.basename(c.script) + " -e " + c.pairs.join(" ") + " · 실효 rate " + rate);
    });
    bad.length ? out(false, bad.join(", ") + " | " + note.join(" / ")) : out(true, note.join(" / ") + " · ranking.js 0");
  },
  // #34 — 회차 시작 1561 = 200000
  r34(dir) {
    const runs = runsOf(man(dir));
    const bad = [];
    need3(runs, bad);
    (runs || []).forEach((r, i) => { if (num(r.votes_1561_start) !== 200000) bad.push("runs[" + i + "].votes_1561_start=" + J(r.votes_1561_start)); });
    bad.length ? out(false, bad.join(", ")) : out(true, "runs 3개 votes_1561_start 200000");
  },
  // #35 — 시나리오별 dropped 키 정수 0
  r35(dir) {
    const runs = runsOf(man(dir));
    const bad = [], note = [];
    need3(runs, bad);
    (runs || []).forEach((r, i) => {
      for (const k of ["vote_dropped_iterations", "ranking_dropped_iterations"]) if (r[k] !== 0) bad.push("runs[" + i + "]." + k + "=" + J(r[k]));
      note.push("run" + (i + 1) + " " + J(r.vote_dropped_iterations) + "/" + J(r.ranking_dropped_iterations));
    });
    bad.length ? out(false, bad.join(", ")) : out(true, "vote/ranking dropped " + note.join(" · "));
  },
  // #36 — 회차마다 ranking_dropped_iterations > 0
  r36(dir) {
    const runs = runsOf(man(dir));
    const bad = [], note = [];
    need3(runs, bad);
    (runs || []).forEach((r, i) => {
      const d = r.ranking_dropped_iterations;
      if (!(Number.isInteger(d) && d > 0)) bad.push("runs[" + i + "].ranking_dropped_iterations=" + J(d));
      note.push("run" + (i + 1) + " ranking dropped " + J(d));
    });
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" · "));
  },
  // #37 — vote_dropped 0 · 합계 = vote + ranking
  r37(dir) {
    const runs = runsOf(man(dir));
    const bad = [], note = [];
    need3(runs, bad);
    (runs || []).forEach((r, i) => {
      const v = r.vote_dropped_iterations, k = r.ranking_dropped_iterations, d = r.dropped_iterations;
      if (v !== 0) bad.push("runs[" + i + "].vote_dropped_iterations=" + J(v));
      if (!(Number.isInteger(v) && Number.isInteger(k) && Number.isInteger(d) && d === v + k)) bad.push("runs[" + i + "].dropped_iterations=" + J(d) + " ≠ vote " + J(v) + " + ranking " + J(k));
      note.push("run" + (i + 1) + " " + J(d) + " = " + J(v) + " + " + J(k));
    });
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" · "));
  },
  // #38 — 랭킹 dropped > 0 (전제 — 게이트 2) · 실패율 0 · k6_exit 0 인 세 회차는 valid true
  r38(dir) {
    const runs = runsOf(man(dir));
    const bad = [], pre = [], note = [];
    need3(runs, bad);
    (runs || []).forEach((r, i) => {
      const kd = r.ranking_dropped_iterations;
      if (!(Number.isInteger(kd) && kd > 0)) pre.push("runs[" + i + "].ranking_dropped_iterations=" + J(kd) + " (랭킹 dropped > 0 이 아니다)");
      else if (num(r.vote_failed_rate) !== 0 || num(r.ranking_failed_rate) !== 0 || num(r.k6_exit) !== 0) pre.push("runs[" + i + "] 실패율 " + J(r.vote_failed_rate) + "/" + J(r.ranking_failed_rate) + " · k6_exit " + J(r.k6_exit));
      else if (r.valid !== true) bad.push("runs[" + i + "].valid=" + J(r.valid));
      note.push("run" + (i + 1) + " valid " + J(r.valid) + " · ranking dropped " + J(r.ranking_dropped_iterations));
    });
    if (bad.length && !runs) return out(false, bad.join(", "));
    if (pre.length) return out(false, "판정 불가 — 전제(랭킹 dropped > 0 · 실패율 0 · k6_exit 0)가 아닌 회차: " + pre.join(", "));
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" · "));
  },
  // #39 — read 워밍업: ranking.js · VUS=<vus>
  r39(logDir, vus) {
    const w = shimCalls(logDir).filter((c) => !c.measure);
    const bad = [], note = [];
    if (w.length < 1) bad.push("워밍업 k6 run 0개");
    w.forEach((c, i) => {
      const toks = c.pairs.concat(c.env);
      if (!/ranking\.js$/.test(c.script)) bad.push("워밍업 " + (i + 1) + " 스크립트 " + J(c.script));
      if (!toks.includes("VUS=" + vus)) bad.push("워밍업 " + (i + 1) + " VUS=" + vus + " 없음 (" + J(toks.filter((p) => p.startsWith("VUS="))) + ")");
      note.push("워밍업 " + (i + 1) + " " + path.basename(c.script) + " -e " + c.pairs.join(" "));
    });
    bad.length ? out(false, bad.join(", ") + " | " + note.join(" / ")) : out(true, note.join(" / "));
  },
  // #49 — completed · 세 회차 k6_exit ≠ 0 · valid false
  r49(dir) {
    const m = man(dir);
    const runs = runsOf(m);
    const bad = [], note = [];
    if (m.status !== "completed") bad.push("status=" + J(m.status));
    need3(runs, bad);
    (runs || []).forEach((r, i) => {
      if (!(Number.isFinite(num(r.k6_exit)) && num(r.k6_exit) !== 0)) bad.push("runs[" + i + "].k6_exit=" + J(r.k6_exit));
      if (r.valid !== false) bad.push("runs[" + i + "].valid=" + J(r.valid));
      note.push("run" + (i + 1) + " k6_exit " + J(r.k6_exit) + " · valid " + J(r.valid));
    });
    bad.length ? out(false, bad.join(", ")) : out(true, "status completed · " + note.join(" · "));
  },
  // calls — shim 로그 요약 (진단 출력)
  calls(logDir) {
    process.stdout.write(shimCalls(logDir).map((c) => (c.measure ? "측정 run" + c.run : "워밍업") + " " + path.basename(c.script) + " L=" + iso(c.L) + " L′−L=" + (c.L2 - c.L) + "ms E−L′=" + (c.E - c.L2) + "ms rc=" + c.rc).join("\n"));
  },
  // inspect_ranking — k6 inspect 출력에서 ranking "rate pre max 시나리오수" (못 읽으면 "- - - -")
  inspect_ranking(file) {
    const s = fs.readFileSync(file, "utf8");
    const i = s.indexOf("{");
    try {
      const sc = JSON.parse(i < 0 ? s : s.slice(i)).scenarios || {};
      const v = sc.ranking || {};
      process.stdout.write([v.rate ?? "-", v.preAllocatedVUs ?? "-", v.maxVUs ?? "-", Object.keys(sc).length].join(" "));
    } catch (e) { process.stdout.write("- - - -"); }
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

# jsj <판정> [인자...] — 판정기 실행 (저장소 루트 기준). 출력 "ok|ng<TAB>…"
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
for cmd in curl git k6 node timeout; do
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
REAL_K6="$(command -v k6)"
case "$REAL_K6" in
  /*) ;;
  *) echo "[전제] 실제 k6 의 절대 경로를 찾지 못했습니다 (command -v k6 = '$REAL_K6')" >&2; exit 2 ;;
esac

# k6 inspect -e SMOKE=1 — #32 의 기대 랭킹 구성 (rate · pre · max)
(cd "$ROOT_DIR" && env "${UNSET_ARGS[@]}" MSYS_NO_PATHCONV=1 k6 inspect -e SMOKE=1 "$MIXED_JS") >"$WORK_DIR/inspect_smoke.out" 2>&1 || true
read -r RS_RATE RS_PRE RS_MAX _RS_N <<<"$(jsj inspect_ranking "$(native_path "$WORK_DIR/inspect_smoke.out")")"

# ──────────────────────────────────────────────
# ② 시작 상태 · 정리 무장 · shim
# ──────────────────────────────────────────────
HEAD0="$(git -C "$ROOT_DIR" rev-parse HEAD | tr -d '\r')"
OUT_ARMED=1          # 전제에서 출력 경로가 없음을 확인했다 — 이후 생기면 trap 이 지운다
ENV_RESTORE_ARMED=1  # 여기부터 컨테이너를 바꿀 수 있다 — trap 이 끝에서 기본 구성으로 되돌린다
DELAY_A_DIR="$WORK_DIR/shim_a/bin"
DELAY_R_DIR="$WORK_DIR/shim_r/bin"
FAIL_DIR="$WORK_DIR/shim_c/bin"
LOG_A="$WORK_DIR/log_a"
LOG_R="$WORK_DIR/log_r"
LOG_C="$WORK_DIR/log_c"
make_shim "$DELAY_A_DIR" delay "$LOG_A"
make_shim "$DELAY_R_DIR" delay "$LOG_R"
make_shim "$FAIL_DIR" fail "$LOG_C"
SHIM_CHECK="$(PATH="$DELAY_A_DIR:$PATH" k6 version 2>&1 | head -n 1 | tr -d '\r' || true)"
# 두 시계 차 (postgres − 호스트, 진단용 — 계획 Q9)
#   CLOCK_SAMPLES 번 재어 왕복이 가장 짧은 표본 — 시계 차 = postgres − 왕복 중간, 불확도 = ⌈왕복 ÷ 2⌉, PG_TOL_MS = |시계 차| + 불확도 (게이트 2)
CLOCK_SAMPLES=5
BEST_RTT=""
CLOCK_OFF=""
for _ in $(seq 1 "$CLOCK_SAMPLES"); do
  T0="$(now_ms)"
  PG_MS="$(psql_q postgres "SELECT (EXTRACT(EPOCH FROM clock_timestamp()) * 1000)::bigint")"
  T1="$(now_ms)"
  [[ "$PG_MS" =~ ^[0-9]+$ ]] || continue
  RTT=$((T1 - T0))
  if [ -z "$BEST_RTT" ] || [ "$RTT" -lt "$BEST_RTT" ]; then
    BEST_RTT="$RTT"
    CLOCK_OFF=$(( PG_MS - (T0 + T1) / 2 ))
  fi
done
if [ -z "$BEST_RTT" ]; then
  echo "[전제] postgres 시계를 읽지 못했습니다 (마지막 조회=$PG_MS) — 시계 허용 폭을 정할 수 없다" >&2
  exit 2
fi
CLOCK_UNC=$(( (BEST_RTT + 1) / 2 ))
PG_TOL_MS=$(( ${CLOCK_OFF#-} + CLOCK_UNC ))
CLOCK_NOTE="postgres − 호스트 ≈ ${CLOCK_OFF}ms (±${CLOCK_UNC}ms, 표본 ${CLOCK_SAMPLES}개 중 왕복 ${BEST_RTT}ms) → 허용 폭 PG_TOL_MS=${PG_TOL_MS}ms (wait_events · voted_at 비교에만)"
echo "[준비] 검사 시작 $(date -u +%Y-%m-%dT%H:%M:%SZ) · HEAD=$HEAD0 · 실제 k6 $REAL_K6 ($(k6 version 2>&1 | head -n 1 | tr -d '\r'))"
echo "[준비] shim k6 version → '$SHIM_CHECK' · SMOKE=1 랭킹 rate=$RS_RATE pre=$RS_PRE max=$RS_MAX · 시계 차 $CLOCK_NOTE"
case "$SHIM_CHECK" in
  *v2.*) ;;
  *) echo "[전제] PATH shim 이 실제 k6 로 넘기지 못합니다 (k6 version → '$SHIM_CHECK')" >&2; exit 2 ;;
esac

# ──────────────────────────────────────────────
# ③ smoke A — 지연 shim · env 없음 (#24–#29, #31–#35)
# ──────────────────────────────────────────────
echo "[실행] smoke A ($MIX_ID --base E0 --test mixed --smoke · 지연 shim ${SHIM_DELAY}초) — 약 4–5분"
run_exp smokeA "$RUN_TIMEOUT" "PATH=$DELAY_A_DIR:$PATH" -- "$MIX_ID" --base E0 --test mixed --smoke
A="$(smoke_dir smokeA "$MIX_ID")"
A_NOTE="$(smoke_note smokeA "$MIX_ID")"
# 직후 kbo_db (다음 실행 전) — #27
MIN27="$(psql_q "$MEASURE_DB" "SELECT (EXTRACT(EPOCH FROM MIN(voted_at)) * 1000)::bigint FROM votes WHERE game_id = 1561 AND user_id > 200000")"
# #29 재집계 — lib.sh lock_wait_summary 로 그 회차 wait_events.csv 를 다시 센다
LW_ARGS=()
for n in 1 2 3; do
  : >"$WORK_DIR/lw$n.json"
  if [ -n "$A" ] && [ -f "$ROOT_DIR/$A/run$n/wait_events.csv" ]; then
    lock_wait_summary "$ROOT_DIR/$A/run$n/wait_events.csv" >"$WORK_DIR/lw$n.json" 2>"$WORK_DIR/lw$n.err" || true
  fi
  LW_ARGS+=("$(native_path "$WORK_DIR/lw$n.json")")
done
echo "[실행] smoke A $(script_note smokeA | cut -c1-120) · 대상=${A:-없음} · min(voted_at)=$MIN27"
jsj calls "$(native_path "$LOG_A")" | sed 's/^/[shim A]   /'
echo

# #33 — 워밍업 호출마다 실제 k6 inspect 를 같은 -e 인자 · 기록된 env 로 다시 돌려 실효 ranking.rate 를 <base>.eff 에 남긴다
while IFS=$'\t' read -r wb wscript; do
  [ -n "$wb" ] || continue
  if [ "$wscript" != "mixed_1561.js" ]; then
    echo "- - - -" >"$LOG_A/$wb.eff"
    continue
  fi
  E_ARGS=()
  while IFS= read -r pair || [ -n "$pair" ]; do
    if [ -n "$pair" ]; then E_ARGS+=(-e "$pair"); fi
  done <"$LOG_A/$wb.epairs"
  ENV_PAIRS=()
  while IFS= read -r pair || [ -n "$pair" ]; do
    if [ -n "$pair" ]; then ENV_PAIRS+=("$pair"); fi
  done <"$LOG_A/$wb.env"
  (cd "$ROOT_DIR" && env "${UNSET_ARGS[@]}" ${ENV_PAIRS[@]+"${ENV_PAIRS[@]}"} MSYS_NO_PATHCONV=1 "$REAL_K6" inspect \
      ${E_ARGS[@]+"${E_ARGS[@]}"} "$MIXED_JS") >"$WORK_DIR/warm_$wb.out" 2>&1 || true
  read -r e_rate _e_pre _e_max e_n <<<"$(jsj inspect_ranking "$(native_path "$WORK_DIR/warm_$wb.out")")"
  echo "$e_rate $e_n" >"$LOG_A/$wb.eff"
done <<<"$(jsj warmups "$(native_path "$LOG_A")")"
LOG_A_N="$(native_path "$LOG_A")"

dir_row 24 "회차 시작 시각은 k6 초기화 뒤" \
  "smoke A(지연 shim) 회차 i 의 runs[i].started_at ≥ 그 회차 측정 k6 의 실제 시작 L′ᵢ (세 회차)" \
  "$A" "$A_NOTE" r24 "$A" "$LOG_A_N"

dir_row 25 "샘플 첫 행은 부하 시작 이후" \
  "run i 의 wait_events.csv · docker_stats.csv 첫 데이터 행 ts ≥ runs[i].started_at 이고 ≥ L′ᵢ (wait_events.csv 만 postgres 시계 허용 ${PG_TOL_MS}ms, docker_stats.csv 엄격)" \
  "$A" "$A_NOTE" r25 "$A" "$LOG_A_N" "$PG_TOL_MS"

dir_row 26 "뺀 시간을 남긴다" \
  "runs[i].excluded_start_s 숫자 ≥ $EXCL_MIN_S · |값 − (started_at − Lᵢ)| ≤ ${EXCL_TOL_S}s (Lᵢ = shim 이 k6 run 호출을 받은 시각)" \
  "$A" "$A_NOTE" r26 "$A" "$LOG_A_N"

dir_row 27 "실제 부하 시작을 잘라내지 않는다" \
  "smoke A 직후 $MEASURE_DB 1561 · user_id > 200000 의 min(voted_at)(회차 3) — runs[2].started_at ≤ min + ${VOTE_LAG_TOL_MS}ms + 시계 허용 ${PG_TOL_MS}ms" \
  "$A" "$A_NOTE" r27 "$A" "$MIN27" "$VOTE_LAG_TOL_MS" "$PG_TOL_MS"

dir_row 28 "회차 끝 = k6 부하 끝" \
  "$END_DIFF_MIN_MS ≤ (ended_at − started_at) − test_run_duration_ms ≤ $END_DIFF_MAX_MS ms · ended_at ≤ Eᵢ(실제 k6 종료) + $END_AFTER_K6_MS ms · 두 CSV 마지막 행 ts ≤ ended_at (wait_events.csv 만 시계 허용 ${PG_TOL_MS}ms) · excluded_end_s 숫자 ≥ 0" \
  "$A" "$A_NOTE" r28 "$A" "$LOG_A_N" "$PG_TOL_MS"

dir_row 29 "lock_wait 는 집계 구간 파일 그대로" \
  "runs[i].lock_wait = lock_wait_summary(run i wait_events.csv) · samples ≤ ⌈(ended_at − started_at) 초⌉ + 1" \
  "$A" "$A_NOTE" r29 "$A" "${LW_ARGS[@]}"

dir_row 31 "랭킹이 고정 도착률로 돈다" \
  "회차마다 runs[].ranking_dropped_iterations 0 · |요약 ranking.count − config.ranking_rate × config.duration(초)| ≤ 1" \
  "$A" "$A_NOTE" r31 "$A"

dir_row 32 "요약 · params.mixed 에 랭킹 구성" \
  "params.mixed · run1~3 요약 config: ranking_rate $RS_RATE · ranking_pre_vus $RS_PRE · ranking_max_vus $RS_MAX (k6 inspect -e SMOKE=1) · ranking_vus 키 없음 · ranking_url 끝 'limit=5' · params.vus null" \
  "$A" "$A_NOTE" r32 "$A" "$RS_RATE" "$RS_PRE" "$RS_MAX"

dir_row 33 "혼합 워밍업은 같은 도착률로 랭킹만" \
  "smoke A shim 로그: SUMMARY_PATH 없는 k6 run 3개 — 모두 mixed_1561.js · RANKING_ONLY=1 · DURATION=$SMOKE_WARMUP_DEFAULT · 같은 -e · env 로 k6 inspect 한 ranking.rate = params.mixed.ranking_rate · ranking.js 호출 0" \
  "$A" "$A_NOTE" r33 "$A" "$LOG_A_N" "$SMOKE_WARMUP_DEFAULT"

dir_row 34 "워밍업은 투표하지 않는다" \
  "smoke A runs[].votes_1561_start 세 회차 200000" \
  "$A" "$A_NOTE" r34 "$A"

# 행 #35: dropped 0 이면 경고 없음 (#36 의 짝)
WARN35R="$(err_lines smokeA '경고' 'ranking_dropped_iterations')"
# 투표 dropped 경고 = #37 과 같은 식 (게이트 2) — '경고' + 'dropped_iterations' 가 든 줄 중 'ranking_dropped_iterations' 가 없는 줄
WARN35V="$(vote_drop_warn_lines smokeA)"
if [ -z "$A" ]; then
  fail 35 "dropped 0 이면 경고 없음" "smoke A exit 0 · 경고 줄 0 · runs[] 두 키 0" "$A_NOTE"
else
  RES35="$(jsj r35 "$A")"
  if [ "${RES35%%$'\t'*}" = "ok" ] && [ -z "$WARN35R" ] && [ -z "$WARN35V" ]; then
    pass 35 "${RES35#*$'\t'} · stderr '경고' + ranking_dropped_iterations 줄 0 · 투표 dropped 경고 줄 0"
  else
    fail 35 "dropped 0 이면 경고 없음" \
      "smoke A stderr '경고' + 'ranking_dropped_iterations' 줄 0 · 투표 dropped 경고 줄('경고' + 'dropped_iterations', 'ranking_dropped_iterations' 없음) 0 · runs[] vote_dropped_iterations · ranking_dropped_iterations 정수 0" \
      "runs: ${RES35#*$'\t'} · 랭킹 경고 $(count_lines "$WARN35R")줄 · 투표 경고 $(count_lines "$WARN35V")줄 '$(printf '%s\n%s' "$WARN35R" "$WARN35V" | sed '/^$/d' | head -n 1 | cut -c1-160)'"
  fi
fi

# ──────────────────────────────────────────────
# ④ smoke B — 랭킹 dropped 유도 (#36–#38)
# ──────────────────────────────────────────────
echo "[실행] smoke B ($DROP_ID --base E0 --test mixed --smoke · ${DROP_ENV[*]}) — 약 4분"
run_exp smokeB "$RUN_TIMEOUT" "${DROP_ENV[@]}" -- "$DROP_ID" --base E0 --test mixed --smoke
B="$(smoke_dir smokeB "$DROP_ID")"
B_NOTE="$(smoke_note smokeB "$DROP_ID")"
echo "[실행] smoke B $(script_note smokeB | cut -c1-120) · 대상=${B:-없음}"

# 행 #36: 랭킹 dropped 는 회차마다 경고한다
WARN36="$(err_lines smokeB '경고' 'ranking_dropped_iterations')"
BAD36=()
for n in 1 2 3; do
  c="$(printf '%s\n' "$WARN36" | grep -cE "회차 $n([^0-9]|$)" || true)"
  [ "$c" = "1" ] || BAD36+=("회차 $n 줄 ${c}개")
done
if [ -z "$B" ]; then
  fail 36 "랭킹 dropped 는 회차마다 경고한다" "smoke B exit 0 · runs[].ranking_dropped_iterations > 0 · 회차마다 경고 줄" "$B_NOTE"
else
  RES36="$(jsj r36 "$B")"
  if [ "${RES36%%$'\t'*}" = "ok" ] && [ "${#BAD36[@]}" = "0" ]; then
    pass 36 "${RES36#*$'\t'} · stderr '경고' + 'ranking_dropped_iterations' 줄 — 회차 1 · 2 · 3 각 1개"
  else
    fail 36 "랭킹 dropped 는 회차마다 경고한다" \
      "smoke B(${DROP_ENV[*]}) runs[] 회차마다 ranking_dropped_iterations > 0 · stderr '경고' · 'ranking_dropped_iterations' · '회차 n' 이 든 줄이 n = 1 · 2 · 3 마다 1개" \
      "runs: ${RES36#*$'\t'} · 경고 줄 $(count_lines "$WARN36")개 · ${BAD36[*]:-회차 번호는 맞음}"
  fi
fi

# 행 #37: 랭킹 dropped 를 투표 몫으로 세지 않는다
VWARN37="$(vote_drop_warn_lines smokeB)"
if [ -z "$B" ]; then
  fail 37 "랭킹 dropped 를 투표 몫으로 세지 않는다" "smoke B exit 0 · vote_dropped_iterations 0 · 투표 dropped 경고 0 · 합계 = vote + ranking" "$B_NOTE"
else
  RES37="$(jsj r37 "$B")"
  if [ "${RES37%%$'\t'*}" = "ok" ] && [ -z "$VWARN37" ]; then
    pass 37 "${RES37#*$'\t'} · 투표 dropped 경고 줄 0"
  else
    fail 37 "랭킹 dropped 를 투표 몫으로 세지 않는다" \
      "smoke B runs[] vote_dropped_iterations 0 · dropped_iterations = vote_dropped_iterations + ranking_dropped_iterations · stderr 투표 dropped 경고 줄('경고' + 'dropped_iterations', 'ranking_dropped_iterations' 없음) 0" \
      "runs: ${RES37#*$'\t'} · 투표 dropped 경고 $(count_lines "$VWARN37")줄 '$(printf '%s' "$VWARN37" | head -n 1 | cut -c1-160)'"
  fi
fi

dir_row 38 "랭킹 dropped 는 유효 판정에 넣지 않는다" \
  "smoke B 세 회차 — 전제: runs[].ranking_dropped_iterations > 0 · vote_failed_rate · ranking_failed_rate 0 · k6_exit 0 (아니면 판정 불가) — 모두 runs[].valid true" \
  "$B" "$B_NOTE" r38 "$B"

# ──────────────────────────────────────────────
# ⑤ smoke C — 측정 k6 조기 종료 (#49)
# ──────────────────────────────────────────────
echo "[실행] smoke C ($FAIL_ID --base E0 --test mixed --smoke · 측정 회차 k6 run 즉시 exit 1) — 약 3분"
run_exp smokeC "$RUN_TIMEOUT" "PATH=$FAIL_DIR:$PATH" -- "$FAIL_ID" --base E0 --test mixed --smoke
C="$(smoke_dir smokeC "$FAIL_ID")"
C_NOTE="$(smoke_note smokeC "$FAIL_ID")"
LOCK49="$([ -e "$LOCK_FILE" ] && echo 있음 || echo 없음)"
echo "[실행] smoke C $(script_note smokeC | cut -c1-120) · 대상=${C:-없음} · 끝난 뒤 lock $LOCK49"
jsj calls "$(native_path "$LOG_C")" | sed 's/^/[shim C]   /'
echo

# 행 #49: k6 가 일시정지 상태에 오지 못하고 끝나도 멈추지 않는다
INV49="$(err_lines smokeC '무효 회차')"
if [ -z "$C" ]; then
  fail 49 "k6 가 일시정지 상태에 오지 못하고 끝나도 멈추지 않는다" \
    "smoke C exit 0 (${RUN_TIMEOUT}초 안 — 124 아님) · completed · 세 회차 k6_exit ≠ 0 · valid false · '무효 회차' 경고 · lock 해제" \
    "$C_NOTE · lock $LOCK49"
else
  RES49="$(jsj r49 "$C")"
  if [ "${RES49%%$'\t'*}" = "ok" ] && [ -n "$INV49" ] && [ "$LOCK49" = "없음" ]; then
    pass 49 "smoke C exit 0 · ${RES49#*$'\t'} · '$(printf '%s' "$INV49" | head -n 1 | cut -c1-120)' · lock 없음"
  else
    fail 49 "k6 가 일시정지 상태에 오지 못하고 끝나도 멈추지 않는다" \
      "smoke C exit 0 · manifest completed · 세 회차 k6_exit ≠ 0 · valid false · stderr '무효 회차' · 끝난 뒤 lock 없음" \
      "manifest: ${RES49#*$'\t'} · '무효 회차' 줄 $(count_lines "$INV49")개 · lock $LOCK49"
  fi
fi

# ──────────────────────────────────────────────
# ⑥ read — 지연 shim (#30 · #39)
# ──────────────────────────────────────────────
echo "[실행] read smoke ($READ_ID --base E0 --smoke · 지연 shim ${SHIM_DELAY}초)"
run_exp read "$RUN_TIMEOUT" "PATH=$DELAY_R_DIR:$PATH" -- "$READ_ID" --base E0 --smoke
RD="$(smoke_dir read "$READ_ID")"
RD_NOTE="$(smoke_note read "$READ_ID")"
echo "[실행] read smoke $(script_note read | cut -c1-120) · 대상=${RD:-없음}"
jsj calls "$(native_path "$LOG_R")" | sed 's/^/[shim R]   /'
echo
LOG_R_N="$(native_path "$LOG_R")"

dir_row 30 "read 에도 같은 구간 규칙" \
  "read smoke(지연 shim) 에 #24 · #25 · #26 · #28 과 같은 판정 (wait_events.csv 만 시계 허용 ${PG_TOL_MS}ms)" \
  "$RD" "$RD_NOTE" r30 "$RD" "$LOG_R_N" "$PG_TOL_MS"

dir_row 39 "read 워밍업은 ranking.js 그대로" \
  "read shim 로그의 워밍업 k6 run(SUMMARY_PATH 없음) ≥ 1개 · 모두 ranking.js · VUS=$READ_SMOKE_VUS" \
  "$RD" "$RD_NOTE" r39 "$LOG_R_N" "$READ_SMOKE_VUS"

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "FIX-MIXED-READRATE run: 전 행 통과 (#24–#39, #49)"
  exit 0
fi
echo "FIX-MIXED-READRATE run: 실패 행 ${FAILED_ROWS[*]}"
exit 1
