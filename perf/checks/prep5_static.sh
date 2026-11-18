#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-5 인수 검사 — 파일 · git · k6 inspect · lib.sh 함수 정적 확인 (명세표 행 #1–#25, #53, #55–#57 정적 부분, #58, 위치 PS)
#
# 사용법:  bash perf/checks/prep5_static.sh
# 전제:    git 저장소 안에서 실행한다. START_COMMIT · END_COMMIT 이 저장소에 있다. perf/README.md 가 있다.
#          k6 · node 가 있다 (k6 inspect 출력 · JSON 판정을 node 로 한다). 컨테이너는 쓰지 않는다.
# 환경변수 (기본값):
#   START_COMMIT=0dc2d4e                  PREP-5 시작 커밋 (행 #23 의 비교 기준)
#   END_COMMIT=4cfb028                    PREP-5 수용 커밋 (행 #23 의 비교 끝 — E7-CODE 기존테스트변경 #63: 이후 이슈의 정당한 변경
#                                         (E7-CODE 의 server/src · perf/docker-compose.perf.yml)으로 HEAD 비교가 깨짐, 그 이슈의 수용 커밋으로 고정)
#   README_PATH=<저장소>/perf/README.md   행 #24 · #25 가 읽는 문서
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 행:   k6 구성   #1 기본 구성 · #2 __ENV · #3 SMOKE=1 · #4 부하 유저 구간 시작 거부 · #5 회차 투표 상한 초과 거부 ·
#                 #6 부하 · 측정 유저 구간 겹침 거부 · #7 상한 이하 · 기본 구성은 거부하지 않음 ·
#                 #53 부하 · 측정 유저 구간 끝이 300,000 을 넘으면 거부
#       k6 코드   #58 부하 구간 밖이라 버린 투표 반복을 센다 (정적)
#       lib.sh    #8 k6_rate_of 지정 지표 · #9 값 없음 · #10 Lock 집계 · #11 Lock 아닌 대기 제외 · #12 헤더만 ·
#                 #13 foreign_containers 거름 · #14 kbo-* 만 · #15 card_state 커밋 안 된 카드 · #16 clean 카드 ·
#                 #17 앱 시작 뒤 refresh_nginx
#       run_exp   #18 nginx 재시작은 refresh_nginx 하나 · #19 실패율 비교는 within_fail_rate 한 곳 ·
#                 #55 dropped 는 경고만 (valid 판정식에 없음, 정적 부분) · #56 1561 등식 일치 키 · 불일치 경고 (정적 부분) ·
#                 #57 본 측정 카드 항목 checked=true · sha256 (정적만 — 한계)
#       git       #20 LF 체크아웃 속성 · #21 index CRLF 없음 · #22 mixed_1561.js 원격 import · 절대 경로 없음 ·
#                 #23 1학기 자산 · 측정 대상 코드 · 읽기 k6 · 시드 · 템플릿 · E0 기준 불변
#       README    #24 §1 혼합 사용법 · 기본값 · 키 · #25 §2 PREP-5 행
#       (#55 · #56 의 smoke A 부분은 prep5_run.sh 에 있다)
#
# ── mixed_1561.js 계약 (이 검사와 prep5_run.sh 가 쓰는 이름 — GREEN 은 이 이름을 그대로 쓴다) ──
#   시나리오 이름: vote (투표, constant-arrival-rate) · ranking (랭킹, constant-arrival-rate — FIX-MIXED-READRATE 기존테스트변경 #40) ·
#     probe (반영 지연 측정 VU 1개)
#   __ENV           기본값                 SMOKE=1 기본값   뜻
#   VOTE_RATE       200                    20               투표 도착률 (회/초, timeUnit 1s). preAllocatedVUs = maxVUs = VOTE_RATE × 5
#                                                           (기본 1000 · SMOKE=1 100 — FIX-MIXED-CALIB 기존테스트변경, env VOTE_PRE_VUS · VOTE_MAX_VUS)
#   RANKING_RATE    R                      max(1, ⌈R/10⌉)   랭킹 도착률 (회/초, timeUnit 1s). preAllocatedVUs = maxVUs = RANKING_RATE × 5
#                                                           (FIX-MIXED-READRATE 기존테스트변경 #40 · #41 — R 은 보정으로 정해 이 검사는 리터럴로 두지 않는다.
#                                                           #1 · #3 은 rate ≥ 1 정수 · pre = max = rate × 5 를, #24 는 README 에 k6 inspect 값을 본다.
#                                                           env RANKING_PRE_VUS · RANKING_MAX_VUS — fixreadrate_static.sh. 옛 RANKING_VUS 는 초기화 거부)
#   DURATION        2m                     10s              세 시나리오 공통 부하 시간 (행 #3 이 SMOKE=1 의 10s 를 본다)
#   PROBE_INTERVAL  1s                     1s               측정 투표 간격
#   POLL_INTERVAL   100ms                  100ms            반영 확인 조회 간격 (첫 조회는 201 직후)
#   PROBE_TIMEOUT   30s                    5s               반영 대기 상한 — 넘으면 실패가 아니라 미반영
#   PROBE_PLAYER    806                    806              측정 전용 선수 P (부하 투표는 1561 의 나머지 21명)
#   LOAD_USER_START · LOAD_USER_END     200001 · 299000     부하 투표 유저 구간
#   PROBE_USER_START · PROBE_USER_END   299001 · 300000     측정 투표 유저 구간
#   FAULT_VOTE_PLAYER  (없음)  검사용 실패 유도 — 부하 투표를 모두 이 선수 id 로 보낸다 (prep5_run smoke B: 999999 → 500 23503)
#   FAULT_POLL_URL     (없음)  검사용 실패 유도 — 반영 확인 조회를 이 URL 로 보낸다 (prep5_run smoke B: <APP_URL>/health)
#   초기화 거부 (k6 inspect 가 exit≠0): 부하 구간 시작 < 200001 (출력에 200001) · VOTE_RATE × DURATION(초) > 부하 구간 크기
#     (출력에 그 두 수 — 예 120000 · 99000, 천 단위 쉼표 허용) · 부하 · 측정 구간이 겹침 (출력에 "겹") ·
#     부하 또는 측정 구간 끝 > 300000 (출력에 300000 — 행 #53)
#   구간 순서는 자유다 (측정 구간이 부하 구간 앞이어도 된다). 행 #53 의 부하 끝 검사는 겹침 사유가 섞이지 않게
#     측정 200001–201000 · 부하 201001–300001 로 부르고, 같은 배치의 부하 끝 300000 이 거부되지 않는지(대조)를 함께 본다.
#   버린 투표 반복 (행 #58 — 게이트 5 사이클 2): constant-arrival-rate 는 rate × duration 보다 1회 더 시작해 경계 구성
#     (825/s × 2m)에서 부하 구간 밖 반복이 생긴다. 그 반복은 요청 없이 return 하되 Counter "load_out_of_range" 를 더하고,
#     요약 최상위 키 load_out_of_range(정수 — 그 Counter 수)로 남긴다. 경계 거부로 바꾸지 않는다 (행 #7 유지).
#
# ── run_experiment.sh 계약 (행 #55–#57 정적 부분 — GREEN 은 이 형식을 그대로 쓴다) ──
#   회차 valid 는 `if <조건> … then` 다음 줄 `VALID=true` 형식으로 정한다 (read · mixed 모두, 여러 곳이어도 된다).
#     그 조건 줄(`if` 부터 `then` 까지)에 dropped · 1561 등식 값을 넣지 않는다 — 대소문자 무시 'dropped' · 'consistent' · '1561' 0.
#   dropped 경고 = 주석 아닌 줄 하나에 '경고' 와 manifest 키 'dropped_iterations' 를 함께 담는다 (기존 경고가 manifest 키를 가리키는 관례).
#   1561 등식 = runs[] 키 'votes_1561_consistent' (boolean — 끝 = 시작 + 부하 성공 + 측정 성공). 불일치 경고 = 주석 아닌 줄 하나에
#     '경고' 와 'votes_1561_consistent' 를 함께 담는다.
#   카드 항목 = manifest 키 "card" {path, checked, sha256}. 본 측정 분기는 card_state 를 부르고 checked 를 true 로 쓴다 —
#     정적으로는 주석 아닌 줄에서 card_state 호출 · '"card"' 키 · 'checked' 와 'true' 가 같은 줄 · 'checked' 와 'false' 가 같은 줄 ·
#     'sha256sum' 과 'card'(대소문자 무시)가 같은 줄만 본다 (분기 안인지는 보지 않는다 — 행 #57 한계: 이 머신은 kbo-* 외
#     컨테이너가 늘 있어 본 측정이 항상 거부되므로 checked=true · sha256 값을 실행으로 확인할 수 없다).
#
# 주의: #1–#7 은 `k6 inspect [-e K=V …] perf/k6/mixed_1561.js` 의 scenarios 를 node 로 읽는다 (k6 는 duration 을 2m0s · 5s 로 정규화한다).
#         #1 은 probe 의 executor 를 보지 않는다 (vus 1 · duration 만). #4–#6 의 사유는 stdout+stderr 를 합쳐 찾는다.
#       #8–#16 은 lib.sh 를 source 해 함수를 직접 부른다. 픽스처는 전부 WORK_DIR(mktemp, 저장소 밖)에 둔다.
#         #8 · #9 의 픽스처는 ranking.js 요약과 같은 2칸 들여쓴 JSON (JSON.stringify(…, null, 2) 형식).
#         #10–#12 의 픽스처 헤더는 lib.sh WAIT_EVENT_HEADER 그대로. lock_wait_summary 출력 계약 —
#           {"samples": <서로 다른 ts 수>, "lock_sessions": <wait_event_type=Lock 행 수>, "by_event": {<wait_event>: <행 수>}}
#           (키 순서 무관, 숫자 비교). #11 의 query 칸 "x,Lock,tuple" 은 따옴표 안 쉼표 — 줄 단위 grep 으로 세면 걸린다.
#           #10 · #11 픽스처에는 Lock 행이 없는 ts(TS4, checkpointer 의 Activity 대기 1행)가 있다 — samples 는 Lock 행의 ts 가
#           아니라 서로 다른 ts 전체(4)다.
#         #9 · #12 · #14 는 빈 출력과 함께 exit 0 을 본다 (스텁은 stdout 이 비어도 exit 1 이다).
#         #15 · #16 은 WORK_DIR 아래 임시 git 저장소(git init)에서 card_state <그 저장소> <ID> 를 부른다 — 이 저장소의 git 상태는 바꾸지 않는다.
#       #17 은 lib.sh 의 start_apps() · restart_stopped_apps() 본문(다음 줄 첫 칸 '}' 까지, # 주석 줄 제외)에서
#         'compose_app start' 줄 뒤에 'refresh_nginx' 줄이 있는지 본다.
#       #18 은 run_experiment.sh 의 주석 · echo 줄을 뺀 줄에서 'compose_do restart nginx' 0 · 'refresh_nginx' ≥ 1.
#       #19 는 run_experiment.sh 의 주석 · echo 줄을 뺀 줄에서 within_fail_rate() 정의 1개 · MAX_FAIL_RATE 참조(대입 줄 제외)가
#         그 정의 본문 안에만 있음 · within_fail_rate 호출 ≥ 2 · k6_rate_of 호출에 ranking_failed 와 vote_failed 가 각각 있음.
#       #22 는 prep4_static S8 의 원격 import 패턴 · S10 의 절대 경로 패턴 (sleep 은 측정 간격에 필요하므로 보지 않는다).
#       #58 은 mixed_1561.js 의 주석 아닌 줄(// · /* · * 로 시작하는 줄 제외, 줄 끝 주석은 공백 뒤 // 부터 지움)에서 본다 —
#         (a) `<const|let|var> <이름> = new Counter("load_out_of_range")` 정의 1개 (따옴표 ' " 모두)
#         (b) `if (user > LOAD_USER_END)` 줄부터 처음 'return' 이 나오는 줄까지(최대 6줄)를 이어 붙였을 때 return 앞에 '<이름>.add('
#         (c) handleSummary 본문에서 최상위 키 smoke: 와 같은 들여쓰기 · 같은 객체 안에 load_out_of_range: (또는 "load_out_of_range":)
#         (d) (b) 의 분기 줄들(원문 — 주석 포함)에 '일어나지 않는다' 없음
#       #24 는 README '## 1.' 절에서 단어 목록과, env 이름마다 "그 이름 + 기본값(+ smoke 기본값)"이 한 줄에 있는지 본다
#         (숫자 사이 쉼표는 지우고 비교 — 200,001 = 200001).
#
# RED 기록: #7 은 양방향-남김이라 스텁(options = {}, 초기화 검사 없음)에서 inspect 가 exit 0 으로 통과한다.
#           #21 · #22 · #23 은 금지 축 가드라 스텁에서 구조적으로 통과한다 (index CRLF 0 · 스텁에 import · 경로 없음 · 감시 경로 불변).
#           #53 은 스텁이 초기화 검사를 하지 않아 inspect exit 0 으로 실패한다 (대조 구성 exit 0 은 스텁에서도 맞다).
#           #55 는 valid 판정식에 dropped 가 없는 부분은 지금도 맞지만 dropped 경고 줄이 없어 실패한다.
#           #56 · #57 은 votes_1561_consistent · card_state · "card" 가 run_experiment.sh 에 없어 실패한다.
#           #58 (사이클 2) 은 Counter "load_out_of_range" 정의 · 분기의 add · 요약 키가 없고 분기 줄 주석이
#             "일어나지 않는다" 라서 실패한다.
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../scripts/lib.sh
source "$ROOT_DIR/perf/scripts/lib.sh"

START_COMMIT="${START_COMMIT:-0dc2d4e}"
END_COMMIT="${END_COMMIT:-4cfb028}"
README_PATH="${README_PATH:-$ROOT_DIR/perf/README.md}"

RUN_SH="perf/scripts/run_experiment.sh"
LIB_SH="perf/scripts/lib.sh"
MIXED_JS="perf/k6/mixed_1561.js"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

# ──────────────────────────────────────────────
# 전제
# ──────────────────────────────────────────────
if ! (cd "$ROOT_DIR" && git rev-parse --is-inside-work-tree >/dev/null 2>&1); then
  echo "[전제] $ROOT_DIR 가 git 저장소가 아닙니다" >&2
  exit 2
fi
if ! (cd "$ROOT_DIR" && git rev-parse --verify --quiet "$START_COMMIT^{commit}" >/dev/null); then
  echo "[전제] START_COMMIT=$START_COMMIT 커밋이 없습니다" >&2
  exit 2
fi
if ! (cd "$ROOT_DIR" && git rev-parse --verify --quiet "$END_COMMIT^{commit}" >/dev/null); then
  echo "[전제] END_COMMIT=$END_COMMIT 커밋이 없습니다" >&2
  exit 2
fi
if [ ! -f "$README_PATH" ]; then
  echo "[전제] 문서가 없습니다 ($README_PATH)" >&2
  exit 2
fi
for cmd in k6 node git; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "[전제] $cmd 가 없습니다" >&2
    exit 2
  fi
done

# ──────────────────────────────────────────────
# 공용 함수
# ──────────────────────────────────────────────

# section <번호> — README 의 "## <번호>." 절 본문 (다음 "## " 전까지) (출처: prep4_static.sh)
section() { awk -v n="$1" 'index($0, "## " n ".") == 1 { inside = 1; next } /^## / { inside = 0 } inside' "$README_PATH"; }

# count_lines <문자열> — 빈 문자열이면 0
count_lines() { printf '%s' "$1" | grep -c '' || true; }

# native_path <경로> — Windows(Git Bash)면 cygpath -m (node 는 네이티브 프로그램). Linux 는 그대로
native_path() {
  if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi
}

# run_fn <이름> <명령> [인자...] — stdout → WORK_DIR/<이름>.out, stderr → <이름>.err, 종료 코드 → <이름>.rc (stdin 그대로)
run_fn() {
  local name="$1" rc=0
  shift
  "$@" >"$WORK_DIR/$name.out" 2>"$WORK_DIR/$name.err" || rc=$?
  echo "$rc" >"$WORK_DIR/$name.rc"
}

# out_of <이름> — run_fn 의 stdout (CR 제거)
out_of() { tr -d '\r' <"$WORK_DIR/$1.out"; }

# fn_note <이름> — "exit=<rc> · stdout='…' · stderr: …"
fn_note() {
  printf "exit=%s · stdout='%s' · stderr: %s" "$(rc_of "$1")" "$(out_of "$1" | tr '\n' '/' | cut -c1-160)" "$(err_of "$1")"
}

# inspect <이름> [-e K=V ...] — k6 inspect mixed_1561.js. stdout+stderr → <이름>.out, 종료 코드 → <이름>.rc
#   이어서 scenarios 를 "키=값" 줄로 풀어 <이름>.kv 에 쓴다 (count · <시나리오>.executor · .rate · .timeUnit · .duration ·
#   .preAllocatedVUs · .maxVUs · .vus — 없으면 '-'). inspect 가 실패하면 .kv 는 "count=ERR"
inspect() {
  local name="$1" rc=0
  shift
  (cd "$ROOT_DIR" && MSYS_NO_PATHCONV=1 k6 inspect "$@" "$MIXED_JS") >"$WORK_DIR/$name.out" 2>&1 || rc=$?
  echo "$rc" >"$WORK_DIR/$name.rc"
  if [ "$rc" != "0" ]; then
    echo "count=ERR" >"$WORK_DIR/$name.kv"
    return 0
  fi
  MSYS_NO_PATHCONV=1 node -e '
    const fs = require("fs");
    const s = fs.readFileSync(process.argv[1], "utf8");
    const i = s.indexOf("{");
    let lines = [];
    try {
      const j = JSON.parse(i < 0 ? s : s.slice(i));
      const sc = j.scenarios || {};
      lines.push("count=" + Object.keys(sc).length);
      for (const n of ["vote", "ranking", "probe"]) {
        const x = sc[n] || {};
        for (const k of ["executor", "rate", "timeUnit", "duration", "preAllocatedVUs", "maxVUs", "vus"]) {
          lines.push(n + "." + k + "=" + (x[k] === undefined || x[k] === null ? "-" : String(x[k])));
        }
      }
      lines.push("names=" + Object.keys(sc).sort().join(","));
    } catch (e) {
      lines = ["count=ERR", "parse=" + e.message];
    }
    fs.writeFileSync(process.argv[2], lines.join("\n") + "\n");
  ' "$(native_path "$WORK_DIR/$name.out")" "$(native_path "$WORK_DIR/$name.kv")"
}

# kv <이름> <키> — inspect 가 남긴 값 (없으면 빈 문자열)
kv() { tr -d '\r' <"$WORK_DIR/$1.kv" | awk -F'=' -v k="$2" '$1 == k { sub(/^[^=]*=/, ""); print; exit }'; }

# inspect_note <이름> — inspect 결과 한 줄 요약 (실패면 출력 마지막 3줄)
inspect_note() {
  if [ "$(rc_of "$1")" != "0" ]; then
    printf 'inspect exit=%s · %s' "$(rc_of "$1")" "$(tr -d '\r' <"$WORK_DIR/$1.out" | grep -vE '^[[:space:]]*$' | tail -3 | tr '\n' ' ' | cut -c1-240)"
  else
    printf 'inspect exit=0 · %s' "$(tr -d '\r' <"$WORK_DIR/$1.kv" | grep -vE '=-$' | paste -sd' ' - | cut -c1-400)"
  fi
}

# expect_kv <이름> <키=값>... — 모두 맞으면 빈 출력, 아니면 "키=실제(기대 값)" 목록
expect_kv() {
  local name="$1" pair k want got bad=""
  shift
  for pair in "$@"; do
    k="${pair%%=*}"
    want="${pair#*=}"
    got="$(kv "$name" "$k")"
    [ "$got" = "$want" ] || bad="$bad $k=${got:-없음}(기대 $want)"
  done
  printf '%s' "${bad# }"
}

# inspect_out_has <이름> <문자열> — inspect 출력(숫자 사이 쉼표 제거)에 문자열이 있으면 0
inspect_out_has() {
  tr -d '\r' <"$WORK_DIR/$1.out" | sed -E ':a; s/([0-9]),([0-9]{3})/\1\2/; ta' | grep -qF -- "$2"
}

# ──────────────────────────────────────────────
# 행 #1: mixed 기본 구성은 투표 도착률 · 랭킹 도착률 · 측정 VU 1개
#   (FIX-MIXED-READRATE 기존테스트변경 #40 — 랭킹 constant-vus 20 → constant-arrival-rate · rate ≥ 1 · pre = max = rate × 5, R 리터럴 없음)
# ──────────────────────────────────────────────
# ranking_rate_bad <이름> — inspect 의 ranking.rate 가 1 이상 정수이고 pre = max = rate × 5 이면 빈 출력, 아니면 사유
ranking_rate_bad() {
  local r
  r="$(kv "$1" ranking.rate)"
  if [[ "$r" =~ ^[1-9][0-9]*$ ]]; then
    expect_kv "$1" ranking.preAllocatedVUs="$((r * 5))" ranking.maxVUs="$((r * 5))"
  else
    printf 'ranking.rate=%s(기대 1 이상 정수)' "${r:-없음}"
  fi
}
inspect i1
BAD1="$( [ "$(rc_of i1)" = "0" ] || echo "inspect exit=$(rc_of i1)")"
BAD1="$BAD1 $(expect_kv i1 count=3 names=probe,ranking,vote \
  vote.executor=constant-arrival-rate vote.rate=200 vote.timeUnit=1s vote.duration=2m0s vote.preAllocatedVUs=1000 vote.maxVUs=1000 \
  ranking.executor=constant-arrival-rate ranking.timeUnit=1s ranking.duration=2m0s \
  probe.vus=1 probe.duration=2m0s) $(ranking_rate_bad i1)"
BAD1="${BAD1# }"
if [ -z "${BAD1// /}" ]; then
  pass 1 "k6 inspect $MIXED_JS — 시나리오 vote(constant-arrival-rate 200/1s · pre 1000 · max 1000 · 2m0s) · ranking(constant-arrival-rate $(kv i1 ranking.rate)/1s · pre = max = $(kv i1 ranking.maxVUs) · 2m0s) · probe(vus 1 · 2m0s)"
else
  fail 1 "mixed 기본 구성은 투표 도착률 · 랭킹 도착률 · 측정 VU 1개" \
    "k6 inspect exit 0 · 시나리오 3개 vote · ranking · probe — vote: constant-arrival-rate rate 200 · timeUnit 1s · 2m0s · preAllocatedVUs 1000 · maxVUs 1000 (VOTE_RATE × 5 — FIX-MIXED-CALIB) / ranking: constant-arrival-rate · timeUnit 1s · 2m0s · rate ≥ 1 정수 · preAllocatedVUs = maxVUs = rate × 5 (FIX-MIXED-READRATE) / probe: vus 1 · 2m0s" \
    "$BAD1 · $(inspect_note i1)"
fi

# ──────────────────────────────────────────────
# 행 #2: 구성은 __ENV 로 바뀐다
# ──────────────────────────────────────────────
#   (FIX-MIXED-READRATE 기존테스트변경 #40 — RANKING_VUS=3 → RANKING_RATE=3, 랭킹 rate 3 · pre = max = 15)
inspect i2 -e VOTE_RATE=7 -e RANKING_RATE=3 -e DURATION=5s
BAD2="$( [ "$(rc_of i2)" = "0" ] || echo "inspect exit=$(rc_of i2)")"
BAD2="$BAD2 $(expect_kv i2 count=3 vote.rate=7 ranking.executor=constant-arrival-rate ranking.rate=3 ranking.preAllocatedVUs=15 ranking.maxVUs=15 \
  vote.duration=5s ranking.duration=5s probe.duration=5s)"
BAD2="${BAD2# }"
if [ -z "${BAD2// /}" ]; then
  pass 2 "k6 inspect -e VOTE_RATE=7 -e RANKING_RATE=3 -e DURATION=5s — vote rate 7 · ranking rate 3 (pre 15 · max 15) · 세 시나리오 5s"
else
  fail 2 "구성은 __ENV 로 바뀐다" \
    "k6 inspect -e VOTE_RATE=7 -e RANKING_RATE=3 -e DURATION=5s → exit 0 · 시나리오 3개 · vote rate 7 · ranking constant-arrival-rate rate 3 · pre 15 · max 15 · vote · ranking · probe duration 5s" \
    "$BAD2 · $(inspect_note i2)"
fi

# ──────────────────────────────────────────────
# 행 #3: SMOKE=1 이면 smoke 기본값
# ──────────────────────────────────────────────
inspect i3 -e SMOKE=1
BAD3="$( [ "$(rc_of i3)" = "0" ] || echo "inspect exit=$(rc_of i3)")"
#   (FIX-MIXED-READRATE 기존테스트변경 #40 — 랭킹 constant-vus 5 → constant-arrival-rate · rate ≥ 1 · pre = max = rate × 5)
BAD3="$BAD3 $(expect_kv i3 count=3 vote.executor=constant-arrival-rate vote.rate=20 ranking.executor=constant-arrival-rate probe.vus=1 \
  vote.duration=10s ranking.duration=10s probe.duration=10s) $(ranking_rate_bad i3)"
BAD3="${BAD3# }"
if [ -z "${BAD3// /}" ]; then
  pass 3 "k6 inspect -e SMOKE=1 — vote rate 20 · ranking constant-arrival-rate $(kv i3 ranking.rate)/s (pre = max = $(kv i3 ranking.maxVUs)) · probe vus 1 · 세 시나리오 10s"
else
  fail 3 "SMOKE=1 이면 smoke 기본값" \
    "k6 inspect -e SMOKE=1 → exit 0 · 시나리오 3개 · vote constant-arrival-rate rate 20 · ranking constant-arrival-rate rate ≥ 1 정수 · pre = max = rate × 5 · probe vus 1 · vote · ranking · probe duration 10s" \
    "$BAD3 · $(inspect_note i3)"
fi

# ──────────────────────────────────────────────
# 행 #4: 부하 유저 구간이 200,001 앞에서 시작하면 거부
# ──────────────────────────────────────────────
inspect i4 -e LOAD_USER_START=1
if [ "$(rc_of i4)" != "0" ] && inspect_out_has i4 200001; then
  pass 4 "k6 inspect -e LOAD_USER_START=1 → exit=$(rc_of i4) · 출력에 200001"
else
  fail 4 "부하 유저 구간이 200,001 앞에서 시작하면 거부" \
    "k6 inspect -e LOAD_USER_START=1 → exit≠0 · 출력에 '200001'" \
    "$(inspect_note i4) · 출력에 200001 $(inspect_out_has i4 200001 && echo 있음 || echo 없음)"
fi

# ──────────────────────────────────────────────
# 행 #5: 회차 투표 상한이 부하 구간을 넘으면 거부 (1000/s × 120s = 120,000 > 99,000)
# ──────────────────────────────────────────────
inspect i5 -e VOTE_RATE=1000 -e DURATION=2m
MISS5=()
inspect_out_has i5 120000 || MISS5+=("'120000'")
inspect_out_has i5 99000 || MISS5+=("'99000'")
if [ "$(rc_of i5)" != "0" ] && [ "${#MISS5[@]}" = "0" ]; then
  pass 5 "k6 inspect -e VOTE_RATE=1000 -e DURATION=2m → exit=$(rc_of i5) · 출력에 120000 · 99000"
else
  fail 5 "회차 투표 상한이 부하 구간을 넘으면 거부" \
    "k6 inspect -e VOTE_RATE=1000 -e DURATION=2m → exit≠0 · 출력에 회차 투표 수 '120000' · 부하 구간 크기 '99000' (쉼표 허용)" \
    "$(inspect_note i5) · 출력에 없음: ${MISS5[*]:-없음}"
fi

# ──────────────────────────────────────────────
# 행 #6: 부하 · 측정 유저 구간이 겹치면 거부
# ──────────────────────────────────────────────
inspect i6 -e PROBE_USER_START=250000
if [ "$(rc_of i6)" != "0" ] && inspect_out_has i6 "겹"; then
  pass 6 "k6 inspect -e PROBE_USER_START=250000 → exit=$(rc_of i6) · 출력에 '겹'"
else
  fail 6 "부하 · 측정 유저 구간이 겹치면 거부" \
    "k6 inspect -e PROBE_USER_START=250000 (측정 250000~300000 ∩ 부하 200001~299000) → exit≠0 · 출력에 겹침 사유 '겹'" \
    "$(inspect_note i6) · 출력에 '겹' $(inspect_out_has i6 "겹" && echo 있음 || echo 없음)"
fi

# ──────────────────────────────────────────────
# 행 #7: 상한 이하 · 기본 구성은 거부하지 않는다 (#4–#6 의 짝)
# ──────────────────────────────────────────────
inspect i7 -e VOTE_RATE=825 -e DURATION=2m
if [ "$(rc_of i1)" = "0" ] && [ "$(rc_of i7)" = "0" ]; then
  pass 7 "k6 inspect 기본 → exit 0 · -e VOTE_RATE=825 -e DURATION=2m (99,000 = 부하 구간) → exit 0"
else
  fail 7 "상한 이하 · 기본 구성은 거부하지 않는다" \
    "k6 inspect 기본 · -e VOTE_RATE=825 -e DURATION=2m 둘 다 exit 0" \
    "기본: $(inspect_note i1) / 825·2m: $(inspect_note i7)"
fi

# ──────────────────────────────────────────────
# 행 #53: 부하 · 측정 유저 구간 끝이 300,000 을 넘으면 거부한다
# - 부하 끝: 측정 구간을 부하 앞(200001–201000)에 두어 겹침 사유가 섞이지 않게 한다. 같은 배치의 부하 끝 300000 은
#   거부되지 않아야 한다 (대조 — 거부 사유가 구간 끝인지 확인)
# - 측정 끝: 기본 부하 구간(200001–299000) 그대로 측정 299001–300001
# ──────────────────────────────────────────────
S53_LOAD_LAYOUT=(-e PROBE_USER_START=200001 -e PROBE_USER_END=201000 -e LOAD_USER_START=201001)
inspect i53c "${S53_LOAD_LAYOUT[@]}" -e LOAD_USER_END=300000
inspect i53l "${S53_LOAD_LAYOUT[@]}" -e LOAD_USER_END=300001
inspect i53p -e PROBE_USER_END=300001
BAD53=()
[ "$(rc_of i53c)" = "0" ] || BAD53+=("대조(측정 200001–201000 · 부하 201001–300000) 가 거부됨: $(inspect_note i53c)")
{ [ "$(rc_of i53l)" != "0" ] && inspect_out_has i53l 300000; } \
  || BAD53+=("LOAD_USER_END=300001: $(inspect_note i53l) · 출력에 300000 $(inspect_out_has i53l 300000 && echo 있음 || echo 없음)")
{ [ "$(rc_of i53p)" != "0" ] && inspect_out_has i53p 300000; } \
  || BAD53+=("PROBE_USER_END=300001: $(inspect_note i53p) · 출력에 300000 $(inspect_out_has i53p 300000 && echo 있음 || echo 없음)")
if [ "${#BAD53[@]}" = "0" ]; then
  pass 53 "LOAD_USER_END=300001 → exit=$(rc_of i53l) · PROBE_USER_END=300001 → exit=$(rc_of i53p) · 둘 다 출력에 300000 · 대조(부하 끝 300000) exit 0"
else
  fail 53 "부하 · 측정 유저 구간 끝이 300,000 을 넘으면 거부한다" \
    "k6 inspect -e PROBE_USER_START=200001 -e PROBE_USER_END=201000 -e LOAD_USER_START=201001 -e LOAD_USER_END=300001 → exit≠0 · 출력에 '300000' / -e PROBE_USER_END=300001 → exit≠0 · 출력에 '300000' / 대조 (같은 배치 · LOAD_USER_END=300000) → exit 0" \
    "$(printf '%s / ' "${BAD53[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 #8: k6_rate_of 는 지정한 지표의 rate 만 읽는다
# - 픽스처: ranking.js 와 같은 2칸 들여쓴 JSON. 앞에 다른 rate(http_req_failed 0.9)를 두어 첫 rate 를 읽으면 걸린다
# ──────────────────────────────────────────────
SUM8="$WORK_DIR/sum8.json"
cat >"$SUM8" <<'JSON'
{
  "vus": 10,
  "http_reqs": {
    "count": 100,
    "rate": 9.5
  },
  "http_req_failed": {
    "rate": 0.9
  },
  "ranking_failed": {
    "rate": 0.5,
    "passes": 5,
    "fails": 5
  },
  "vote_failed": {
    "rate": 0.02,
    "passes": 2,
    "fails": 98
  },
  "iterations": 100
}
JSON
run_fn f8v k6_rate_of "$SUM8" vote_failed
run_fn f8r k6_rate_of "$SUM8" ranking_failed
if [ "$(rc_of f8v)" = "0" ] && [ "$(out_of f8v)" = "0.02" ] && [ "$(rc_of f8r)" = "0" ] && [ "$(out_of f8r)" = "0.5" ]; then
  pass 8 "k6_rate_of <요약> vote_failed → 0.02 · ranking_failed → 0.5 (http_req_failed 0.9 무시)"
else
  fail 8 "k6_rate_of 는 지정한 지표의 rate 만 읽는다" \
    "픽스처(http_req_failed 0.9 · ranking_failed 0.5 · vote_failed 0.02)에서 vote_failed → '0.02' · ranking_failed → '0.5' · 둘 다 exit 0" \
    "vote_failed: $(fn_note f8v) / ranking_failed: $(fn_note f8r)"
fi

# ──────────────────────────────────────────────
# 행 #9: 값이 없으면 빈 값 (rate null · 블록 없음 · 파일 없음)
# ──────────────────────────────────────────────
SUM9="$WORK_DIR/sum9.json"
cat >"$SUM9" <<'JSON'
{
  "http_reqs": {
    "count": 0,
    "rate": 0
  },
  "vote_failed": {
    "rate": null,
    "passes": null,
    "fails": null
  },
  "iterations": 0
}
JSON
run_fn f9a k6_rate_of "$SUM9" vote_failed
run_fn f9b k6_rate_of "$SUM9" ranking_failed
run_fn f9c k6_rate_of "$WORK_DIR/no_such_summary.json" vote_failed
BAD9=()
for c in f9a f9b f9c; do
  { [ "$(rc_of "$c")" = "0" ] && [ -z "$(out_of "$c")" ]; } || BAD9+=("$c: $(fn_note "$c")")
done
if [ "${#BAD9[@]}" = "0" ]; then
  pass 9 "k6_rate_of — rate null · 블록 없음 · 파일 없음 셋 다 빈 출력 · exit 0"
else
  fail 9 "값이 없으면 빈 값" \
    "rate null(f9a) · ranking_failed 블록 없음(f9b) · 파일 없음(f9c) 셋 다 빈 출력 · exit 0" \
    "$(printf '%s / ' "${BAD9[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 #10–#12: lock_wait_summary
# ──────────────────────────────────────────────
TS1="2026-11-05T10:00:00.000Z"
TS2="2026-11-05T10:00:01.000Z"
TS3="2026-11-05T10:00:02.000Z"
TS4="2026-11-05T10:00:03.000Z"
CSV10="$WORK_DIR/we10.csv"
{
  printf '%s\n' "$WAIT_EVENT_HEADER"
  printf '%s,101,client backend,kbo_db,,active,Lock,transactionid,11,INSERT INTO votes (game_id) VALUES ($1)\n' "$TS1"
  printf '%s,102,client backend,kbo_db,,active,Lock,tuple,11,INSERT INTO votes (game_id) VALUES ($1)\n' "$TS1"
  printf '%s,101,client backend,kbo_db,,active,Lock,transactionid,11,INSERT INTO votes (game_id) VALUES ($1)\n' "$TS2"
  printf '%s,103,client backend,kbo_db,,active,Lock,transactionid,11,INSERT INTO votes (game_id) VALUES ($1)\n' "$TS3"
  # Lock 행이 없는 샘플 — samples 는 Lock 행의 ts 가 아니라 서로 다른 ts 전체를 센다
  printf '%s,60,checkpointer,,,,Activity,CheckpointerMain,,\n' "$TS4"
} >"$CSV10"
CSV11="$WORK_DIR/we11.csv"
{
  cat "$CSV10"
  printf '%s,201,client backend,kbo_db,,active,LWLock,BufferMapping,12,SELECT 1\n' "$TS1"
  printf '%s,202,client backend,kbo_db,,active,IO,DataFileRead,12,SELECT 1\n' "$TS2"
  printf '%s,203,client backend,kbo_db,,idle,Client,ClientRead,,SELECT 1\n' "$TS2"
  printf '%s,204,client backend,kbo_db,,active,,,12,SELECT 1\n' "$TS3"
  printf '%s,205,client backend,kbo_db,,idle,Client,ClientRead,13,"x,Lock,tuple"\n' "$TS3"
} >"$CSV11"
CSV12="$WORK_DIR/we12.csv"
printf '%s\n' "$WAIT_EVENT_HEADER" >"$CSV12"

# lw_judge <이름> <샘플> <합> <by_event JSON> — run_fn 출력이 그 값이면 "ok<TAB>…", 아니면 "ng<TAB>…"
lw_judge() {
  MSYS_NO_PATHCONV=1 node -e '
    const fs = require("fs");
    const [file, s, l, ev] = process.argv.slice(1);
    const out = (ok, m) => process.stdout.write((ok ? "ok" : "ng") + "\t" + String(m).replace(/[\t\r\n]+/g, " ").slice(0, 300));
    (() => {
      const txt = fs.readFileSync(file, "utf8").trim();
      let j;
      try { j = JSON.parse(txt); } catch (e) { return out(false, "stdout 이 JSON 이 아님: \x27" + txt.slice(0, 120) + "\x27"); }
      if (!j || typeof j !== "object") return out(false, "stdout 이 JSON 객체가 아님: \x27" + txt.slice(0, 120) + "\x27");
      const want = JSON.parse(ev);
      const bad = [];
      if (Number(j.samples) !== Number(s)) bad.push("samples=" + JSON.stringify(j.samples) + "(기대 " + s + ")");
      if (Number(j.lock_sessions) !== Number(l)) bad.push("lock_sessions=" + JSON.stringify(j.lock_sessions) + "(기대 " + l + ")");
      const got = j.by_event && typeof j.by_event === "object" && !Array.isArray(j.by_event) ? j.by_event : null;
      const norm = (o) => JSON.stringify(Object.keys(o).sort().map((k) => [k, Number(o[k])]));
      if (!got || norm(got) !== norm(want)) bad.push("by_event=" + JSON.stringify(j.by_event) + "(기대 " + ev + ")");
      bad.length ? out(false, bad.join(", ")) : out(true, txt);
    })();
  ' "$(native_path "$WORK_DIR/$1.out")" "$2" "$3" "$4" 2>&1 || true
}

# lw_row <행> <동작> <기대> <이름> <샘플> <합> <by_event JSON>
lw_row() {
  local row="$1" act="$2" want="$3" name="$4" res v note
  if [ "$(rc_of "$name")" != "0" ]; then
    fail "$row" "$act" "$want" "$(fn_note "$name")"
    return 0
  fi
  res="$(lw_judge "$name" "$5" "$6" "$7")"
  IFS=$'\t' read -r v note <<<"$res"
  if [ "$v" = "ok" ]; then pass "$row" "exit 0 · $note"; else fail "$row" "$act" "$want" "${note:-$res}"; fi
}

# 행 #10: 락 대기는 wait_event_type=Lock 행을 센다
run_fn f10 lock_wait_summary "$CSV10"
lw_row 10 "락 대기는 wait_event_type=Lock 행을 센다" \
  "CSV(ts 4개 — 그중 1개는 Lock 행 없음 · Lock/transactionid 3 · Lock/tuple 1) → exit 0 · samples 4 · lock_sessions 4 · by_event {transactionid: 3, tuple: 1}" \
  f10 4 4 '{"transactionid":3,"tuple":1}'

# 행 #11: Lock 아닌 대기 · query 안의 "Lock" 은 세지 않는다
run_fn f11 lock_wait_summary "$CSV11"
lw_row 11 "Lock 아닌 대기 · query 안의 \"Lock\" 은 세지 않는다" \
  "#10 + LWLock/BufferMapping · IO/DataFileRead · Client/ClientRead · 빈 type · query \"x,Lock,tuple\" → #10 과 같은 값 (samples 4 · lock_sessions 4 · {transactionid: 3, tuple: 1})" \
  f11 4 4 '{"transactionid":3,"tuple":1}'

# 행 #12: 헤더만 있으면 0
run_fn f12 lock_wait_summary "$CSV12"
lw_row 12 "헤더만 있으면 0" \
  "헤더 1줄 CSV → exit 0 · samples 0 · lock_sessions 0 · by_event {}" \
  f12 0 0 '{}'

# ──────────────────────────────────────────────
# 행 #13 · #14: foreign_containers
# ──────────────────────────────────────────────
printf 'kbo-postgres\nglp1-api\nprep5-probe\nkbo-app-1\n' >"$WORK_DIR/names13.txt"
run_fn f13 foreign_containers <"$WORK_DIR/names13.txt"
OUT13="$(out_of f13 | sed '/^$/d' | paste -sd',' -)"
if [ "$(rc_of f13)" = "0" ] && [ "$OUT13" = "glp1-api,prep5-probe" ]; then
  pass 13 "foreign_containers (kbo-postgres · glp1-api · prep5-probe · kbo-app-1) → glp1-api · prep5-probe"
else
  fail 13 "kbo-* 아닌 이름을 골라낸다" \
    "stdin kbo-postgres · glp1-api · prep5-probe · kbo-app-1 → exit 0 · 줄마다 glp1-api · prep5-probe (그 순서)" \
    "$(fn_note f13)"
fi

printf 'kbo-postgres\nkbo-app-1\nkbo-app-2\nkbo-nginx\nkbo-redis\n' >"$WORK_DIR/names14.txt"
run_fn f14 foreign_containers <"$WORK_DIR/names14.txt"
if [ "$(rc_of f14)" = "0" ] && [ -z "$(out_of f14 | sed '/^$/d')" ]; then
  pass 14 "foreign_containers (kbo-* 5개) → 빈 출력 · exit 0"
else
  fail 14 "kbo-* 만 있으면 빈 출력" \
    "stdin kbo-postgres · kbo-app-1 · kbo-app-2 · kbo-nginx · kbo-redis → exit 0 · 빈 출력" \
    "$(fn_note f14)"
fi

# ──────────────────────────────────────────────
# 행 #15 · #16: card_state — WORK_DIR 아래 임시 git 저장소
# ──────────────────────────────────────────────
REPO="$WORK_DIR/repo"
REPO_NOTE=""
gitr() { git -C "$REPO" -c user.name=prep5 -c user.email=prep5@example.invalid -c commit.gpgsign=false -c core.autocrlf=false "$@"; }
if git init -q "$REPO" >/dev/null 2>&1; then
  mkdir -p "$REPO/perf/results/_c_untracked" "$REPO/perf/results/_c_mod" "$REPO/perf/results/_c_clean"
  printf '# 카드\n' >"$REPO/perf/results/_c_untracked/card.md"
  printf '# 카드\n' >"$REPO/perf/results/_c_mod/card.md"
  printf '# 카드\n' >"$REPO/perf/results/_c_clean/card.md"
  if gitr add perf/results/_c_mod/card.md perf/results/_c_clean/card.md >/dev/null 2>&1 \
     && gitr commit -q -m "카드" >/dev/null 2>&1; then
    printf '가설 수정\n' >>"$REPO/perf/results/_c_mod/card.md"
  else
    REPO_NOTE="임시 저장소 커밋 실패"
  fi
else
  REPO_NOTE="임시 저장소 git init 실패"
fi

run_fn f15a card_state "$REPO" _c_missing
run_fn f15b card_state "$REPO" _c_untracked
run_fn f15c card_state "$REPO" _c_mod
run_fn f16 card_state "$REPO" _c_clean

BAD15=()
[ -z "$REPO_NOTE" ] || BAD15+=("$REPO_NOTE")
for pair in "f15a|missing" "f15b|untracked" "f15c|modified"; do
  c="${pair%%|*}"
  want="${pair#*|}"
  { [ "$(rc_of "$c")" = "0" ] && [ "$(out_of "$c" | sed '/^$/d')" = "$want" ]; } || BAD15+=("$c(기대 $want): $(fn_note "$c")")
done
if [ "${#BAD15[@]}" = "0" ]; then
  pass 15 "card_state — 카드 없음 → missing · untracked → untracked · 커밋 후 수정 → modified"
else
  fail 15 "커밋 안 된 카드는 clean 이 아니다" \
    "임시 저장소에서 card_state: 없음 → 'missing' · untracked → 'untracked' · 커밋 후 수정 → 'modified' (각 exit 0)" \
    "$(printf '%s / ' "${BAD15[@]}" | sed 's# / $##')"
fi

if [ -z "$REPO_NOTE" ] && [ "$(rc_of f16)" = "0" ] && [ "$(out_of f16 | sed '/^$/d')" = "clean" ]; then
  pass 16 "card_state — 커밋한 card.md → clean"
else
  fail 16 "추적 중 · 변경 없는 카드는 clean" \
    "임시 저장소에서 커밋한 perf/results/_c_clean/card.md → 'clean' · exit 0" \
    "${REPO_NOTE:+$REPO_NOTE · }$(fn_note f16)"
fi

# ──────────────────────────────────────────────
# 행 #17: start_apps · restart_stopped_apps 는 앱 시작 뒤 nginx 재시작
# ──────────────────────────────────────────────

# fn_body <파일> <함수 이름> — "<이름>() {" 줄부터 첫 칸 "}" 줄까지 (CR · # 주석 줄 제외), 줄마다 "<본문 안 순번>:<내용>"
fn_body() {
  tr -d '\r' <"$1" | awk -v fn="$2" '
    $0 ~ "^" fn "\\(\\)[[:space:]]*\\{" { inside = 1; n = 0; next }
    inside && /^\}/ { exit }
    inside && !/^[[:space:]]*#/ { n++; print n ":" $0 }'
}

BAD17=()
for f in start_apps restart_stopped_apps; do
  body="$(fn_body "$ROOT_DIR/$LIB_SH" "$f")"
  if [ -z "$body" ]; then
    BAD17+=("$f 본문 없음")
    continue
  fi
  ln_start="$(printf '%s\n' "$body" | grep -E 'compose_app[[:space:]]+start' | head -1 | cut -d: -f1 || true)"
  ln_ngx="$(printf '%s\n' "$body" | grep -E '(^|[^A-Za-z0-9_])refresh_nginx([^A-Za-z0-9_]|$)' | tail -1 | cut -d: -f1 || true)"
  if [ -z "$ln_start" ]; then
    BAD17+=("$f: 'compose_app start' 없음")
  elif [ -z "$ln_ngx" ]; then
    BAD17+=("$f: refresh_nginx 호출 없음")
  elif [ "$ln_ngx" -le "$ln_start" ]; then
    BAD17+=("$f: refresh_nginx(본문 $ln_ngx 번째 줄)가 compose_app start($ln_start 번째 줄) 앞")
  fi
done
if [ "${#BAD17[@]}" = "0" ]; then
  pass 17 "lib.sh start_apps · restart_stopped_apps — 둘 다 'compose_app start' 뒤에 refresh_nginx"
else
  fail 17 "start_apps · restart_stopped_apps 는 앱 시작 뒤 nginx 재시작" \
    "lib.sh 두 함수 본문(주석 제외)에서 'compose_app start' 줄 뒤에 refresh_nginx 호출" \
    "$(printf '%s / ' "${BAD17[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 #18: run_experiment nginx 재시작은 공용 함수 하나
# ──────────────────────────────────────────────
# code_lines <파일> — CR · # 주석 줄 · echo 줄을 뺀 줄 ("<줄 번호>:<내용>")
code_lines() { tr -d '\r' <"$1" | grep -nvE '^[[:space:]]*(#|echo[[:space:]])' || true; }

RUN_CODE="$(code_lines "$ROOT_DIR/$RUN_SH")"
DIRECT18="$(printf '%s\n' "$RUN_CODE" | grep -E 'compose_do[[:space:]]+restart[[:space:]]+nginx' || true)"
N_DIRECT18="$(count_lines "$DIRECT18")"
N_REFRESH18="$(printf '%s\n' "$RUN_CODE" | grep -cE '(^|[^A-Za-z0-9_])refresh_nginx([^A-Za-z0-9_]|$)' || true)"
if [ "$N_DIRECT18" = "0" ] && [ "${N_REFRESH18:-0}" -ge 1 ]; then
  pass 18 "run_experiment.sh (주석 · echo 제외) — 'compose_do restart nginx' 0 · refresh_nginx ${N_REFRESH18}곳"
else
  fail 18 "run_experiment nginx 재시작은 공용 함수 하나" \
    "run_experiment.sh 의 주석 · echo 아닌 줄에서 'compose_do restart nginx' 0 · refresh_nginx ≥ 1" \
    "'compose_do restart nginx' ${N_DIRECT18}곳($(printf '%s' "$DIRECT18" | cut -d: -f1 | paste -sd',' -)) · refresh_nginx ${N_REFRESH18:-0}곳"
fi

# ──────────────────────────────────────────────
# 행 #19: 실패율 비교는 within_fail_rate 한 곳
# ──────────────────────────────────────────────
N_DEF19="$(printf '%s\n' "$RUN_CODE" | grep -cE ':within_fail_rate\(\)[[:space:]]*\{' || true)"
BODY19="$(fn_body "$ROOT_DIR/$RUN_SH" within_fail_rate)"
IN19="$(printf '%s\n' "$BODY19" | grep -c 'MAX_FAIL_RATE' || true)"
# 본문 밖 MAX_FAIL_RATE 참조 — 대입 줄(MAX_FAIL_RATE=…) 과 정의 본문 줄을 뺀다
DEF_LN19="$(printf '%s\n' "$RUN_CODE" | grep -E ':within_fail_rate\(\)[[:space:]]*\{' | head -1 | cut -d: -f1 || true)"
OUT19="$(printf '%s\n' "$RUN_CODE" | awk -F: -v d="${DEF_LN19:-0}" '
  { ln = $1 + 0 }
  d > 0 && ln > d && !done { if ($0 ~ /^[0-9]+:\}/) done = 1; next }
  /MAX_FAIL_RATE/ && $0 !~ /^[0-9]+:[[:space:]]*MAX_FAIL_RATE=/ { print $1 }' | paste -sd',' - || true)"
# 호출 = 정의 줄이 아닌 줄의 "within_fail_rate <인자>" 출현 수 (한 줄에 둘이면 둘로 센다)
CALLS19="$(printf '%s\n' "$RUN_CODE" | grep -vE 'within_fail_rate\(\)' | grep -E '(^|[^A-Za-z0-9_])within_fail_rate[[:space:]]+[^(]' || true)"
N_CALLS19="$(printf '%s\n' "$CALLS19" | grep -oE '(^|[^A-Za-z0-9_])within_fail_rate[[:space:]]+[^(]' | grep -c '' || true)"
RK19="$(printf '%s\n' "$RUN_CODE" | grep -E 'k6_rate_of[[:space:]].*ranking_failed' | head -1 | cut -d: -f1 || true)"
VT19="$(printf '%s\n' "$RUN_CODE" | grep -E 'k6_rate_of[[:space:]].*vote_failed' | head -1 | cut -d: -f1 || true)"
BAD19=()
[ "$N_DEF19" = "1" ] || BAD19+=("within_fail_rate() 정의 ${N_DEF19}개")
[ "${IN19:-0}" -ge 1 ] || BAD19+=("정의 본문에 MAX_FAIL_RATE 없음")
[ -z "$OUT19" ] || BAD19+=("본문 밖 MAX_FAIL_RATE 참조 줄 $OUT19")
[ "${N_CALLS19:-0}" -ge 2 ] || BAD19+=("within_fail_rate 호출 ${N_CALLS19}곳 (줄 $(printf '%s' "$CALLS19" | cut -d: -f1 | paste -sd',' -))")
[ -n "$RK19" ] || BAD19+=("k6_rate_of … ranking_failed 호출 없음")
[ -n "$VT19" ] || BAD19+=("k6_rate_of … vote_failed 호출 없음")
if [ "${#BAD19[@]}" = "0" ]; then
  pass 19 "within_fail_rate 정의 1곳(MAX_FAIL_RATE 비교는 그 안에만) · 호출 ${N_CALLS19}곳 · k6_rate_of ranking_failed(줄 $RK19) · vote_failed(줄 $VT19)"
else
  fail 19 "실패율 비교는 within_fail_rate 한 곳" \
    "run_experiment.sh (주석 · echo 제외): within_fail_rate() 정의 1개 · MAX_FAIL_RATE 비교는 그 본문 안에만 · 호출 ≥ 2 (랭킹 · 투표) · k6_rate_of 로 ranking_failed · vote_failed 를 각각 읽음" \
    "$(printf '%s / ' "${BAD19[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 #55 · #56 · #57 (정적 부분) 공용 — run_experiment.sh 의 주석 아닌 줄 (echo 줄 포함) · valid 판정식
# ──────────────────────────────────────────────
# nc_lines <파일> — CR · # 주석 줄을 뺀 줄 ("<줄 번호>:<내용>")
nc_lines() { tr -d '\r' <"$1" | grep -nvE '^[[:space:]]*#' || true; }
RUN_NC="$(nc_lines "$ROOT_DIR/$RUN_SH")"

# valid_conds — `VALID=true` 줄마다 그 앞의 가장 가까운 `if`(또는 elif) … `then` 조건을 한 줄로: "<VALID 줄 번호>:<조건>"
#   조건을 못 찾으면 "<줄 번호>:<없음>"
VALID_CONDS="$(printf '%s\n' "$RUN_NC" | awk '
  {
    ln = $0; sub(/:.*/, "", ln)
    body = $0; sub(/^[0-9]+:/, "", body)
    started = 0
  }
  body ~ /^[[:space:]]*(if|elif)[[:space:]]/ { buf = body; open = 1; started = 1 }
  open && !started { buf = buf " " body }
  open && body ~ /(^|[;[:space:]])then([[:space:]]|;|$)/ { cond = buf; open = 0 }
  body ~ /(^|[;[:space:]])VALID=true([[:space:];]|$)/ { print ln ":" (cond == "" ? "<없음>" : cond) }
')"
N_VALID="$(count_lines "$VALID_CONDS")"
# cond_hits <정규식> — 조건에 그 정규식(대소문자 무시)이 든 VALID 줄 번호 (쉼표)
cond_hits() { printf '%s\n' "$VALID_CONDS" | grep -iE -- "$1" | cut -d: -f1 | paste -sd',' - || true; }
NOCOND="$(printf '%s\n' "$VALID_CONDS" | grep -F ':<없음>' | cut -d: -f1 | paste -sd',' - || true)"

# ──────────────────────────────────────────────
# 행 #55 (정적): dropped > 0 이면 회차를 유효로 둔 채 경고한다 — 경고 분기 · valid 판정식에 dropped 없음
# ──────────────────────────────────────────────
WARN55="$(printf '%s\n' "$RUN_NC" | grep -F '경고' | grep -F 'dropped_iterations' | cut -d: -f1 | paste -sd',' - || true)"
COND55="$(cond_hits 'dropped')"
BAD55=()
[ "${N_VALID:-0}" -ge 1 ] || BAD55+=("VALID=true 줄 없음")
[ -z "$NOCOND" ] || BAD55+=("if … then 조건을 못 찾은 VALID=true 줄 $NOCOND")
[ -z "$COND55" ] || BAD55+=("valid 판정식에 dropped (VALID=true 줄 $COND55)")
[ -n "$WARN55" ] || BAD55+=("'경고' 와 'dropped_iterations' 가 함께 든 줄 없음")
if [ "${#BAD55[@]}" = "0" ]; then
  pass 55 "(정적) dropped 경고 줄 $WARN55 · valid 판정식 ${N_VALID}곳에 dropped 없음"
else
  fail 55 "dropped > 0 이면 회차를 유효로 둔 채 경고한다 (정적 부분)" \
    "run_experiment.sh 주석 아닌 줄: '경고' + 'dropped_iterations' 줄 ≥ 1 · VALID=true 의 if 조건 ≥ 1곳 · 조건에 'dropped'(대소문자 무시) 0" \
    "$(printf '%s / ' "${BAD55[@]}" | sed 's# / $##') · 판정식: $(printf '%s' "$VALID_CONDS" | tr '\n' ' ' | cut -c1-240)"
fi

# ──────────────────────────────────────────────
# 행 #56 (정적): 1561 등식이 어긋나면 회차에 기록하고 경고한다 — 키 · valid 판정식에 없음 · 불일치 경고 분기
# ──────────────────────────────────────────────
# 키 패턴의 [\]? = 백슬래시 0–1개 (bash 문자열 안의 \"…\" 와 printf 의 "…" 둘 다. Git Bash grep 3.0 은 \\? 를 읽지 못한다)
KEY56="$(printf '%s\n' "$RUN_NC" | grep -E '"votes_1561_consistent[\]?"[[:space:]]*:' | cut -d: -f1 | paste -sd',' - || true)"
WARN56="$(printf '%s\n' "$RUN_NC" | grep -F '경고' | grep -F 'votes_1561_consistent' | cut -d: -f1 | paste -sd',' - || true)"
COND56="$(cond_hits 'consistent|1561')"
BAD56=()
[ -n "$KEY56" ] || BAD56+=("runs[] 키 \"votes_1561_consistent\": 를 쓰는 줄 없음")
[ "${N_VALID:-0}" -ge 1 ] || BAD56+=("VALID=true 줄 없음")
[ -z "$COND56" ] || BAD56+=("valid 판정식에 등식 값 (VALID=true 줄 $COND56)")
[ -n "$WARN56" ] || BAD56+=("'경고' 와 'votes_1561_consistent' 가 함께 든 줄 없음")
if [ "${#BAD56[@]}" = "0" ]; then
  pass 56 "(정적) runs[] 키 votes_1561_consistent(줄 $KEY56) · 불일치 경고 줄 $WARN56 · valid 판정식 ${N_VALID}곳에 등식 값 없음"
else
  fail 56 "1561 등식이 어긋나면 회차에 기록하고 경고한다 (정적 부분)" \
    "run_experiment.sh 주석 아닌 줄: runs[] 키 \"votes_1561_consistent\": · '경고' + 'votes_1561_consistent' 줄 ≥ 1 · VALID=true 의 if 조건에 'consistent' · '1561'(대소문자 무시) 0" \
    "$(printf '%s / ' "${BAD56[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 #57: 본 측정 카드 항목은 checked=true · sha256 — 정적으로만 (한계: 이 머신은 본 측정이 늘 거부되어 실행 확인 불가)
# ──────────────────────────────────────────────
CS57="$(printf '%s\n' "$RUN_NC" | grep -E '(^|[^A-Za-z0-9_])card_state([[:space:]]|"|$)' | cut -d: -f1 | paste -sd',' - || true)"
KEY57="$(printf '%s\n' "$RUN_NC" | grep -E '"card[\]?"[[:space:]]*:' | cut -d: -f1 | paste -sd',' - || true)"
CT57="$(printf '%s\n' "$RUN_NC" | grep -iE 'checked' | grep -E '(^|[^A-Za-z0-9_])true([^A-Za-z0-9_]|$)' | cut -d: -f1 | paste -sd',' - || true)"
CF57="$(printf '%s\n' "$RUN_NC" | grep -iE 'checked' | grep -E '(^|[^A-Za-z0-9_])false([^A-Za-z0-9_]|$)' | cut -d: -f1 | paste -sd',' - || true)"
SH57="$(printf '%s\n' "$RUN_NC" | grep -F 'sha256sum' | grep -iE 'card' | cut -d: -f1 | paste -sd',' - || true)"
BAD57=()
[ -n "$CS57" ] || BAD57+=("card_state 호출 없음")
[ -n "$KEY57" ] || BAD57+=("manifest 키 \"card\": 없음")
[ -n "$CT57" ] || BAD57+=("'checked' 와 true 가 같은 줄 없음")
[ -n "$CF57" ] || BAD57+=("'checked' 와 false 가 같은 줄 없음")
[ -n "$SH57" ] || BAD57+=("sha256sum 과 'card' 가 같은 줄 없음")
if [ "${#BAD57[@]}" = "0" ]; then
  pass 57 "(정적 · 한계) card_state 줄 $CS57 · \"card\" 줄 $KEY57 · checked+true 줄 $CT57 · checked+false 줄 $CF57 · card sha256sum 줄 $SH57"
else
  fail 57 "본 측정 카드 항목은 checked=true · sha256 (정적 확인만 — 한계)" \
    "run_experiment.sh 주석 아닌 줄: card_state 호출 · manifest 키 \"card\": · 'checked'+true 줄 · 'checked'+false 줄 · sha256sum+'card' 줄 각 ≥ 1" \
    "$(printf '%s / ' "${BAD57[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 #58: 부하 구간 밖이라 버린 투표 반복을 센다 — Counter 정의 · 분기에서 add 뒤 return · 요약 최상위 키 · 틀린 주석 없음
# ──────────────────────────────────────────────
JS58="$ROOT_DIR/$MIXED_JS"
# 주석 아닌 줄 ("<줄 번호>:<내용>") — // · /* · * 로 시작하는 줄 제외, 줄 끝 주석은 공백 뒤 // 부터 지운다
JS_NC="$(tr -d '\r' <"$JS58" | grep -nvE '^[[:space:]]*(//|/\*|\*)' | sed -E 's#[[:space:]]//.*$##' || true)"

# (a) Counter 정의 — 변수 이름을 뽑는다
DEF58="$(printf '%s\n' "$JS_NC" | grep -E "(const|let|var)[[:space:]]+[A-Za-z_\$][A-Za-z0-9_\$]*[[:space:]]*=[[:space:]]*new[[:space:]]+Counter\([[:space:]]*[\"']load_out_of_range[\"'][[:space:]]*\)" || true)"
N_DEF58="$(count_lines "$DEF58")"
VAR58=""
[ "$N_DEF58" != "1" ] || VAR58="$(printf '%s' "$DEF58" | sed -E "s#^[0-9]+:.*(const|let|var)[[:space:]]+([A-Za-z_\$][A-Za-z0-9_\$]*)[[:space:]]*=.*#\2#")"

# (b) 분기 — if (user > LOAD_USER_END) 줄부터 처음 return 이 나오는 줄까지 (최대 6줄)
BRL58="$(printf '%s\n' "$JS_NC" | grep -E 'if[[:space:]]*\([[:space:]]*user[[:space:]]*>[[:space:]]*LOAD_USER_END[[:space:]]*\)' | head -1 | cut -d: -f1 || true)"
BR58=""
RETL58=""
if [ -n "$BRL58" ]; then
  # "<return 줄 번호 또는 빈칸>|<이어 붙인 분기>"
  BR_JOIN58="$(printf '%s\n' "$JS_NC" | awk -v s="$BRL58" '
    {
      ln = $0; sub(/:.*/, "", ln); ln += 0
      body = $0; sub(/^[0-9]+:/, "", body)
    }
    ln >= s && ln <= s + 5 && !done {
      buf = buf " " body
      if (body ~ /(^|[^A-Za-z0-9_$])return([^A-Za-z0-9_$]|$)/) { ret = ln; done = 1 }
    }
    END { print ret "|" buf }
  ')"
  RETL58="${BR_JOIN58%%|*}"
  BR58="${BR_JOIN58#*|}"
fi
# return 앞부분에 <이름>.add( 가 있는가
BEFORE_RET58="$(printf '%s' "$BR58" | awk '{ i = match($0, /(^|[^A-Za-z0-9_$])return([^A-Za-z0-9_$]|$)/); print (i > 0 ? substr($0, 1, i) : "") }')"
ADD58=""
if [ -n "$VAR58" ] && printf '%s' "$BEFORE_RET58" | grep -qF -- "$VAR58.add("; then ADD58=1; fi

# (c) handleSummary 의 최상위 키 — smoke: 와 같은 들여쓰기 · 같은 객체 안
KEY58="$(tr -d '\r' <"$JS58" | awk '
  /^export function handleSummary/ { inside = 1; next }
  inside && /^}/ { inside = 0 }
  !inside { next }
  /^[[:space:]]*(\/\/|\/\*|\*)/ { next }
  ind == "" && match($0, /^[[:space:]]*smoke[[:space:]]*:/) { m = $0; sub(/[^[:space:]].*$/, "", m); ind = length(m); inobj = 1; next }
  inobj && $0 !~ /^[[:space:]]*$/ {
    lead = $0; sub(/[^[:space:]].*$/, "", lead)
    if (length(lead) < ind) { inobj = 0; next }
    if (length(lead) == ind && $0 ~ /^[[:space:]]*("load_out_of_range"|load_out_of_range)[[:space:]]*:/) print NR
  }
' | paste -sd',' - || true)"

# (d) 분기 줄(원문 — 주석 포함)에 틀린 주석 "일어나지 않는다" 가 없다
STALE58=""
if [ -n "$BRL58" ]; then
  END58="${RETL58:-$((BRL58 + 5))}"
  STALE58="$(tr -d '\r' <"$JS58" | awk -v s="$BRL58" -v e="$END58" 'NR >= s && NR <= e && index($0, "일어나지 않는다") { print NR }' | paste -sd',' - || true)"
fi

BAD58=()
[ "$N_DEF58" = "1" ] || BAD58+=("new Counter(\"load_out_of_range\") 를 변수에 담는 정의 ${N_DEF58}개 (기대 1)")
if [ -z "$BRL58" ]; then
  BAD58+=("if (user > LOAD_USER_END) 분기 없음")
else
  [ -n "$RETL58" ] || BAD58+=("분기(줄 $BRL58)부터 6줄 안에 return 없음")
  [ -n "$ADD58" ] || BAD58+=("분기(줄 $BRL58–${RETL58:-?})의 return 앞에 '${VAR58:-<Counter 변수>}.add(' 없음 — 분기: '$(printf '%s' "$BR58" | sed -E 's/^[[:space:]]+//' | cut -c1-160)'")
  [ -z "$STALE58" ] || BAD58+=("분기 줄 $STALE58 에 '일어나지 않는다'")
fi
[ -n "$KEY58" ] || BAD58+=("handleSummary 최상위(smoke: 와 같은 들여쓰기 · 같은 객체)에 load_out_of_range: 없음")
if [ "${#BAD58[@]}" = "0" ]; then
  pass 58 "Counter 정의 $(printf '%s' "$DEF58" | cut -d: -f1) ($VAR58) · 분기 줄 $BRL58–$RETL58 에서 $VAR58.add( 뒤 return · handleSummary 최상위 키 줄 $KEY58 · '일어나지 않는다' 없음"
else
  fail 58 "부하 구간 밖이라 버린 투표 반복을 센다" \
    "$MIXED_JS 주석 아닌 줄: new Counter(\"load_out_of_range\") 정의 1개 · if (user > LOAD_USER_END) 분기에서 return 앞에 <그 변수>.add( · handleSummary 최상위 키 load_out_of_range · 분기 줄에 '일어나지 않는다' 없음" \
    "$(printf '%s / ' "${BAD58[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 #20: 새 k6 · md · list 는 LF 체크아웃
# ──────────────────────────────────────────────
ATTR20_PATHS=(perf/k6/mixed_1561.js perf/README.md perf/bases/E0.list)
ATTR20="$(cd "$ROOT_DIR" && git check-attr eol -- "${ATTR20_PATHS[@]}" 2>&1 | tr -d '\r' || true)"
BAD20=()
for p in "${ATTR20_PATHS[@]}"; do
  line="$(printf '%s\n' "$ATTR20" | grep -F "$p: eol: " | head -1 || true)"
  [ "$line" = "$p: eol: lf" ] || BAD20+=("${line:-$p: 출력 없음}")
done
if [ "${#BAD20[@]}" = "0" ]; then
  pass 20 "git check-attr eol — ${ATTR20_PATHS[*]} 셋 다 eol: lf"
else
  fail 20 "새 k6 · md · list 는 LF 체크아웃" \
    "git check-attr eol -- ${ATTR20_PATHS[*]} → 셋 다 'eol: lf'" \
    "$(printf '%s / ' "${BAD20[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 #21: LF 고정 대상 index 에 CRLF 없음
# ──────────────────────────────────────────────
EOL21="$(cd "$ROOT_DIR" && git ls-files --eol -- '*.js' '*.md' '*.list' 2>&1 | tr -d '\r' || true)"
CRLF21="$(printf '%s\n' "$EOL21" | grep -E '(^|[[:space:]])i/crlf([[:space:]]|$)' || true)"
N_CRLF21="$(count_lines "$CRLF21")"
N_ALL21="$(count_lines "$EOL21")"
if [ "$N_CRLF21" = "0" ] && [ "${N_ALL21:-0}" -ge 1 ]; then
  pass 21 "git ls-files --eol -- '*.js' '*.md' '*.list' — ${N_ALL21}개 중 i/crlf 0"
else
  fail 21 "LF 고정 대상 index 에 CRLF 없음" \
    "git ls-files --eol -- '*.js' '*.md' '*.list' 의 i/crlf 0줄 (대상 ≥ 1)" \
    "대상 ${N_ALL21}개 · i/crlf ${N_CRLF21}줄: $(printf '%s' "$CRLF21" | awk '{print $NF}' | head -5 | paste -sd',' -)"
fi

# ──────────────────────────────────────────────
# 행 #22: mixed_1561.js 에 원격 import · 호스트 절대 경로 없음 (패턴 출처: prep4_static.sh S8 · S10)
# ──────────────────────────────────────────────
SQ="'"
S10_PATTERNS=(
  '(^|[^A-Za-z0-9_])[A-Za-z]:[\\/]'
  "(^|[[:space:]=\"$SQ])/[a-z]/"
  '/Users/'
  '/home/'
)
# strip_urls <파일> — CR 을 빼고 URL(스킴 2자 이상 + "://")을 <URL> 로 바꾼다 (출처: prep3_static.sh)
strip_urls() { tr -d '\r' <"$1" | sed -E "s#[A-Za-z][A-Za-z0-9+.-]+://[^[:space:]\"$SQ<>\`]*#<URL>#g"; }

if [ ! -f "$ROOT_DIR/$MIXED_JS" ]; then
  fail 22 "mixed_1561.js 에 원격 import · 호스트 절대 경로 없음" "$MIXED_JS 존재 · 원격 import 0 · 절대 경로 0" "파일 없음"
else
  CODE22="$(tr -d '\r' <"$ROOT_DIR/$MIXED_JS" | grep -vE '^[[:space:]]*(//|/\*|\*)' || true)"
  IMPORT22="$(printf '%s\n' "$CODE22" | grep -nE "import[^;]*[\"'\`]https?://" | head -3 | paste -sd',' - || true)"
  PATH22=()
  for pat in "${S10_PATTERNS[@]}"; do
    hits="$(strip_urls "$ROOT_DIR/$MIXED_JS" | LC_ALL=C grep -nE -- "$pat" | head -3 | paste -sd',' - || true)"
    [ -z "$hits" ] || PATH22+=("패턴 '$pat': $hits")
  done
  if [ -z "$IMPORT22" ] && [ "${#PATH22[@]}" = "0" ]; then
    pass 22 "$MIXED_JS — 원격 import 0 (주석 줄 제외) · 드라이브 문자 · /<드라이브>/ · /Users/ · /home/ 0 (URL 제외)"
  else
    fail 22 "mixed_1561.js 에 원격 import · 호스트 절대 경로 없음" \
      "주석 줄을 뺀 $MIXED_JS 에 import … \"http(s)://\" 0 · URL 을 뺀 전 줄에 절대 경로 패턴 0" \
      "원격 import: ${IMPORT22:-0} · 절대 경로: $(printf '%s / ' ${PATH22[@]+"${PATH22[@]}"} | sed 's# / $##' | cut -c1-300)"
  fi
fi

# ──────────────────────────────────────────────
# 행 #23: 1학기 자산 · 측정 대상 코드 · 읽기 k6 불변
# - START_COMMIT..END_COMMIT 커밋 범위 diff (E7-CODE 기존테스트변경 #63 — PREP-5 수용 커밋으로 고정, 작업 트리 · untracked 비교 제거.
#   뜻 = "PREP-5 가 범위 밖을 건드리지 않았다")
# - 시드 · 템플릿 생성 · E0 기준 목록도 본다 (회차마다 리셋하는 mixed 가 기준 데이터 상태를 바꾸지 않게)
# - (FIX-READ-CONNBURST 기존테스트변경 #27 — perf/k6/ranking.js 를 뺐다. 그 이슈가 첫 반복 시차 · 연결 오류 대기를 더한다.
#    읽기 부하의 실행기 · VU · 시간 · 응답 검사 불변은 perf/checks/fixconnburst_static.sh #14 · #15 가 지킨다)
# ──────────────────────────────────────────────
S23_PATHS=(db k6 docker-compose.yml nginx server/src perf/pg/base.conf perf/docker-compose.perf.yml perf/sql/explain_ranking.sql
           perf/sql/seed_perf.sql perf/scripts/build_template.sh perf/bases/E0.list)
ALL23="$(cd "$ROOT_DIR" && git diff --name-only "$START_COMMIT" "$END_COMMIT" -- "${S23_PATHS[@]}" 2>&1 | tr -d '\r' | sed '/^$/d' || true)"
N23="$(count_lines "$ALL23")"
if [ "$N23" = "0" ]; then
  pass 23 "git diff --name-only $START_COMMIT $END_COMMIT -- ${S23_PATHS[*]} = 0줄"
else
  fail 23 "1학기 자산 · 측정 대상 코드 · 읽기 k6 · 시드 · 템플릿 · E0 기준 불변" \
    "$START_COMMIT..$END_COMMIT 의 ${S23_PATHS[*]} 변경 0줄" \
    "${N23}줄: $(printf '%s' "$ALL23" | paste -sd',' - | cut -c1-240)"
fi

# ──────────────────────────────────────────────
# 행 #24: README §1 에 혼합 사용법 · 기본값 · 키
# ──────────────────────────────────────────────
SECTION1="$(section 1 | tr -d '\r' | sed -E ':a; s/([0-9]),([0-9]{3})/\1\2/; ta')"
S24_WORDS=('--test mixed' 'mixed_1561.js' 'vote_failed' 'lock_wait' 'reflect_lag' 'card.md' 'kbo-' 'FAULT_VOTE_PLAYER' 'FAULT_POLL_URL')
# env 이름|기본값[|smoke 기본값] — 한 줄에 모두 있어야 한다
#   (FIX-MIXED-READRATE 기존테스트변경 #41 — 'RANKING_VUS|20|5' → 랭킹 env 세 줄, 값은 k6 inspect 기본 구성(#1 i1) · SMOKE=1 구성(#3 i3))
R24="$(kv i1 ranking.rate)"
R24S="$(kv i3 ranking.rate)"
V24="?"
V24S="?"
if [[ "$R24" =~ ^[1-9][0-9]*$ ]]; then V24="$((R24 * 5))"; else R24="?"; fi
if [[ "$R24S" =~ ^[1-9][0-9]*$ ]]; then V24S="$((R24S * 5))"; else R24S="?"; fi
S24_DEFAULTS=(
  'VOTE_RATE|200|20'
  "RANKING_RATE|$R24|$R24S"
  "RANKING_PRE_VUS|$V24|$V24S"
  "RANKING_MAX_VUS|$V24|$V24S"
  'PROBE_INTERVAL|1s'
  'POLL_INTERVAL|100ms'
  'PROBE_TIMEOUT|30s|5s'
  'PROBE_PLAYER|806'
  'LOAD_USER_START|200001'
  'LOAD_USER_END|299000'
  'PROBE_USER_START|299001'
  'PROBE_USER_END|300000'
)
MISSING24=()
if [ -z "$SECTION1" ]; then
  MISSING24+=("'## 1.' 절 없음")
else
  for w in "${S24_WORDS[@]}"; do
    printf '%s' "$SECTION1" | grep -qF -- "$w" || MISSING24+=("'$w'")
  done
  for spec in "${S24_DEFAULTS[@]}"; do
    IFS='|' read -r -a toks <<<"$spec"
    lines="$(printf '%s\n' "$SECTION1" | grep -F -- "${toks[0]}" || true)"
    for t in "${toks[@]:1}"; do
      lines="$(printf '%s\n' "$lines" | grep -F -- "$t" || true)"
    done
    [ -n "$lines" ] || MISSING24+=("'${spec//|/ + }' 한 줄")
  done
fi
if [ "${#MISSING24[@]}" = "0" ]; then
  pass 24 "§1 에 ${S24_WORDS[*]} · env 기본값 ${#S24_DEFAULTS[@]}개 모두 있음"
else
  fail 24 "README §1 에 혼합 사용법 · 기본값 · 키" \
    "'## 1.' 절에 ${S24_WORDS[*]} · 줄마다 env 이름 + 기본값(+ smoke 기본값): ${S24_DEFAULTS[*]}" \
    "없음: $(printf '%s ' "${MISSING24[@]}" | cut -c1-500)"
fi

# ──────────────────────────────────────────────
# 행 #25: README §2 에 PREP-5 행
# ──────────────────────────────────────────────
ROW25="$(section 2 | tr -d '\r' | grep -E '^\|' | grep -F 'PREP-5' || true)"
MISSING25=()
if [ -z "$ROW25" ]; then
  MISSING25+=("PREP-5 가 든 표 행 없음")
else
  printf '%s' "$ROW25" | grep -qF 'test_mixed_vote_ranking.js' || MISSING25+=("'test_mixed_vote_ranking.js'")
  printf '%s' "$ROW25" | grep -qF '비교' || MISSING25+=("'비교'")
fi
if [ "${#MISSING25[@]}" = "0" ]; then
  pass 25 "§2 표에 PREP-5 행 · test_mixed_vote_ranking.js · '비교'"
else
  fail 25 "README §2 에 PREP-5 행" \
    "'## 2.' 절 표('|' 로 시작하는 줄)에 PREP-5 · 'test_mixed_vote_ranking.js' · '비교' 가 든 행" \
    "없음: ${MISSING25[*]}"
fi

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "PREP-5 static: 전 행 통과 (#1–#25, #53, #55–#58)"
  exit 0
fi
echo "PREP-5 static: 실패 행 ${FAILED_ROWS[*]}"
exit 1
