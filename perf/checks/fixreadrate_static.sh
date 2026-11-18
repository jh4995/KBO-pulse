#!/usr/bin/env bash
# ──────────────────────────────────────────────
# FIX-MIXED-READRATE 인수 검사 — k6 inspect · run_experiment.sh 정적 · README · 랭킹 보정 결과 폴더 · git
#   (명세표 행 #1–#23, 위치 FRS — 컨테이너는 쓰지 않는다)
#
# 사용법:  bash perf/checks/fixreadrate_static.sh
# 전제:    git 저장소 안에서 실행한다. START_COMMIT · END_COMMIT 이 저장소에 있다. perf/README.md 가 있다.
#          k6 · node · git 이 있다 (k6 inspect 출력 · JSON · README 표 판정을 node 로 한다). 컨테이너는 쓰지 않는다.
# 환경변수 (기본값):
#   START_COMMIT=835231e5c01ca0b4baa5b080b0abf2335e414d55   FIX-MIXED-READRATE 시작 커밋 (행 #10 · #11 · #17 의 비교 기준)
#   END_COMMIT=538c3a5                                      FIX-MIXED-READRATE 수용 커밋 (행 #11 의 비교 끝 · #17 이 읽는 README —
#                                                           E7-CODE 기존테스트변경 #65: 이후 이슈의 정당한 변경(E2 · E4 측정의 perf/pg/E2.conf ·
#                                                           perf/sql/experiments/E4.sql, E7-CODE 의 server/src · README §2 행 등)으로 HEAD 비교가 깨짐,
#                                                           그 이슈의 수용 커밋으로 고정)
#   README_PATH=<저장소>/perf/README.md                    행 #13–#18 · #22 · #23 이 읽는 문서
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 행:   k6 구성   #1 기본 구성 랭킹은 고정 도착률 · #2 SMOKE=1 랭킹 도착률 · #3 도착률은 env 로 바뀐다 · #4 랭킹 VU 는 env 로 바뀐다 ·
#                 #5 pre > max 거부 · #6 pre ≤ max 는 거부 안 함 · #7 잘못된 숫자 거부 · #8 없어진 RANKING_VUS 거부 ·
#                 #9 랭킹만 모드는 투표 · 측정 시나리오가 없다 · #10 랭킹 응답 검사 · limit=5 불변
#       git       #11 측정 대상 경로 · read 부하 · 1학기 자산 불변
#       run_exp   #12 랭킹 dropped 경고는 유효 판정 밖 (정적)
#       README    #13 §1-4 env 표에 랭킹 세 줄 · #14 §1-4 에 RANKING_VUS 를 현재 env 로 쓴 곳 없음 · #15 새 runs 키와 구간 정의 ·
#                 #16 §2 부하 모델 · 구간 변경 행 · #17 §2 기존 행 불변 · #18 랭킹 보정 표의 채택값 = k6 기본값
#       보정 폴더 #19 기준선 조건 · #20 회차마다 dropped 0 · #21 실패 · 500 없음 · #22 postgres CPU 회차 평균 ≤ 140% ·
#                 #23 바로 위 5 단위 값은 기준을 넘는다
#       (#24–#39 · #49 는 perf/checks/fixreadrate_run.sh, #40–#44 는 prep5_* · fixcalib_* 의 기존테스트변경, #45–#48 은 재실행)
#
# ── mixed_1561.js 계약 (이 검사와 fixreadrate_run.sh 가 쓰는 이름 — GREEN 은 이 이름을 그대로 쓴다) ──
#   시나리오 ranking = constant-arrival-rate (timeUnit 1s · duration = DURATION) — 오케 결정 1 (고정 읽기 + 고정 쓰기)
#   __ENV            기본값                          SMOKE=1 기본값                 뜻
#   RANKING_RATE     R (5 의 배수 · ≥ 5 — 보정 확정)  r_s = max(1, ⌈R / 10⌉) (Q6)    랭킹 도착률 (회/초)
#   RANKING_MAX_VUS  RANKING_RATE × 5                같음                            랭킹 시나리오 maxVUs
#   RANKING_PRE_VUS  RANKING_MAX_VUS 와 같은 값       같음                            랭킹 시나리오 preAllocatedVUs (상한만 주면 pre = 상한)
#   RANKING_ONLY     (없음)                          (없음)                          1 이면 시나리오는 ranking 하나뿐 (혼합 워밍업용 — 투표 · 측정 없음)
#     RANKING_RATE · RANKING_PRE_VUS · RANKING_MAX_VUS 는 1 이상의 정수, pre ≤ max — 아니면 초기화 거부
#     (k6 inspect exit≠0, 사유 "mixed_1561: 구성 거부 — …" 에 env 이름 · (pre > max 면) 두 값) (#5 · #7).
#     RANKING_VUS 를 주면 초기화 거부 — 출력에 'RANKING_VUS' 와 대신 쓸 'RANKING_RATE' (#8, 게이트 1 Q4).
#   투표(vote 200/s · pre = max = 1000) · probe(vus 1) 기본 구성은 그대로 (#1).
#   rankingOk 함수 · RANKING_LIMIT · RANKING_URL 정의 줄은 START_COMMIT 과 같은 텍스트 (#10).
#   요약 config 에 ranking_rate · ranking_pre_vus · ranking_max_vus (ranking_vus 키 없음 — fixreadrate_run #32).
#
# ── run_experiment.sh 계약 (#12 정적 — fixreadrate_run.sh 가 실행으로 본다) ──
#   mixed runs[] 키 vote_dropped_iterations · ranking_dropped_iterations (정수 — 시나리오별), dropped_iterations = k6 합계 (Q5).
#   랭킹 dropped 경고 = 주석 아닌 줄 하나에 '경고' 와 'ranking_dropped_iterations' 를 함께 담는다.
#   회차 valid 는 `if <조건> … then` 다음 줄 `VALID=true` 형식 (prep5_static #55 와 같다) — 그 조건에 'dropped'(대소문자 무시) 0.
#   runs[] 에 excluded_start_s · excluded_end_s (숫자, 초 — 회차 집계 구간에서 뺀 k6 시작 · 끝 구간, Q1 · Q5).
#
# ── README 계약 (GREEN 이 쓰는 위치) ──
#   §1-4 (`### 1-4.` 절) env 표 — 첫 칸에 `RANKING_RATE` · `RANKING_PRE_VUS` · `RANKING_MAX_VUS` 가 든 서로 다른 행.
#     둘째 칸(기본값)에 R(RATE) · R×5(PRE · MAX), 셋째 칸(--smoke 기본값)에 r_s · r_s×5 가 숫자 토큰으로 있다 (#13)
#   §1-4 의 `RANKING_VUS` (#14) — 표 첫 칸에 `RANKING_VUS` 인 행 0, 그리고 '→' · 'FIX-MIXED-READRATE' 가 없는 줄의 'RANKING_VUS' 0
#     (변경 이력 서술 줄만 허용 — FIX-MIXED-CALIB 보정 단락의 실행 명령 줄도 둘 중 하나를 담아야 한다)
#   §1-3 (`### 1-3.` 절) manifest 키 단락 = "`manifest.json` 키" 로 시작하는 줄부터 빈 줄 전까지 — 'excluded_start_s' · 'excluded_end_s' ·
#     '부하 구간' (#15 a)
#   §1-4 manifest(mixed) 단락 = "`manifest.json`(mixed" 로 시작하는 줄부터 빈 줄 전까지 — 'vote_dropped_iterations' ·
#     'ranking_dropped_iterations' (#15 b)
#   §2 (`## 2.` 절 표) — 'FIX-MIXED-READRATE' 가 든 행 정확히 1개 (#16): 숫자 토큰 20 · 'closed' · ('open' 또는 'constant-arrival-rate') ·
#     `<R>/s` · '집계' · 'read'. 그 행에 'FIX-MIXED-CALIB' · '| PREP-5 |' 없음 (fixcalib_static #19 · #21 이 그 문자열로 행을 찾는다).
#     나머지 §2 표 행은 START_COMMIT 의 README 와 같은 텍스트 (#17 — FIX-READ-CONNBURST 행도 뺀다, 그 이슈의 기존테스트변경 #30.
#     E7-CODE 기존테스트변경 #65 — 비교 대상은 현재 README 가 아니라 END_COMMIT:perf/README.md 의 '## 2.' 표 행)
#   §1-4 랭킹 보정 표 (#18 · #22 · #23) — `|` 로 시작하는 줄이 이어진 표 하나. 행마다 랭킹 도착률 `<수>/s` · 판정('채택' 또는 '기각') ·
#     결과 폴더 `perf/results/_smoke/E0/<YYYYMMDDTHHMMSSZ>` 하나. 표 머리 행에 'CPU' 와 '평균' 이 함께 든 칸이 있고, 행의 그 칸에
#     회차 1 · 2 · 3 의 postgres CPU 회차 평균이 `<수>%` 셋으로 있다 (순서대로).
#     '채택' + 폴더가 든 행은 §1-4 전체에서 정확히 1개 · 그 행의 도착률 = R (k6 기본값). 기각 행 중 `<R+5>/s` 인 행이 정확히 1개 (Q3).
#     이 보정 단락 · 표에는 'FIX-MIXED-CALIB' 를 쓰지 않는다 — fixcalib_static #22(기존테스트변경 #44)가 '보정' + 폴더 + 'FIX-MIXED-CALIB'
#     단락을 FIX-MIXED-CALIB 보정 단락으로 읽는다.
#
# ── 보정 결과 폴더 (#19–#23 — 오케 결정 2 · 게이트 1 Q3) ──
#   README 가 인용한 폴더(저장소 기준)를 읽는다. _smoke/ 는 git 에 없어 이 머신에만 있다 — 인용이 없거나 폴더 · manifest.json 이
#   없으면 판정 불가로 실패한다. 판정 기준:
#     #19 manifest: status completed · test mixed · smoke true · base E0 · applies [] · redis_enabled.requested false · git.dirty false ·
#         k6_version 이 lib.sh k6_version_ok 통과 · running_containers 전부 kbo-* · params.mixed.vote_rate 200 · vote_max_vus 1000 ·
#         ranking_rate R · ranking_pre_vus = ranking_max_vus = R×5 · probe_timeout 30s · params.duration 2m · params.warmup 30s ·
#         runs 3개 · 회차마다 excluded_start_s · excluded_end_s 숫자
#     #20 회차마다 vote_dropped_iterations · ranking_dropped_iterations · dropped_iterations = 0
#     #21 회차 요약마다 vote_failed.rate 0 · ranking_failed.rate 0 · vote_status 키 "201" 뿐 · runs[].valid true · votes_1561_consistent true
#     #22 회차마다 run<n>/docker_stats.csv 의 kbo-postgres 행 중 ts ∈ [runs[].started_at, ended_at] 인 cpu_perc 평균 ≤ 140.0 ·
#         README 표의 그 회차 값과 차 ≤ 0.1
#     #23 기각 행(R+5)의 폴더: #19 조건(ranking_rate R+5 · pre = max = (R+5)×5) · 어떤 회차의 CPU 평균 > 140.0 또는 dropped > 0
#
# 주의: #1–#9 는 `k6 inspect [-e K=V …] perf/k6/mixed_1561.js` 의 scenarios 를 node 로 읽는다 (출처: prep5_static.sh inspect).
#         #5 · #7 의 사유는 'mixed_1561: 구성 거부' 뒤 텍스트(스택 위치 앞까지)만 본다. #8 은 inspect 출력 전체에서 찾는다.
#       #10 은 START_COMMIT 의 mixed_1561.js 와 현재 파일에서 `function rankingOk(` 줄부터 첫 칸 '}' 줄까지 · `const RANKING_LIMIT =` 줄 ·
#         `const RANKING_URL =` 줄을 CR 을 지우고 비교한다.
#       #11 은 START_COMMIT..END_COMMIT 커밋 범위 diff (작업 트리 · untracked 는 보지 않는다 — 뜻 = "FIX-MIXED-READRATE 가 범위 밖을
#         건드리지 않았다". E7-CODE 기존테스트변경 #65 — 그 전에는 START_COMMIT 대비 작업 트리 diff + untracked)
#         (perf/k6/ranking.js 는 FIX-READ-CONNBURST 기존테스트변경 #29 로 범위에서 뺐다 — fixconnburst_static.sh #14 · #15 가 본다).
#       #12 는 prep5_static #55 의 valid 판정식 추출(주석 아닌 줄)을 그대로 쓴다.
#       픽스처 · 판정기는 전부 WORK_DIR(mktemp, 저장소 밖)에 둔다.
#
# RED 기록 (구현 전 — mixed_1561.js 랭킹 constant-vus 20/5 · RANKING_* env 없음, run_experiment.sh 시나리오별 dropped 없음,
#           README 미갱신, 랭킹 보정 실행 전):
#       #1–#9 는 랭킹이 constant-vus 라 실패한다 (#5 · #7 · #8 은 env 를 무시해 inspect 가 exit 0).
#       #12 는 '경고' + 'ranking_dropped_iterations' 줄이 없어서, #13–#16 은 README 미갱신으로 실패한다.
#       #18–#23 은 랭킹 보정 표가 없어 판정 불가로 실패한다 (보정 전까지 실패 — 계획 §6).
#       #10 · #11 · #17 은 회귀 · 금지 축 가드라 구조적으로 통과한다.
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../scripts/lib.sh
source "$ROOT_DIR/perf/scripts/lib.sh"

START_COMMIT="${START_COMMIT:-835231e5c01ca0b4baa5b080b0abf2335e414d55}"
END_COMMIT="${END_COMMIT:-538c3a5}"
README_PATH="${README_PATH:-$ROOT_DIR/perf/README.md}"

RUN_SH="perf/scripts/run_experiment.sh"
MIXED_JS="perf/k6/mixed_1561.js"
# 오케 결정 2 — postgres CPU 회차 평균 상한 (%, 한도 200% 의 70%) · README 값과의 허용 차
CPU_LIMIT=140.0
CPU_TOL=0.1
# 보정 실행 구성 (요구 2 · 오케 결정 2) — 투표 200/s · VU 1000 · 워밍업 30s · 회차 2m · 반영 대기 30s
CALIB_VOTE_RATE=200
CALIB_VOTE_MAX=1000
CALIB_DURATION_MS=120000
CALIB_WARMUP_MS=30000
CALIB_PROBE_TIMEOUT_MS=30000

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
# 공용 함수 (출처: perf/checks/prep5_static.sh · fixcalib_static.sh)
# ──────────────────────────────────────────────

# section <번호> — README 의 "## <번호>." 절 본문 (다음 "## " 전까지)
section() { awk -v n="$1" 'index($0, "## " n ".") == 1 { inside = 1; next } /^## / { inside = 0 } inside' "$README_PATH"; }

# subsection <번호> — README 의 "### <번호>." 절 본문 (다음 "## " · "### " 전까지), CR 제거
subsection() { tr -d '\r' <"$README_PATH" | awk -v n="$1" 'index($0, "### " n ".") == 1 { inside = 1; next } /^##+ / { inside = 0 } inside'; }

# paragraph_from <접두어> — stdin 에서 그 접두어로 시작하는 첫 줄부터 빈 줄 전까지
paragraph_from() { awk -v p="$1" 'index($0, p) == 1 { inside = 1 } inside && /^[[:space:]]*$/ { exit } inside'; }

# nocomma — 숫자 사이 천 단위 쉼표를 지운다 (1,000 → 1000)
nocomma() { sed -E ':a; s/([0-9]),([0-9]{3})/\1\2/; ta'; }

# has_num <텍스트> <수> — 텍스트에 그 수가 숫자 토큰으로 있으면 0 (앞뒤가 숫자가 아님)
has_num() { printf '%s' "$1" | grep -qE "(^|[^0-9])$2([^0-9]|$)"; }

# count_lines <문자열> — 빈 문자열이면 0
count_lines() { printf '%s' "$1" | grep -c '' || true; }

# native_path <경로> — Windows(Git Bash)면 cygpath -m (node 는 네이티브 프로그램). Linux 는 그대로
native_path() {
  if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi
}

# run_fn <이름> <명령> [인자...] — stdout → WORK_DIR/<이름>.out, stderr → <이름>.err, 종료 코드 → <이름>.rc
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

# is_int <값> — 양의 정수면 0
is_int() { [[ "${1:-}" =~ ^[1-9][0-9]*$ ]]; }

# inspect <이름> [-e K=V ...] — k6 inspect mixed_1561.js. stdout+stderr → <이름>.out, 종료 코드 → <이름>.rc
#   이어서 scenarios 를 "키=값" 줄로 풀어 <이름>.kv 에 쓴다 (count · names · <시나리오>.<키> — 없으면 '-').
#   inspect 가 실패하면 .kv 는 "count=ERR"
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
      lines.push("names=" + Object.keys(sc).sort().join(","));
      for (const n of ["vote", "ranking", "probe"]) {
        const x = sc[n] || {};
        for (const k of ["executor", "rate", "timeUnit", "duration", "preAllocatedVUs", "maxVUs", "vus"]) {
          lines.push(n + "." + k + "=" + (x[k] === undefined || x[k] === null ? "-" : String(x[k])));
        }
      }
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
    printf 'inspect exit=0 · names=%s · ranking %s rate=%s pre=%s max=%s vus=%s %s' "$(kv "$1" names)" "$(kv "$1" ranking.executor)" \
      "$(kv "$1" ranking.rate)" "$(kv "$1" ranking.preAllocatedVUs)" "$(kv "$1" ranking.maxVUs)" "$(kv "$1" ranking.vus)" "$(kv "$1" ranking.duration)"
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

# rc0_note <이름> — inspect exit 가 0 이 아니면 "inspect exit=<rc>"
rc0_note() { [ "$(rc_of "$1")" = "0" ] || echo "inspect exit=$(rc_of "$1")"; }

# refuse_reason <이름> — inspect 출력에서 'mixed_1561: 구성 거부' 뒤 사유 텍스트 (스택 위치 앞까지 — 따옴표 · 역슬래시에서 끊는다)
refuse_reason() {
  tr -d '\r' <"$WORK_DIR/$1.out" | grep -oE 'mixed_1561: 구성 거부[^"\\]*' | head -n 1 | nocomma || true
}

# join_bad <배열 원소...> — " / " 로 잇는다
join_bad() { printf '%s / ' "$@" | sed 's# / $##'; }

# ──────────────────────────────────────────────
# 기준 구성 — 기본 구성 · SMOKE=1 구성 (#1 · #2 · #13 · #16 · #18 · #19 의 기대값이 여기서 나온다)
# ──────────────────────────────────────────────
inspect base
inspect smoke -e SMOKE=1
R_DEFAULT="$(kv base ranking.rate)"
R_OK=0
if is_int "$R_DEFAULT"; then
  R_OK=1
  R_PRE=$((R_DEFAULT * 5))
  R_SMOKE=$(( (R_DEFAULT + 9) / 10 ))
  [ "$R_SMOKE" -ge 1 ] || R_SMOKE=1
  R_SMOKE_VUS=$((R_SMOKE * 5))
  R_NEXT=$((R_DEFAULT + 5))
else
  R_PRE="?" R_SMOKE="?" R_SMOKE_VUS="?" R_NEXT="?"
fi
R_NOTE="k6 inspect 기본 구성의 ranking.rate 를 정수로 못 읽음 ($(inspect_note base))"

# ──────────────────────────────────────────────
# 행 #1: 기본 구성 랭킹은 고정 도착률
# ──────────────────────────────────────────────
BAD1="$(rc0_note base) $(expect_kv base ranking.executor=constant-arrival-rate ranking.timeUnit=1s ranking.duration=2m0s \
  vote.executor=constant-arrival-rate vote.rate=200 vote.preAllocatedVUs=1000 vote.maxVUs=1000 probe.vus=1)"
if [ "$R_OK" = "1" ]; then
  [ $((R_DEFAULT % 5)) = "0" ] && [ "$R_DEFAULT" -ge 5 ] || BAD1="$BAD1 ranking.rate=$R_DEFAULT(기대 5 의 배수 · ≥ 5)"
  BAD1="$BAD1 $(expect_kv base ranking.preAllocatedVUs="$R_PRE" ranking.maxVUs="$R_PRE")"
else
  BAD1="$BAD1 ranking.rate=${R_DEFAULT:-없음}(기대 정수 · 5 의 배수 · ≥ 5)"
fi
BAD1="$(printf '%s' "$BAD1" | sed -E 's/^ +//; s/ +/ /g')"
if [ -z "${BAD1// /}" ]; then
  pass 1 "k6 inspect $MIXED_JS — ranking constant-arrival-rate $R_DEFAULT/1s · pre $R_PRE · max $R_PRE · 2m0s / vote 200 · 1000 · 1000 / probe vus 1"
else
  fail 1 "기본 구성 랭킹은 고정 도착률" \
    "k6 inspect exit 0 · ranking: constant-arrival-rate · timeUnit 1s · 2m0s · rate R(정수, ≥ 5, 5 의 배수) · preAllocatedVUs = maxVUs = R × 5 / vote: constant-arrival-rate 200 · 1000 · 1000 / probe vus 1" \
    "$BAD1 · $(inspect_note base)"
fi

# ──────────────────────────────────────────────
# 행 #2: SMOKE=1 랭킹 도착률 (r_s = max(1, ⌈R/10⌉))
# ──────────────────────────────────────────────
if [ "$R_OK" != "1" ]; then
  fail 2 "SMOKE=1 랭킹 도착률" \
    "k6 inspect -e SMOKE=1 → ranking constant-arrival-rate · rate max(1, ⌈R/10⌉) · pre = max = rate × 5 · 10s" \
    "$R_NOTE · SMOKE=1: $(inspect_note smoke)"
else
  BAD2="$(rc0_note smoke) $(expect_kv smoke ranking.executor=constant-arrival-rate ranking.rate="$R_SMOKE" \
    ranking.preAllocatedVUs="$R_SMOKE_VUS" ranking.maxVUs="$R_SMOKE_VUS" ranking.duration=10s)"
  if [ -z "${BAD2// /}" ]; then
    pass 2 "k6 inspect -e SMOKE=1 — ranking constant-arrival-rate $R_SMOKE/s (R=$R_DEFAULT) · pre $R_SMOKE_VUS · max $R_SMOKE_VUS · 10s"
  else
    fail 2 "SMOKE=1 랭킹 도착률" \
      "k6 inspect -e SMOKE=1 → exit 0 · ranking constant-arrival-rate · rate $R_SMOKE (= max(1, ⌈$R_DEFAULT/10⌉)) · pre = max = $R_SMOKE_VUS · 10s" \
      "${BAD2# } · $(inspect_note smoke)"
  fi
fi

# ──────────────────────────────────────────────
# 행 #3: 도착률은 env 로 바뀐다 (양방향-남김 — #8 이 짝)
# ──────────────────────────────────────────────
inspect i3 -e RANKING_RATE=7
BAD3="$(rc0_note i3) $(expect_kv i3 ranking.executor=constant-arrival-rate ranking.rate=7 ranking.preAllocatedVUs=35 ranking.maxVUs=35)"
if [ -z "${BAD3// /}" ]; then
  pass 3 "k6 inspect -e RANKING_RATE=7 — ranking rate 7 · pre 35 · max 35"
else
  fail 3 "도착률은 env 로 바뀐다" \
    "k6 inspect -e RANKING_RATE=7 → exit 0 · ranking constant-arrival-rate · rate 7 · preAllocatedVUs 35 · maxVUs 35" \
    "${BAD3# } · $(inspect_note i3)"
fi

# ──────────────────────────────────────────────
# 행 #4: 랭킹 VU 는 env 로 바뀐다 — (a) PRE=3 MAX=9 (b) MAX=9 만
# ──────────────────────────────────────────────
inspect i4a -e RANKING_PRE_VUS=3 -e RANKING_MAX_VUS=9
inspect i4b -e RANKING_MAX_VUS=9
BAD4=()
B4A="$(rc0_note i4a) $(expect_kv i4a ranking.executor=constant-arrival-rate ranking.preAllocatedVUs=3 ranking.maxVUs=9)"
B4B="$(rc0_note i4b) $(expect_kv i4b ranking.executor=constant-arrival-rate ranking.preAllocatedVUs=9 ranking.maxVUs=9)"
[ -z "${B4A// /}" ] || BAD4+=("(a) PRE=3 MAX=9: ${B4A# } · $(inspect_note i4a)")
[ -z "${B4B// /}" ] || BAD4+=("(b) MAX=9: ${B4B# } · $(inspect_note i4b)")
if [ "${#BAD4[@]}" = "0" ]; then
  pass 4 "(a) RANKING_PRE_VUS=3 RANKING_MAX_VUS=9 → 3/9 / (b) RANKING_MAX_VUS=9 → 9/9"
else
  fail 4 "랭킹 VU 는 env 로 바뀐다" \
    "(a) -e RANKING_PRE_VUS=3 -e RANKING_MAX_VUS=9 → pre 3 · max 9 / (b) -e RANKING_MAX_VUS=9 → pre 9 · max 9 (둘 다 exit 0 · constant-arrival-rate)" \
    "$(join_bad "${BAD4[@]}")"
fi

# ──────────────────────────────────────────────
# 행 #5: pre > max 거부 (양방향-거름 — #6 이 짝)
# ──────────────────────────────────────────────
inspect i5 -e RANKING_PRE_VUS=10 -e RANKING_MAX_VUS=9
WHY5="$(refuse_reason i5)"
BAD5=()
[ "$(rc_of i5)" != "0" ] || BAD5+=("inspect exit 0 (거부 안 함)")
[ -n "$WHY5" ] || BAD5+=("출력에 'mixed_1561: 구성 거부' 없음")
if [ -n "$WHY5" ]; then
  printf '%s' "$WHY5" | grep -qF 'RANKING_PRE_VUS' || BAD5+=("사유에 RANKING_PRE_VUS 없음")
  has_num "$WHY5" 10 || BAD5+=("사유에 10 없음")
  has_num "$WHY5" 9 || BAD5+=("사유에 9 없음")
fi
if [ "${#BAD5[@]}" = "0" ]; then
  pass 5 "k6 inspect -e RANKING_PRE_VUS=10 -e RANKING_MAX_VUS=9 → exit=$(rc_of i5) · '$(printf '%s' "$WHY5" | cut -c1-200)'"
else
  fail 5 "pre > max 거부" \
    "k6 inspect -e RANKING_PRE_VUS=10 -e RANKING_MAX_VUS=9 → exit≠0 · 'mixed_1561: 구성 거부' 사유(스택 앞)에 'RANKING_PRE_VUS' · 숫자 10 · 9" \
    "$(join_bad "${BAD5[@]}") · $(inspect_note i5)"
fi

# ──────────────────────────────────────────────
# 행 #6: pre ≤ max 는 거부하지 않음 (#5 의 짝)
# ──────────────────────────────────────────────
inspect i6 -e RANKING_PRE_VUS=9 -e RANKING_MAX_VUS=9
BAD6="$(rc0_note i6) $(expect_kv i6 ranking.executor=constant-arrival-rate ranking.preAllocatedVUs=9 ranking.maxVUs=9)"
if [ -z "${BAD6// /}" ]; then
  pass 6 "k6 inspect -e RANKING_PRE_VUS=9 -e RANKING_MAX_VUS=9 → exit 0 · 9/9"
else
  fail 6 "pre ≤ max 는 거부하지 않음" \
    "k6 inspect -e RANKING_PRE_VUS=9 -e RANKING_MAX_VUS=9 → exit 0 · ranking constant-arrival-rate · pre 9 · max 9" \
    "${BAD6# } · $(inspect_note i6)"
fi

# ──────────────────────────────────────────────
# 행 #7: 잘못된 숫자 거부 — RANKING_RATE=0 · RANKING_RATE=abc · RANKING_MAX_VUS=0
# ──────────────────────────────────────────────
inspect i7a -e RANKING_RATE=0
inspect i7b -e RANKING_RATE=abc
inspect i7c -e RANKING_MAX_VUS=0
BAD7=()
for pair in "i7a|RANKING_RATE|0" "i7b|RANKING_RATE|abc" "i7c|RANKING_MAX_VUS|0"; do
  IFS='|' read -r c envn val <<<"$pair"
  why="$(refuse_reason "$c")"
  { [ "$(rc_of "$c")" != "0" ] && printf '%s' "$why" | grep -qF -- "$envn"; } \
    || BAD7+=("$envn=$val: 사유='$(printf '%s' "$why" | cut -c1-160)' · $(inspect_note "$c")")
done
if [ "${#BAD7[@]}" = "0" ]; then
  pass 7 "RANKING_RATE=0 · RANKING_RATE=abc · RANKING_MAX_VUS=0 → 모두 exit≠0 · 사유에 그 env 이름"
else
  fail 7 "잘못된 숫자 거부" \
    "-e RANKING_RATE=0 · -e RANKING_RATE=abc · -e RANKING_MAX_VUS=0 → 모두 exit≠0 · 'mixed_1561: 구성 거부' 사유에 그 env 이름" \
    "$(join_bad "${BAD7[@]}")"
fi

# ──────────────────────────────────────────────
# 행 #8: 없어진 RANKING_VUS 는 거부 (양방향-거름 — #3 이 짝)
# ──────────────────────────────────────────────
inspect i8 -e RANKING_VUS=20
OUT8="$(tr -d '\r' <"$WORK_DIR/i8.out")"
BAD8=()
[ "$(rc_of i8)" != "0" ] || BAD8+=("inspect exit 0 (거부 안 함)")
printf '%s' "$OUT8" | grep -qF 'RANKING_VUS' || BAD8+=("출력에 RANKING_VUS 없음")
printf '%s' "$OUT8" | grep -qF 'RANKING_RATE' || BAD8+=("출력에 RANKING_RATE 없음")
if [ "${#BAD8[@]}" = "0" ]; then
  pass 8 "k6 inspect -e RANKING_VUS=20 → exit=$(rc_of i8) · '$(refuse_reason i8 | cut -c1-200)'"
else
  fail 8 "없어진 RANKING_VUS 는 거부" \
    "k6 inspect -e RANKING_VUS=20 → exit≠0 · 출력에 'RANKING_VUS' 와 'RANKING_RATE'" \
    "$(join_bad "${BAD8[@]}") · $(inspect_note i8)"
fi

# ──────────────────────────────────────────────
# 행 #9: 랭킹만 모드는 투표 · 측정 시나리오가 없다
# ──────────────────────────────────────────────
inspect i9 -e RANKING_ONLY=1 -e RANKING_RATE=7
BAD9="$(rc0_note i9) $(expect_kv i9 count=1 names=ranking ranking.executor=constant-arrival-rate ranking.rate=7 \
  ranking.preAllocatedVUs=35 ranking.maxVUs=35)"
if [ -z "${BAD9// /}" ]; then
  pass 9 "k6 inspect -e RANKING_ONLY=1 -e RANKING_RATE=7 — 시나리오 ranking 하나 · constant-arrival-rate 7 · pre 35 · max 35"
else
  fail 9 "랭킹만 모드는 투표 · 측정 시나리오가 없다" \
    "k6 inspect -e RANKING_ONLY=1 -e RANKING_RATE=7 → exit 0 · 시나리오 1개 'ranking' · constant-arrival-rate · rate 7 · pre 35 · max 35" \
    "${BAD9# } · $(inspect_note i9)"
fi

# ──────────────────────────────────────────────
# 행 #10: 랭킹 응답 검사 · limit=5 불변 (START_COMMIT 의 mixed_1561.js 와 같은 텍스트)
# ──────────────────────────────────────────────
# ranking_parts — stdin(mixed_1561.js) 에서 rankingOk 본문 · RANKING_LIMIT · RANKING_URL 정의 줄 (CR 제거)
ranking_parts() {
  tr -d '\r' | awk '
    /^function rankingOk\(/ { inside = 1 }
    inside { print; if ($0 ~ /^\}/) inside = 0; next }
    /^const RANKING_LIMIT = / || /^const RANKING_URL = / { print }
  '
}
OLD10="$(cd "$ROOT_DIR" && git show "$START_COMMIT:$MIXED_JS" 2>/dev/null | ranking_parts || true)"
NEW10="$(ranking_parts <"$ROOT_DIR/$MIXED_JS")"
if [ -n "$OLD10" ] && [ "$OLD10" = "$NEW10" ]; then
  pass 10 "rankingOk 본문 · RANKING_LIMIT · RANKING_URL 줄 $(count_lines "$NEW10")줄 = $START_COMMIT 의 텍스트"
else
  fail 10 "랭킹 응답 검사 · limit=5 불변" \
    "$MIXED_JS 의 rankingOk 본문 · 'const RANKING_LIMIT =' · 'const RANKING_URL =' 줄이 $START_COMMIT 과 같은 텍스트" \
    "START $(count_lines "$OLD10")줄 · 현재 $(count_lines "$NEW10")줄 · 다른 줄: $(diff <(printf '%s\n' "$OLD10") <(printf '%s\n' "$NEW10") | grep -E '^[<>]' | head -3 | paste -sd'/' - | cut -c1-240 || true)"
fi

# ──────────────────────────────────────────────
# 행 #11: 측정 대상 경로 · read 부하 · 1학기 자산 불변 (START_COMMIT..END_COMMIT 커밋 범위 diff)
#   (E7-CODE 기존테스트변경 #65 — FIX-MIXED-READRATE 수용 커밋으로 고정, 작업 트리 · untracked 비교 제거)
#   (FIX-READ-CONNBURST 기존테스트변경 #29 — perf/k6/ranking.js 를 뺐다. 그 이슈가 첫 반복 시차 · 연결 오류 대기를 더한다.
#    읽기 부하의 실행기 · VU · 시간 · 응답 검사 불변은 perf/checks/fixconnburst_static.sh #14 · #15 가 지킨다)
# ──────────────────────────────────────────────
S11_PATHS=(server/src db k6 docker-compose.yml nginx perf/pg perf/sql perf/bases perf/docker-compose.perf.yml)
ALL11="$(cd "$ROOT_DIR" && git diff --name-only "$START_COMMIT" "$END_COMMIT" -- "${S11_PATHS[@]}" 2>&1 | tr -d '\r' | sed '/^$/d' || true)"
N11="$(count_lines "$ALL11")"
if [ "$N11" = "0" ]; then
  pass 11 "git diff --name-only $START_COMMIT $END_COMMIT -- ${S11_PATHS[*]} = 0줄"
else
  fail 11 "측정 대상 경로 · read 부하 · 1학기 자산 불변" \
    "$START_COMMIT..$END_COMMIT 의 ${S11_PATHS[*]} 변경 0줄" \
    "${N11}줄: $(printf '%s' "$ALL11" | paste -sd',' - | cut -c1-240)"
fi

# ──────────────────────────────────────────────
# 행 #12: 랭킹 dropped 경고는 유효 판정 밖 (정적 — 출처: prep5_static.sh #55)
# ──────────────────────────────────────────────
# nc_lines <파일> — CR · # 주석 줄을 뺀 줄 ("<줄 번호>:<내용>")
nc_lines() { tr -d '\r' <"$1" | grep -nvE '^[[:space:]]*#' || true; }
RUN_NC="$(nc_lines "$ROOT_DIR/$RUN_SH")"
# VALID_CONDS — `VALID=true` 줄마다 그 앞의 가장 가까운 `if`(또는 elif) … `then` 조건: "<VALID 줄 번호>:<조건>" (못 찾으면 <없음>)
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
NOCOND12="$(printf '%s\n' "$VALID_CONDS" | grep -F ':<없음>' | cut -d: -f1 | paste -sd',' - || true)"
COND12="$(printf '%s\n' "$VALID_CONDS" | grep -iE 'dropped' | cut -d: -f1 | paste -sd',' - || true)"
WARN12="$(printf '%s\n' "$RUN_NC" | grep -F '경고' | grep -F 'ranking_dropped_iterations' | cut -d: -f1 | paste -sd',' - || true)"
BAD12=()
[ "${N_VALID:-0}" -ge 1 ] || BAD12+=("VALID=true 줄 없음")
[ -z "$NOCOND12" ] || BAD12+=("if … then 조건을 못 찾은 VALID=true 줄 $NOCOND12")
[ -z "$COND12" ] || BAD12+=("valid 판정식에 dropped (VALID=true 줄 $COND12)")
[ -n "$WARN12" ] || BAD12+=("'경고' 와 'ranking_dropped_iterations' 가 함께 든 주석 아닌 줄 없음")
if [ "${#BAD12[@]}" = "0" ]; then
  pass 12 "(정적) 랭킹 dropped 경고 줄 $WARN12 · valid 판정식 ${N_VALID}곳에 dropped 없음"
else
  fail 12 "랭킹 dropped 경고는 유효 판정 밖 (정적)" \
    "$RUN_SH 주석 아닌 줄: '경고' + 'ranking_dropped_iterations' 줄 ≥ 1 · VALID=true 의 if 조건 ≥ 1곳 · 조건에 'dropped'(대소문자 무시) 0" \
    "$(join_bad "${BAD12[@]}") · 판정식: $(printf '%s' "$VALID_CONDS" | tr '\n' ' ' | cut -c1-240)"
fi

# ──────────────────────────────────────────────
# README 공용
# ──────────────────────────────────────────────
SUB13="$(subsection 1-3)"
SUB14="$(subsection 1-4)"
SEC2="$(section 2 | tr -d '\r')"

# env_row <이름> — §1-4 표에서 첫 칸에 `<이름>` 이 든 행 (천 단위 쉼표 제거)
env_row() { printf '%s\n' "$SUB14" | nocomma | awk -F'|' -v n="\`$1\`" '/^\|/ && index($2, n) { print; exit }'; }
# cell <행> <칸 번호> — '|' 로 나눈 칸 (awk 기준 — 첫 칸 = 2)
cell() { printf '%s' "$1" | awk -F'|' -v i="$2" '{ print $i }'; }

# ──────────────────────────────────────────────
# 행 #13: §1-4 env 표에 랭킹 세 줄
# ──────────────────────────────────────────────
BAD13=()
declare -A ROWS13=()
for name in RANKING_RATE RANKING_PRE_VUS RANKING_MAX_VUS; do
  ROWS13[$name]="$(env_row "$name")"
  [ -n "${ROWS13[$name]}" ] || BAD13+=("첫 칸에 \`$name\` 인 행 없음")
done
if [ -n "${ROWS13[RANKING_PRE_VUS]}" ] && [ "${ROWS13[RANKING_PRE_VUS]}" = "${ROWS13[RANKING_MAX_VUS]}" ]; then BAD13+=("PRE · MAX 가 같은 행"); fi
if [ -n "${ROWS13[RANKING_RATE]}" ] && [ "${ROWS13[RANKING_RATE]}" = "${ROWS13[RANKING_MAX_VUS]}" ]; then BAD13+=("RATE · MAX 가 같은 행"); fi
if [ "$R_OK" != "1" ]; then
  BAD13+=("$R_NOTE")
else
  # row_cells13 <env 이름> <기본값> <smoke 기본값>
  row_cells13() {
    local row="${ROWS13[$1]}" d s
    [ -n "$row" ] || return 0
    d="$(cell "$row" 3)"
    s="$(cell "$row" 4)"
    has_num "$d" "$2" || BAD13+=("$1 기본값 칸 '$(printf '%s' "$d" | cut -c1-60)' 에 $2 없음")
    has_num "$s" "$3" || BAD13+=("$1 smoke 칸 '$(printf '%s' "$s" | cut -c1-60)' 에 $3 없음")
  }
  row_cells13 RANKING_RATE "$R_DEFAULT" "$R_SMOKE"
  row_cells13 RANKING_PRE_VUS "$R_PRE" "$R_SMOKE_VUS"
  row_cells13 RANKING_MAX_VUS "$R_PRE" "$R_SMOKE_VUS"
fi
if [ "${#BAD13[@]}" = "0" ]; then
  pass 13 "§1-4 표 — RANKING_RATE(기본 $R_DEFAULT · smoke $R_SMOKE) · RANKING_PRE_VUS · RANKING_MAX_VUS(기본 $R_PRE · smoke $R_SMOKE_VUS)"
else
  fail 13 "§1-4 env 표에 랭킹 세 줄" \
    "'### 1-4.' 표에 첫 칸 \`RANKING_RATE\` · \`RANKING_PRE_VUS\` · \`RANKING_MAX_VUS\` 인 서로 다른 행 — 기본값 칸 R($R_DEFAULT) · R×5($R_PRE), smoke 칸 r_s($R_SMOKE) · r_s×5($R_SMOKE_VUS)" \
    "$(join_bad "${BAD13[@]}")"
fi

# ──────────────────────────────────────────────
# 행 #14: §1-4 에 RANKING_VUS 를 현재 env 로 쓴 곳이 없다
# ──────────────────────────────────────────────
ROW14="$(env_row RANKING_VUS)"
LINES14="$(printf '%s\n' "$SUB14" | grep -nF 'RANKING_VUS' | grep -vF '→' | grep -vF 'FIX-MIXED-READRATE' || true)"
BAD14=()
[ -z "$ROW14" ] || BAD14+=("첫 칸이 \`RANKING_VUS\` 인 표 행: '$(printf '%s' "$ROW14" | cut -c1-120)'")
[ -z "$LINES14" ] || BAD14+=("'→' · 'FIX-MIXED-READRATE' 없는 줄의 RANKING_VUS $(count_lines "$LINES14")줄 (절 안 줄 $(printf '%s' "$LINES14" | cut -d: -f1 | paste -sd',' -)): '$(printf '%s' "$LINES14" | head -n 1 | cut -d: -f2- | cut -c1-160)'")
if [ -z "$SUB14" ]; then
  fail 14 "§1-4 에 RANKING_VUS 를 현재 env 로 쓴 곳이 없다" "'### 1-4.' 절" "'### 1-4.' 절 없음"
elif [ "${#BAD14[@]}" = "0" ]; then
  pass 14 "§1-4 — 첫 칸 \`RANKING_VUS\` 행 0 · 이력 줄('→' · 'FIX-MIXED-READRATE') 밖의 RANKING_VUS 0"
else
  fail 14 "§1-4 에 RANKING_VUS 를 현재 env 로 쓴 곳이 없다" \
    "'### 1-4.' 절: 첫 칸 \`RANKING_VUS\` 인 표 행 0 · '→' 와 'FIX-MIXED-READRATE' 가 없는 줄의 'RANKING_VUS' 0" \
    "$(join_bad "${BAD14[@]}")"
fi

# ──────────────────────────────────────────────
# 행 #15: README 에 새 runs 키와 구간 정의
# ──────────────────────────────────────────────
PARA15A="$(printf '%s\n' "$SUB13" | paragraph_from '`manifest.json` 키')"
PARA15B="$(printf '%s\n' "$SUB14" | paragraph_from '`manifest.json`(mixed')"
BAD15=()
if [ -z "$PARA15A" ]; then
  BAD15+=("§1-3 '\`manifest.json\` 키' 단락 없음")
else
  for w in excluded_start_s excluded_end_s '부하 구간'; do
    printf '%s' "$PARA15A" | grep -qF -- "$w" || BAD15+=("§1-3 manifest 키 단락에 '$w' 없음")
  done
fi
if [ -z "$PARA15B" ]; then
  BAD15+=("§1-4 '\`manifest.json\`(mixed' 단락 없음")
else
  for w in vote_dropped_iterations ranking_dropped_iterations; do
    printf '%s' "$PARA15B" | grep -qF -- "$w" || BAD15+=("§1-4 manifest(mixed) 단락에 '$w' 없음")
  done
fi
if [ "${#BAD15[@]}" = "0" ]; then
  pass 15 "§1-3 manifest 키 단락에 excluded_start_s · excluded_end_s · '부하 구간' / §1-4 manifest(mixed) 단락에 vote_dropped_iterations · ranking_dropped_iterations"
else
  fail 15 "README 에 새 runs 키와 구간 정의" \
    "§1-3 '\`manifest.json\` 키' 단락에 'excluded_start_s' · 'excluded_end_s' · '부하 구간' / §1-4 '\`manifest.json\`(mixed' 단락에 'vote_dropped_iterations' · 'ranking_dropped_iterations'" \
    "$(join_bad "${BAD15[@]}")"
fi

# ──────────────────────────────────────────────
# 행 #16: §2 에 부하 모델 · 구간 변경 행
# ──────────────────────────────────────────────
ROW16="$(printf '%s\n' "$SEC2" | grep -E '^\|' | grep -F 'FIX-MIXED-READRATE' || true)"
N16="$(count_lines "$ROW16")"
BAD16=()
if [ "$N16" != "1" ]; then
  BAD16+=("FIX-MIXED-READRATE 가 든 표 행 ${N16}개 (기대 1)")
else
  T16="$(printf '%s' "$ROW16" | tr -d '`' | nocomma)"
  has_num "$T16" 20 || BAD16+=("숫자 20 없음")
  printf '%s' "$T16" | grep -qF 'closed' || BAD16+=("'closed' 없음")
  printf '%s' "$T16" | grep -qE 'open|constant-arrival-rate' || BAD16+=("'open' · 'constant-arrival-rate' 없음")
  if [ "$R_OK" = "1" ]; then
    printf '%s' "$T16" | grep -qE "(^|[^0-9])$R_DEFAULT/s" || BAD16+=("'$R_DEFAULT/s' 없음")
  else
    BAD16+=("$R_NOTE")
  fi
  printf '%s' "$T16" | grep -qF '집계' || BAD16+=("'집계' 없음")
  printf '%s' "$T16" | grep -qF 'read' || BAD16+=("'read' 없음")
  if printf '%s' "$ROW16" | grep -qF 'FIX-MIXED-CALIB'; then BAD16+=("'FIX-MIXED-CALIB' 가 있음"); fi
  if printf '%s' "$ROW16" | grep -qF '| PREP-5 |'; then BAD16+=("'| PREP-5 |' 가 있음"); fi
fi
if [ "${#BAD16[@]}" = "0" ]; then
  pass 16 "§2 FIX-MIXED-READRATE 행 1개 — 20 · closed · open/constant-arrival-rate · $R_DEFAULT/s · 집계 · read (FIX-MIXED-CALIB · | PREP-5 | 없음)"
else
  fail 16 "§2 에 부하 모델 · 구간 변경 행" \
    "'## 2.' 표에 FIX-MIXED-READRATE 가 든 행 정확히 1개 · 숫자 20 · 'closed' · ('open' 또는 'constant-arrival-rate') · '<R>/s'(R=${R_DEFAULT:-?}) · '집계' · 'read' · 'FIX-MIXED-CALIB' 와 '| PREP-5 |' 없음" \
    "$(join_bad "${BAD16[@]}")"
fi

# ──────────────────────────────────────────────
# 행 #17: §2 기존 행 불변 (새 행을 뺀 표 행 = START_COMMIT 의 표 행)
#   (FIX-READ-CONNBURST 기존테스트변경 #30 — 그 이슈가 더하는 FIX-READ-CONNBURST 행도 뺀다)
#   (E7-CODE 기존테스트변경 #65 — 비교 대상 표는 현재 README 가 아니라 END_COMMIT:perf/README.md 의 '## 2.' 표.
#    뜻 = "FIX-MIXED-READRATE 가 §2 기존 행을 바꾸지 않았다" — 이후 이슈가 §2 에 행을 더해도 깨지지 않는다)
# ──────────────────────────────────────────────
OLD17="$(cd "$ROOT_DIR" && git show "$START_COMMIT:perf/README.md" 2>/dev/null | tr -d '\r' \
  | awk 'index($0, "## 2.") == 1 { inside = 1; next } /^## / { inside = 0 } inside' | grep -E '^\|' || true)"
END_SEC2_17="$(cd "$ROOT_DIR" && git show "$END_COMMIT:perf/README.md" 2>/dev/null | tr -d '\r' \
  | awk 'index($0, "## 2.") == 1 { inside = 1; next } /^## / { inside = 0 } inside' || true)"
NEW17="$(printf '%s\n' "$END_SEC2_17" | grep -E '^\|' | grep -vF 'FIX-MIXED-READRATE' | grep -vF 'FIX-READ-CONNBURST' || true)"
if [ -n "$OLD17" ] && [ "$OLD17" = "$NEW17" ]; then
  pass 17 "$END_COMMIT 의 §2 표 행(FIX-MIXED-READRATE · FIX-READ-CONNBURST 행 제외) $(count_lines "$NEW17")줄 = $START_COMMIT 의 표 행"
else
  fail 17 "§2 기존 행 불변" \
    "$END_COMMIT:perf/README.md '## 2.' 표 행 중 FIX-MIXED-READRATE · FIX-READ-CONNBURST 행을 뺀 줄이 $START_COMMIT:perf/README.md 의 '## 2.' 표 행과 같은 텍스트" \
    "START $(count_lines "$OLD17")줄 · 현재 $(count_lines "$NEW17")줄 · 다른 줄: $(diff <(printf '%s\n' "$OLD17") <(printf '%s\n' "$NEW17") | grep -E '^[<>]' | head -2 | cut -c1-120 | paste -sd'/' - || true)"
fi

# ──────────────────────────────────────────────
# 판정기 (node) — README 랭킹 보정 표 · 보정 폴더 manifest · 요약 · docker_stats.csv
#   출력 "ok<TAB>…" 또는 "ng<TAB>…" (pick 은 "ok<TAB>폴더<TAB>CPU 값들<TAB>메모")
# ──────────────────────────────────────────────
cat >"$WORK_DIR/calib.js" <<'JS'
const fs = require("fs");
const path = require("path");
const clean = (s) => String(s).replace(/[\t\r\n]+/g, " ").slice(0, 900);
const out = (ok, msg) => process.stdout.write((ok ? "ok" : "ng") + "\t" + clean(msg));
const readJSON = (p) => JSON.parse(fs.readFileSync(p, "utf8"));
const num = (x) => (typeof x === "number" ? x : typeof x === "string" && x.trim() !== "" ? Number(x) : NaN);
const obj = (x) => (x && typeof x === "object" && !Array.isArray(x) ? x : null);
const J = JSON.stringify;
const RUNS = ["run1", "run2", "run3"];
const FOLDER_RE = /perf\/results\/_smoke\/E0\/\d{8}T\d{6}Z/g;
// durationMs — k6 시간 문자열(2m · 30s · 1m30s · 100ms) 또는 숫자(ms) → ms (출처: mixed_1561.js durationMs)
function durationMs(v) {
  if (typeof v === "number") return v;
  const s = String(v == null ? "" : v).trim();
  const unit = { ms: 1, s: 1000, m: 60000, h: 3600000 };
  const re = /(\d+(?:\.\d+)?)(ms|s|m|h)/g;
  let total = 0, consumed = "", m;
  while ((m = re.exec(s)) !== null) { total += parseFloat(m[1]) * unit[m[2]]; consumed += m[0]; }
  return consumed !== "" && consumed === s ? total : NaN;
}
// toMs — ISO 시각 → epoch ms (출처: fixcalib_run.sh)
function toMs(v) {
  let s = String(v == null ? "" : v).trim();
  s = s.replace(/^(\d{4}-\d{2}-\d{2})[ T]/, "$1T").replace(/(\.\d{3})\d+/, "$1");
  return Date.parse(s);
}
// 표 블록 — '|' 로 시작하는 줄이 이어진 묶음
function tables(text) {
  const blocks = [];
  let cur = null;
  for (const line of text.replace(/\r/g, "").split("\n")) {
    if (/^\|/.test(line)) { if (!cur) { cur = []; blocks.push(cur); } cur.push(line); } else cur = null;
  }
  return blocks;
}
const cells = (line) => line.split("|").slice(1, -1).map((c) => c.trim());
const isSep = (line) => /^\|[\s:|-]+\|?\s*$/.test(line);
const man = (dir) => readJSON(path.join(dir, "manifest.json"));
const sums = (dir) => RUNS.map((r) => readJSON(path.join(dir, r, "k6_summary.json")));
// cpuAvgs — 회차마다 docker_stats.csv 의 kbo-postgres cpu_perc 평균 (ts ∈ [started_at, ended_at])
function cpuAvgs(dir, m) {
  const runs = Array.isArray(m.runs) ? m.runs : [];
  return RUNS.map((r, i) => {
    const run = runs[i] || {};
    const a = toMs(run.started_at), b = toMs(run.ended_at);
    let lines;
    try { lines = fs.readFileSync(path.join(dir, r, "docker_stats.csv"), "utf8").replace(/\r/g, "").split("\n"); } catch (e) { return { avg: NaN, n: 0, why: r + " docker_stats.csv 없음" }; }
    const head = lines[0].split(",");
    const iTs = head.indexOf("ts"), iName = head.indexOf("name"), iCpu = head.indexOf("cpu_perc");
    if (iTs < 0 || iName < 0 || iCpu < 0) return { avg: NaN, n: 0, why: r + " 헤더 " + lines[0] };
    let s = 0, n = 0;
    for (const ln of lines.slice(1)) {
      if (!ln) continue;
      const f = ln.split(",");
      if (f[iName] !== "kbo-postgres") continue;
      const t = toMs(f[iTs]);
      if (!(t >= a && t <= b)) continue;
      const c = parseFloat(String(f[iCpu]).replace("%", ""));
      if (Number.isFinite(c)) { s += c; n++; }
    }
    return { avg: n ? s / n : NaN, n, why: n ? "" : r + " 구간 안 kbo-postgres 행 0" };
  });
}
// baseConds — #19 의 manifest 조건 (rate = 랭킹 도착률). bad 에 사유를 넣는다
function baseConds(m, rate, voteRate, voteMax, durMs, warmMs, probeMs, bad) {
  if (m.status !== "completed") bad.push("status=" + J(m.status));
  if (m.test !== "mixed") bad.push("test=" + J(m.test));
  if (m.smoke !== true) bad.push("smoke=" + J(m.smoke));
  if (m.base !== "E0") bad.push("base=" + J(m.base));
  if (!Array.isArray(m.applies) || m.applies.length !== 0) bad.push("applies=" + J(m.applies));
  if (!obj(m.redis_enabled) || m.redis_enabled.requested !== false) bad.push("redis_enabled.requested=" + J(m.redis_enabled && m.redis_enabled.requested));
  if (!obj(m.git) || m.git.dirty !== false) bad.push("git.dirty=" + J(m.git && m.git.dirty));
  const rc = m.running_containers;
  if (!Array.isArray(rc) || rc.length === 0) bad.push("running_containers=" + J(rc));
  else { const f = rc.filter((n) => String(n).indexOf("kbo-") !== 0); if (f.length) bad.push("kbo-* 외 running_containers " + J(f)); }
  const p = obj(m.params) || {}, x = obj(p.mixed);
  if (!x) bad.push("params.mixed=" + J(p.mixed));
  else {
    const want = { vote_rate: num(voteRate), vote_max_vus: num(voteMax), ranking_rate: num(rate), ranking_pre_vus: num(rate) * 5, ranking_max_vus: num(rate) * 5 };
    for (const k of Object.keys(want)) if (num(x[k]) !== want[k]) bad.push("params.mixed." + k + "=" + J(x[k]) + " (기대 " + want[k] + ")");
    if (durationMs(x.probe_timeout) !== num(probeMs)) bad.push("params.mixed.probe_timeout=" + J(x.probe_timeout) + " (기대 " + probeMs + "ms)");
  }
  if (durationMs(p.duration) !== num(durMs)) bad.push("params.duration=" + J(p.duration) + " (기대 " + durMs + "ms)");
  if (durationMs(p.warmup) !== num(warmMs)) bad.push("params.warmup=" + J(p.warmup) + " (기대 " + warmMs + "ms)");
  const runs = Array.isArray(m.runs) ? m.runs : null;
  if (!runs || runs.length !== 3) bad.push("runs " + (runs ? runs.length + "개" : "배열 아님"));
  (runs || []).forEach((r, i) => {
    for (const k of ["excluded_start_s", "excluded_end_s"]) if (typeof r[k] !== "number") bad.push("runs[" + i + "]." + k + "=" + J(r[k]));
  });
}
const H = {
  // pick — README §1-4 보정 표에서 판정('채택' | '기각') 행 하나 (기각이면 도착률 rate 인 행)
  pick(file, label, rate) {
    const text = fs.readFileSync(file, "utf8");
    const hits = [];
    for (const b of tables(text)) for (const ln of b.slice(1)) {
      if (isSep(ln)) continue;
      const t = ln.replace(/`/g, "");
      if (t.indexOf(label) < 0 || !t.match(FOLDER_RE)) continue;
      if (label === "기각" && !new RegExp("(^|[^0-9])" + rate + "/s").test(t)) continue;
      hits.push({ b, ln: t });
    }
    if (hits.length !== 1) return out(false, "'" + label + "' 과 결과 폴더가 든 표 행" + (label === "기각" ? "(도착률 " + rate + "/s)" : "") + " " + hits.length + "개 (기대 1)");
    const { b, ln } = hits[0];
    const dirs = [...new Set(ln.match(FOLDER_RE))];
    if (dirs.length !== 1) return out(false, "그 행의 결과 폴더 " + dirs.length + "개 (기대 1): " + dirs.join(","));
    if (!new RegExp("(^|[^0-9])" + rate + "/s").test(ln)) return out(false, "그 행에 도착률 '" + rate + "/s' 없음: " + ln.slice(0, 200));
    const hc = cells(b[0]);
    const idx = hc.findIndex((c) => c.indexOf("CPU") >= 0 && c.indexOf("평균") >= 0);
    const cpus = idx >= 0 ? (String(cells(ln)[idx] || "").match(/\d+(?:\.\d+)?(?=\s*%)/g) || []) : [];
    process.stdout.write("ok\t" + dirs[0] + "\t" + (idx >= 0 ? cpus.join(",") : "-") + "\t" + clean(ln.slice(0, 200)));
  },
  k6v(dir) { process.stdout.write(String(man(dir).k6_version ?? "")); },
  // #19 — 기준선 조건
  r19(dir, rate, voteRate, voteMax, durMs, warmMs, probeMs) {
    const m = man(dir);
    const bad = [];
    baseConds(m, rate, voteRate, voteMax, durMs, warmMs, probeMs, bad);
    if (bad.length) return out(false, bad.join(", "));
    const x = m.params.mixed;
    out(true, "completed · mixed · smoke · E0 · applies [] · redis false · git clean · running_containers 모두 kbo-* · vote " + x.vote_rate + "/s · max " + x.vote_max_vus + " · ranking " + x.ranking_rate + "/s · pre " + x.ranking_pre_vus + " · max " + x.ranking_max_vus + " · probe_timeout " + x.probe_timeout + " · duration " + m.params.duration + " · warmup " + m.params.warmup + " · runs[] excluded_start_s · excluded_end_s 숫자");
  },
  // #20 — 회차마다 dropped 0 (투표 · 랭킹 · 합계)
  r20(dir) {
    const runs = Array.isArray(man(dir).runs) ? man(dir).runs : null;
    const bad = [], note = [];
    if (!runs || runs.length !== 3) bad.push("runs " + (runs ? runs.length + "개" : "배열 아님"));
    (runs || []).forEach((r, i) => {
      for (const k of ["vote_dropped_iterations", "ranking_dropped_iterations", "dropped_iterations"]) if (r[k] !== 0) bad.push("runs[" + i + "]." + k + "=" + J(r[k]));
      note.push("run" + (i + 1) + " " + r.vote_dropped_iterations + "/" + r.ranking_dropped_iterations + "/" + r.dropped_iterations);
    });
    bad.length ? out(false, bad.join(", ")) : out(true, "vote/ranking/합계 dropped " + note.join(" · "));
  },
  // #21 — 실패 · 500 없음 · valid · 1561 등식
  r21(dir) {
    const m = man(dir);
    const runs = Array.isArray(m.runs) ? m.runs : [];
    const bad = [], note = [];
    sums(dir).forEach((s, i) => {
      const t = RUNS[i];
      if (num((obj(s.vote_failed) || {}).rate) !== 0) bad.push(t + " vote_failed.rate=" + J((obj(s.vote_failed) || {}).rate));
      if (num((obj(s.ranking_failed) || {}).rate) !== 0) bad.push(t + " ranking_failed.rate=" + J((obj(s.ranking_failed) || {}).rate));
      const st = obj(s.vote_status);
      if (!st || J(Object.keys(st)) !== J(["201"])) bad.push(t + " vote_status=" + J(s.vote_status));
      const r = runs[i] || {};
      if (r.valid !== true) bad.push("runs[" + i + "].valid=" + J(r.valid));
      if (r.votes_1561_consistent !== true) bad.push("runs[" + i + "].votes_1561_consistent=" + J(r.votes_1561_consistent));
      note.push(t + " " + J(s.vote_status));
    });
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / ") + " · 실패율 0 · valid · 1561 등식 일치");
  },
  // #22 — postgres CPU 회차 평균 ≤ limit · README 값과 ±tol
  r22(dir, readme, limit, tol) {
    const A = cpuAvgs(dir, man(dir));
    const rv = readme === "-" ? [] : String(readme).split(",").filter(Boolean).map(Number);
    const bad = [], note = [];
    if (rv.length !== 3) bad.push("README 표 CPU 평균 칸의 값 " + rv.length + "개 (기대 3): " + J(readme));
    A.forEach((a, i) => {
      if (!Number.isFinite(a.avg)) { bad.push(a.why); return; }
      if (!(a.avg <= num(limit))) bad.push(RUNS[i] + " 평균 " + a.avg.toFixed(2) + "% > " + limit);
      if (rv.length === 3 && !(Math.abs(a.avg - rv[i]) <= num(tol) + 1e-9)) bad.push(RUNS[i] + " 평균 " + a.avg.toFixed(2) + "% ≠ README " + rv[i] + "% (±" + tol + ")");
      note.push(RUNS[i] + " " + a.avg.toFixed(2) + "% (" + a.n + "행)");
    });
    bad.length ? out(false, bad.join(", ") + " | " + note.join(" / ")) : out(true, note.join(" / ") + " ≤ " + limit + "% · README " + rv.join(" · "));
  },
  // #23 — 기각 폴더: 기준선 조건 + (CPU 평균 > limit 또는 dropped > 0)
  r23(dir, rate, voteRate, voteMax, durMs, warmMs, probeMs, limit) {
    const m = man(dir);
    const bad = [];
    baseConds(m, rate, voteRate, voteMax, durMs, warmMs, probeMs, bad);
    if (bad.length) return out(false, "기준선 조건: " + bad.join(", "));
    const A = cpuAvgs(dir, m);
    const over = [], note = [];
    A.forEach((a, i) => {
      const r = m.runs[i] || {};
      const d = ["vote_dropped_iterations", "ranking_dropped_iterations", "dropped_iterations"].map((k) => num(r[k]));
      if (Number.isFinite(a.avg) && a.avg > num(limit)) over.push(RUNS[i] + " CPU " + a.avg.toFixed(2) + "%");
      if (d.some((v) => v > 0)) over.push(RUNS[i] + " dropped " + d.join("/"));
      note.push(RUNS[i] + " " + (Number.isFinite(a.avg) ? a.avg.toFixed(2) + "%" : a.why) + " · dropped " + d.join("/"));
    });
    over.length ? out(true, "기준 초과: " + over.join(", ") + " | " + note.join(" / ")) : out(false, "세 회차 모두 CPU ≤ " + limit + "% · dropped 0 — 기준을 넘지 않는다 | " + note.join(" / "));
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
CALIB_JS="$(native_path "$WORK_DIR/calib.js")"
# cj <판정> [인자...] — 판정기 실행 (출력 "ok|ng<TAB>…")
cj() { MSYS_NO_PATHCONV=1 node "$CALIB_JS" "$@" 2>&1 || true; }
printf '%s\n' "$SUB14" >"$WORK_DIR/sub14.md"
SUB14_FILE="$(native_path "$WORK_DIR/sub14.md")"

# ──────────────────────────────────────────────
# 행 #18: README 랭킹 보정 표의 채택값 = k6 기본값
# ──────────────────────────────────────────────
ADOPT_DIR=""
ADOPT_CPUS="-"
if [ "$R_OK" != "1" ]; then
  fail 18 "README 랭킹 보정 표의 채택값 = k6 기본값" \
    "§1-4 보정 표에 '채택' + 결과 폴더 행 1개 · 도착률 '<R>/s' = k6 기본 ranking.rate · 폴더 1개" "$R_NOTE"
else
  RES18="$(cj pick "$SUB14_FILE" 채택 "$R_DEFAULT")"
  IFS=$'\t' read -r V18 D18 C18 N18 <<<"$RES18"
  if [ "$V18" = "ok" ]; then
    ADOPT_DIR="$D18"
    ADOPT_CPUS="$C18"
    pass 18 "§1-4 보정 표 채택 행 — $R_DEFAULT/s (= k6 기본 ranking.rate) · $ADOPT_DIR · CPU 평균 칸 '$C18'"
  else
    fail 18 "README 랭킹 보정 표의 채택값 = k6 기본값" \
      "'### 1-4.' 표에 '채택' 과 perf/results/_smoke/E0/<스탬프> 가 든 행 정확히 1개 · 그 행 도착률 '$R_DEFAULT/s' (k6 기본 ranking.rate) · 폴더 1개" \
      "${D18:-$RES18}"
  fi
fi

# 보정 폴더 판정 공용 — calib_row <행> <동작> <기대> <폴더> <판정 불가 사유> <판정> [인자...]
calib_row() {
  local row="$1" act="$2" want="$3" dir="$4" why="$5" res v note
  shift 5
  if [ -n "$why" ]; then
    fail "$row" "$act" "$want" "$why"
    return 0
  fi
  res="$(cj "$@")"
  IFS=$'\t' read -r v note <<<"$res"
  if [ "$v" = "ok" ]; then pass "$row" "$dir — $note"; else fail "$row" "$act" "$want" "$dir — ${note:-$res}"; fi
}

# dir_why <폴더> — 판정 불가 사유 (없으면 빈 출력)
dir_why() {
  if [ -z "$1" ]; then
    printf '판정 불가 — README §1-4 랭킹 보정 표에 그 행 · 폴더 인용이 없다 (게이트 1 Q3)'
  elif [ ! -f "$ROOT_DIR/$1/manifest.json" ]; then
    printf '판정 불가 — %s/manifest.json 이 이 머신에 없다 (_smoke/ 는 git 에 없다)' "$1"
  fi
}

# k6v_why <폴더> — manifest k6_version 이 k6_version_ok 를 통과하지 않으면 사유
k6v_why() {
  local v
  v="$(cj k6v "$(native_path "$ROOT_DIR/$1")")"
  run_fn "k6v_$(basename "$1")" k6_version_ok "$v"
  [ "$(rc_of "k6v_$(basename "$1")")" = "0" ] || printf 'manifest k6_version=%s 가 고정 버전 v%s 이 아니다' "'$v'" "$K6_VERSION_PIN"
}

ADOPT_WHY="$(dir_why "$ADOPT_DIR")"
ADOPT_ABS=""
[ -n "$ADOPT_WHY" ] || ADOPT_ABS="$(native_path "$ROOT_DIR/$ADOPT_DIR")"
WANT19="manifest completed · mixed · smoke true · E0 · applies [] · redis_enabled.requested false · git.dirty false · k6_version_ok · running_containers 전부 kbo-* · params.mixed vote_rate $CALIB_VOTE_RATE · vote_max_vus $CALIB_VOTE_MAX · ranking_rate R($R_DEFAULT) · ranking_pre_vus = ranking_max_vus = R×5 · probe_timeout 30s · params.duration 2m · warmup 30s · runs 3개 excluded_start_s · excluded_end_s 숫자"

# 행 #19: 보정 실행이 기준선 조건
WHY19="$ADOPT_WHY"
[ -n "$WHY19" ] || WHY19="$(k6v_why "$ADOPT_DIR")"
calib_row 19 "보정 실행이 기준선 조건" "$WANT19" "$ADOPT_DIR" "$WHY19" \
  r19 "$ADOPT_ABS" "$R_DEFAULT" "$CALIB_VOTE_RATE" "$CALIB_VOTE_MAX" "$CALIB_DURATION_MS" "$CALIB_WARMUP_MS" "$CALIB_PROBE_TIMEOUT_MS"

# 행 #20: 보정 회차마다 dropped 0
calib_row 20 "보정 회차마다 dropped 0" \
  "채택 폴더 runs 3개 · 회차마다 vote_dropped_iterations · ranking_dropped_iterations · dropped_iterations = 0" \
  "$ADOPT_DIR" "$ADOPT_WHY" r20 "$ADOPT_ABS"

# 행 #21: 보정에 실패 · 500 없음
calib_row 21 "보정에 실패 · 500 없음" \
  "회차 요약마다 vote_failed.rate 0 · ranking_failed.rate 0 · vote_status 키 '201' 뿐 · runs[].valid true · votes_1561_consistent true" \
  "$ADOPT_DIR" "$ADOPT_WHY" r21 "$ADOPT_ABS"

# 행 #22: postgres CPU 회차 평균 ≤ 140%
calib_row 22 "postgres CPU 회차 평균 ≤ 140%" \
  "채택 폴더 run1~3 docker_stats.csv 의 kbo-postgres cpu_perc 평균(ts ∈ [started_at, ended_at]) 모두 ≤ $CPU_LIMIT · README 표 CPU 평균 칸 값과 차 ≤ $CPU_TOL" \
  "$ADOPT_DIR" "$ADOPT_WHY" r22 "$ADOPT_ABS" "$ADOPT_CPUS" "$CPU_LIMIT" "$CPU_TOL"

# ──────────────────────────────────────────────
# 행 #23: 바로 위 5 단위 값은 기준을 넘는다 (README 기각 행 R+5 의 폴더)
# ──────────────────────────────────────────────
REJECT_DIR=""
if [ "$R_OK" = "1" ]; then
  RES23="$(cj pick "$SUB14_FILE" 기각 "$R_NEXT")"
  IFS=$'\t' read -r V23 D23 _C23 _N23 <<<"$RES23"
  if [ "$V23" = "ok" ]; then
    REJECT_DIR="$D23"
    REJECT_WHY="$(dir_why "$REJECT_DIR")"
  else
    REJECT_WHY="판정 불가 — README §1-4 보정 표: ${D23:-$RES23}"
  fi
else
  REJECT_WHY="판정 불가 — $R_NOTE"
fi
[ -n "$REJECT_WHY" ] || REJECT_WHY="$(k6v_why "$REJECT_DIR")"
REJECT_ABS=""
[ -z "$REJECT_DIR" ] || REJECT_ABS="$(native_path "$ROOT_DIR/$REJECT_DIR")"
calib_row 23 "바로 위 5 단위 값은 기준을 넘는다" \
  "README '기각' 행(도착률 R+5 = $R_NEXT/s)의 폴더 1개: #19 조건(ranking_rate $R_NEXT · pre = max = ×5) · 어떤 회차의 postgres CPU 평균 > $CPU_LIMIT 또는 dropped > 0" \
  "${REJECT_DIR:-없음}" "$REJECT_WHY" \
  r23 "$REJECT_ABS" "$R_NEXT" "$CALIB_VOTE_RATE" "$CALIB_VOTE_MAX" "$CALIB_DURATION_MS" "$CALIB_WARMUP_MS" "$CALIB_PROBE_TIMEOUT_MS" "$CPU_LIMIT"

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "FIX-MIXED-READRATE static: 전 행 통과 (#1–#23)"
  exit 0
fi
echo "FIX-MIXED-READRATE static: 실패 행 ${FAILED_ROWS[*]}"
exit 1
