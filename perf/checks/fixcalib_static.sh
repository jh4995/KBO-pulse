#!/usr/bin/env bash
# ──────────────────────────────────────────────
# FIX-MIXED-CALIB 인수 검사 — k6 inspect · lib.sh 함수 · README · 보정 결과 폴더 · git 정적 확인
#   (명세표 행 #1–#25, #43, #50, 위치 FS — 컨테이너는 쓰지 않는다)
#
# 사용법:  bash perf/checks/fixcalib_static.sh
# 전제:    git 저장소 안에서 실행한다. START_COMMIT · END_COMMIT 이 저장소에 있다. perf/README.md 가 있다.
#          k6 · node · git 이 있다 (k6 inspect 출력 · JSON 판정을 node 로 한다). 컨테이너는 쓰지 않는다.
# 환경변수 (기본값):
#   START_COMMIT=4cfb0288bae1a21fa1f76071df88eedf85ba4065   FIX-MIXED-CALIB 시작 커밋 (행 #21 · #43 의 비교 기준 —
#                                                           tdd.py status 의 start_commit 이 아니라 이 값을 쓴다)
#   END_COMMIT=835231e                                      FIX-MIXED-CALIB 수용 커밋 (행 #43 의 비교 끝 — E7-CODE 기존테스트변경 #64:
#                                                           이후 이슈의 정당한 변경(E2 · E4 측정의 perf/pg/E2.conf · perf/sql/experiments/E4.sql,
#                                                           E7-CODE 의 server/src 등)으로 HEAD 비교가 깨짐, 그 이슈의 수용 커밋으로 고정)
#   README_PATH=<저장소>/perf/README.md                    행 #15–#22 · #50 이 읽는 문서
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 행:   k6 구성   #1 SMOKE=1 투표 VU 기본값 pre = max · #2 env 로 바뀜 · #3 상한만 주면 pre = 상한 · #4 기본 VU 는 도착률을 따른다 ·
#                 #5 pre > max 거부 · #6 pre ≤ max 는 거부 안 함 · #7 양의 정수 아니면 거부
#       lib.sh    #8 고정 버전 2.3.0 · #9 고정 버전은 한 곳에만 · #10 고정 버전 출력 통과 · #11 rc1 거름 · #12 부분 일치 거름 ·
#                 #13 버전을 못 읽으면 통과 안 함 · #14 설치된 k6 가 고정 버전
#       README    #15 §1-3 거부 목록에 k6 버전 사유 · #16 §1-4 manifest(mixed) 에 load_out_of_range · #17 §1-4 env 표 투표 VU 두 줄 ·
#                 #18 §1-4 낡은 VU 기본값 문구 없음 · #19 §2 k6 교체 행 · #20 §2 R 서술 = k6 기본값 · #21 PREP-5 기록 행 불변 ·
#                 #22 확정 R 과 보정 폴더 · #50 §1-4 요약 키 설명에 vus_peak
#       보정 폴더 #23 기준선 조건 · #24 회차마다 dropped 0 · 투표 p95 ≤ 1s · #25 투표 실패 · 500 없음
#       git       #43 측정 대상 경로 · 1학기 자산 불변
#       (#26–#42 · #49 는 perf/checks/fixcalib_run.sh, #44 · #45 는 prep4_* · prep5_* 재실행, #46 · #47 은 prep5_* 의 기존테스트변경)
#
# ── mixed_1561.js 계약 (이 검사와 fixcalib_run.sh 가 쓰는 이름 — GREEN 은 이 이름을 그대로 쓴다) ──
#   __ENV          기본값                         뜻
#   VOTE_PRE_VUS   VOTE_MAX_VUS 와 같은 값          투표 시나리오(vote) preAllocatedVUs
#   VOTE_MAX_VUS   VOTE_RATE × 5                   투표 시나리오(vote) maxVUs (본 측정 200 × 5 = 1000 · SMOKE=1 20 × 5 = 100)
#     VOTE_MAX_VUS 만 주면 pre = 그 값 (#3). 둘 다 양의 정수여야 하고 pre ≤ max — 아니면 초기화 거부
#     (k6 inspect exit≠0, 사유 "mixed_1561: 구성 거부 — …" 에 env 이름 · 두 값) (#5 · #7).
#   요약 config 에 vote_pre_vus · vote_max_vus (→ manifest params.mixed), 요약 최상위 키 vus_peak (k6 vus 지표 max, 정수 — fixcalib_run #38 · #49).
#
# ── lib.sh 계약 ──
#   K6_VERSION_PIN=2.3.0 — 주석 아닌 줄의 리터럴 '2.3.0' 은 perf/scripts/*.sh · perf/k6/*.js 를 통틀어 lib.sh 의 한 줄뿐 (#9).
#   k6_version_ok <k6 version 첫 줄> — 그 줄의 버전(v 뒤 토큰)이 K6_VERSION_PIN 과 정확히 같으면 exit 0, 아니면 exit 1. stdout 출력 없음.
#     줄 끝 CR 을 허용한다 (#10 b). 빈 줄 · 버전이 없는 줄도 1 (#13). '-rc1' 꼬리 · 앞자리 · 뒷자리가 붙은 버전은 1 (#12).
#
# ── README 계약 (GREEN 이 쓰는 위치) ──
#   §1-3 (`### 1-3.` 절) — "**본 측정에서는**" 줄 다음의 `- ` 목록 중 한 줄에 'k6' · '2.3.0' · ('K6_VERSION_PIN' 또는 'lib.sh') ·
#     'smoke' · '경고' (#15)
#   §1-4 (`### 1-4.` 절):
#     manifest(mixed) 단락 = "`manifest.json`(mixed" 로 시작하는 줄부터 빈 줄 전까지 — 'load_out_of_range' (#16)
#     요약(mixed) 단락 = "`run<n>/k6_summary.json`(mixed" 로 시작하는 줄부터 빈 줄 전까지 — 'vus_peak' (#50)
#     env 표 — 첫 칸에 `VOTE_PRE_VUS` 가 든 행 · 첫 칸에 `VOTE_MAX_VUS` 가 든 행이 서로 다른 줄. 둘째 칸(기본값)에 k6 inspect 기본 구성의
#       그 값(preAllocatedVUs · maxVUs), 셋째 칸(--smoke 기본값)에 SMOKE=1 구성의 그 값이 숫자 토큰으로 있다 (천 단위 쉼표 허용) (#17)
#     낡은 문구 (#18) — 한 줄에 'preAllocatedVUs' 바로 뒤(6자 안) 50 과 'maxVUs' 바로 뒤(6자 안) 400 이 함께 있는 줄 (백틱 제거 뒤).
#       '→' 또는 'PREP-5' 가 든 줄(변경 이력 서술)은 세지 않는다
#     보정 단락 (#22) — 빈 줄로 나눈 단락 중 '보정' 과 `perf/results/_smoke/E0/<YYYYMMDDTHHMMSSZ>` 와 'FIX-MIXED-CALIB' 가 함께 든 단락
#       (FIX-MIXED-READRATE 기존테스트변경 #44 — 그 이슈의 랭킹 도착률 보정 단락 · 표는 'FIX-MIXED-CALIB' 를 쓰지 않아 여기서 빠진다).
#       그 단락들에 든 보정 폴더는 정확히 1개, 그 단락에 확정 R 이 `<R>/s` 로 있다 (R = k6 inspect 기본 구성의 vote.rate)
#   §2 (`## 2.` 절 표) — 'FIX-MIXED-CALIB' 가 든 행 하나에 'v2.0.0-rc1' · 'v2.3.0' · 'preAllocatedVUs' (#19).
#     R 변경 서술 = `<수>/s → <수>/s` (백틱 제거 뒤, '->' 허용). R ≠ 200 이면 그 행에 `200/s → <R>/s`, R = 200 이면 R 변경 서술 0 (#20)
#     PREP-5 행(`| PREP-5 |` 가 든 줄)은 START_COMMIT 의 README 와 같은 텍스트 (#21)
#
# ── 보정 결과 폴더 (#23–#25 — 게이트 1 Q6) ──
#   #22 의 보정 단락이 인용한 폴더(저장소 기준)를 읽는다. _smoke/ 는 git 에 없어 이 머신에만 있다 — README 에 인용이 없거나 폴더 ·
#   manifest.json 이 없으면 #23–#25 는 "판정 불가"로 실패한다. 판정 기준:
#     #23 manifest: status completed · test mixed · smoke true · base E0 · applies [] · redis_enabled.requested false · git.dirty false ·
#         k6_version 이 lib.sh k6_version_ok 통과 · running_containers 전부 kbo-* · params.mixed.vote_rate = R · ranking_vus 20 ·
#         params.duration ≥ 30s · params.mixed.probe_timeout = 30s · params.mixed.vote_max_vus = k6 inspect 기본 구성 maxVUs
#     #24 runs 3개 · 회차마다 runs[].dropped_iterations = 0 · 그 회차 요약 vote["p(95)"] ≤ 1000 (ms)
#     #25 회차 요약마다 vote_failed.rate = 0 · vote_status 키가 "201" 하나뿐 · reflect_lag.votes = reflect_lag.votes_created · load_out_of_range = 0
#
# 주의: #1–#7 은 `k6 inspect [-e K=V …] perf/k6/mixed_1561.js` 의 scenarios 를 node 로 읽는다 (출처: prep5_static.sh inspect).
#         #5 · #7 의 사유는 출력에서 'mixed_1561: 구성 거부' 뒤 텍스트(스택 위치 앞까지)만 본다 — 스택의 줄 번호가 숫자 토큰으로 걸리지 않게.
#       #8–#14 는 lib.sh 를 source 해 함수를 직접 부른다. 픽스처는 전부 WORK_DIR(mktemp, 저장소 밖)에 둔다.
#       #43 은 START_COMMIT..END_COMMIT 커밋 범위 diff (작업 트리 · untracked 는 보지 않는다 — 뜻 = "FIX-MIXED-CALIB 가 범위 밖을
#         건드리지 않았다". E7-CODE 기존테스트변경 #64 — 그 전에는 START_COMMIT 대비 작업 트리 diff + untracked).
#
# RED 기록 (스텁: K6_VERSION_PIN="" · k6_version_ok 미구현 exit 2, mixed_1561.js 는 VU 50/400 고정 · env 없음, README 미갱신):
#       #1–#5 · #7 은 VU 가 50/400 고정이라, #6 은 (a) 9/9 를 줘도 50/400 이라 실패한다 (계획 §6 의 "구조적 통과" 예상과 다름 — (b) 50/400 만 맞다).
#       #8 · #9 는 핀이 비어서, #10–#14 는 k6_version_ok 가 미구현(exit 2)이라 실패한다.
#       #15–#20 · #22 · #50 은 README 미갱신으로 실패, #23–#25 는 보정 폴더 인용이 없어 판정 불가로 실패한다 (보정 전까지 실패 — 계획 §6).
#       #21 · #43 은 금지 축 가드라 구조적으로 통과한다.
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../scripts/lib.sh
source "$ROOT_DIR/perf/scripts/lib.sh"

START_COMMIT="${START_COMMIT:-4cfb0288bae1a21fa1f76071df88eedf85ba4065}"
END_COMMIT="${END_COMMIT:-835231e}"
README_PATH="${README_PATH:-$ROOT_DIR/perf/README.md}"

LIB_SH="perf/scripts/lib.sh"
MIXED_JS="perf/k6/mixed_1561.js"
# 게이트 1 Q2 — 보정 실행 구성
CALIB_RANKING_VUS=20
CALIB_MIN_DURATION_MS=30000
CALIB_PROBE_TIMEOUT_MS=30000
# 게이트 1 판정 기준 — 회차 투표 p95 상한 (ms)
CALIB_P95_MAX_MS=1000
# 보정 결과 폴더 경로 (저장소 기준, 스탬프 YYYYMMDDTHHMMSSZ)
CALIB_DIR_RE='perf/results/_smoke/E0/[0-9]{8}T[0-9]{6}Z'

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
# 공용 함수 (출처: perf/checks/prep5_static.sh)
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

# inspect <이름> [-e K=V ...] — k6 inspect mixed_1561.js. stdout+stderr → <이름>.out, 종료 코드 → <이름>.rc
#   이어서 scenarios 를 "키=값" 줄로 풀어 <이름>.kv 에 쓴다 (없으면 '-'). inspect 가 실패하면 .kv 는 "count=ERR"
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
    printf 'inspect exit=0 · vote pre=%s · max=%s · rate=%s' "$(kv "$1" vote.preAllocatedVUs)" "$(kv "$1" vote.maxVUs)" "$(kv "$1" vote.rate)"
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

# refuse_reason <이름> — inspect 출력에서 'mixed_1561: 구성 거부' 뒤 사유 텍스트 (스택 위치 앞까지 — 따옴표 · 역슬래시에서 끊는다)
refuse_reason() {
  tr -d '\r' <"$WORK_DIR/$1.out" | grep -oE 'mixed_1561: 구성 거부[^"\\]*' | head -n 1 | nocomma || true
}

# ──────────────────────────────────────────────
# 기준 구성 — 기본 구성 · SMOKE=1 구성 (#17 · #20 · #22 · #23 의 기대값이 여기서 나온다)
# ──────────────────────────────────────────────
inspect base
inspect i1 -e SMOKE=1
R_DEFAULT="$(kv base vote.rate)"
PRE_DEFAULT="$(kv base vote.preAllocatedVUs)"
MAX_DEFAULT="$(kv base vote.maxVUs)"
PRE_SMOKE="$(kv i1 vote.preAllocatedVUs)"
MAX_SMOKE="$(kv i1 vote.maxVUs)"

# ──────────────────────────────────────────────
# 행 #1: SMOKE=1 투표 VU 기본값은 pre = max (= 20 × 5 = 100)
# ──────────────────────────────────────────────
BAD1="$( [ "$(rc_of i1)" = "0" ] || echo "inspect exit=$(rc_of i1)")"
BAD1="${BAD1} $(expect_kv i1 vote.rate=20 vote.preAllocatedVUs=100 vote.maxVUs=100)"
BAD1="${BAD1# }"
if [ -z "${BAD1// /}" ]; then
  pass 1 "k6 inspect -e SMOKE=1 — vote rate 20 · preAllocatedVUs 100 · maxVUs 100"
else
  fail 1 "SMOKE=1 투표 VU 기본값은 pre = max" \
    "k6 inspect -e SMOKE=1 → exit 0 · vote rate 20 · preAllocatedVUs 100 · maxVUs 100 (VOTE_RATE × 5)" \
    "$BAD1 · $(inspect_note i1)"
fi

# ──────────────────────────────────────────────
# 행 #2: 투표 VU 는 env 로 바뀐다
# ──────────────────────────────────────────────
inspect i2 -e VOTE_PRE_VUS=7 -e VOTE_MAX_VUS=9
BAD2="$( [ "$(rc_of i2)" = "0" ] || echo "inspect exit=$(rc_of i2)")"
BAD2="${BAD2} $(expect_kv i2 vote.preAllocatedVUs=7 vote.maxVUs=9)"
BAD2="${BAD2# }"
if [ -z "${BAD2// /}" ]; then
  pass 2 "k6 inspect -e VOTE_PRE_VUS=7 -e VOTE_MAX_VUS=9 — vote preAllocatedVUs 7 · maxVUs 9"
else
  fail 2 "투표 VU 는 env 로 바뀐다" \
    "k6 inspect -e VOTE_PRE_VUS=7 -e VOTE_MAX_VUS=9 → exit 0 · vote preAllocatedVUs 7 · maxVUs 9" \
    "$BAD2 · $(inspect_note i2)"
fi

# ──────────────────────────────────────────────
# 행 #3: 상한만 주면 pre = 상한
# ──────────────────────────────────────────────
inspect i3 -e VOTE_MAX_VUS=9
BAD3="$( [ "$(rc_of i3)" = "0" ] || echo "inspect exit=$(rc_of i3)")"
BAD3="${BAD3} $(expect_kv i3 vote.preAllocatedVUs=9 vote.maxVUs=9)"
BAD3="${BAD3# }"
if [ -z "${BAD3// /}" ]; then
  pass 3 "k6 inspect -e VOTE_MAX_VUS=9 — vote preAllocatedVUs 9 · maxVUs 9"
else
  fail 3 "상한만 주면 pre = 상한" \
    "k6 inspect -e VOTE_MAX_VUS=9 → exit 0 · vote preAllocatedVUs 9 · maxVUs 9" \
    "$BAD3 · $(inspect_note i3)"
fi

# ──────────────────────────────────────────────
# 행 #4: 기본 VU 는 도착률을 따른다 (VOTE_RATE × 5)
# ──────────────────────────────────────────────
inspect i4 -e VOTE_RATE=7
BAD4="$( [ "$(rc_of i4)" = "0" ] || echo "inspect exit=$(rc_of i4)")"
BAD4="${BAD4} $(expect_kv i4 vote.rate=7 vote.preAllocatedVUs=35 vote.maxVUs=35)"
BAD4="${BAD4# }"
if [ -z "${BAD4// /}" ]; then
  pass 4 "k6 inspect -e VOTE_RATE=7 — vote rate 7 · preAllocatedVUs 35 · maxVUs 35"
else
  fail 4 "기본 VU 는 도착률을 따른다" \
    "k6 inspect -e VOTE_RATE=7 → exit 0 · vote rate 7 · preAllocatedVUs 35 · maxVUs 35 (7 × 5)" \
    "$BAD4 · $(inspect_note i4)"
fi

# ──────────────────────────────────────────────
# 행 #5: pre > max 거부 (양방향-거름 — #6 이 짝)
# ──────────────────────────────────────────────
inspect i5 -e VOTE_PRE_VUS=10 -e VOTE_MAX_VUS=9
WHY5="$(refuse_reason i5)"
BAD5=()
[ "$(rc_of i5)" != "0" ] || BAD5+=("inspect exit 0 (거부 안 함)")
[ -n "$WHY5" ] || BAD5+=("출력에 'mixed_1561: 구성 거부' 없음")
if [ -n "$WHY5" ]; then
  has_num "$WHY5" 10 || BAD5+=("사유에 10 없음")
  has_num "$WHY5" 9 || BAD5+=("사유에 9 없음")
fi
if [ "${#BAD5[@]}" = "0" ]; then
  pass 5 "k6 inspect -e VOTE_PRE_VUS=10 -e VOTE_MAX_VUS=9 → exit=$(rc_of i5) · '$(printf '%s' "$WHY5" | cut -c1-200)'"
else
  fail 5 "pre > max 거부" \
    "k6 inspect -e VOTE_PRE_VUS=10 -e VOTE_MAX_VUS=9 → exit≠0 · 'mixed_1561: 구성 거부' 사유(스택 앞)에 숫자 10 · 9" \
    "$(printf '%s / ' "${BAD5[@]}" | sed 's# / $##') · 사유='$(printf '%s' "$WHY5" | cut -c1-200)' · $(inspect_note i5)"
fi

# ──────────────────────────────────────────────
# 행 #6: pre ≤ max 는 거부 안 함 (#5 의 짝) — (a) 9/9 (b) 50/400
# ──────────────────────────────────────────────
inspect i6a -e VOTE_PRE_VUS=9 -e VOTE_MAX_VUS=9
inspect i6b -e VOTE_PRE_VUS=50 -e VOTE_MAX_VUS=400
BAD6=()
B6A="$( [ "$(rc_of i6a)" = "0" ] || echo "exit=$(rc_of i6a)") $(expect_kv i6a vote.preAllocatedVUs=9 vote.maxVUs=9)"
B6B="$( [ "$(rc_of i6b)" = "0" ] || echo "exit=$(rc_of i6b)") $(expect_kv i6b vote.preAllocatedVUs=50 vote.maxVUs=400)"
[ -z "${B6A// /}" ] || BAD6+=("(a) 9/9: ${B6A# } · $(inspect_note i6a)")
[ -z "${B6B// /}" ] || BAD6+=("(b) 50/400: ${B6B# } · $(inspect_note i6b)")
if [ "${#BAD6[@]}" = "0" ]; then
  pass 6 "(a) VOTE_PRE_VUS=9 VOTE_MAX_VUS=9 → exit 0 · 9/9 / (b) 50/400 → exit 0 · 50/400"
else
  fail 6 "pre ≤ max 는 거부 안 함" \
    "(a) -e VOTE_PRE_VUS=9 -e VOTE_MAX_VUS=9 · (b) -e VOTE_PRE_VUS=50 -e VOTE_MAX_VUS=400 → 둘 다 exit 0 · 준 값 그대로 (pre · max)" \
    "$(printf '%s / ' "${BAD6[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 #7: 양의 정수 아니면 거부 — (a) VOTE_MAX_VUS=0 (b) VOTE_PRE_VUS=abc
# ──────────────────────────────────────────────
inspect i7a -e VOTE_MAX_VUS=0
inspect i7b -e VOTE_PRE_VUS=abc
BAD7=()
for pair in "i7a|VOTE_MAX_VUS" "i7b|VOTE_PRE_VUS"; do
  c="${pair%%|*}"
  envn="${pair#*|}"
  why="$(refuse_reason "$c")"
  { [ "$(rc_of "$c")" != "0" ] && printf '%s' "$why" | grep -qF -- "$envn"; } \
    || BAD7+=("$c($envn): 사유='$(printf '%s' "$why" | cut -c1-160)' · $(inspect_note "$c")")
done
if [ "${#BAD7[@]}" = "0" ]; then
  pass 7 "(a) -e VOTE_MAX_VUS=0 → exit=$(rc_of i7a) · 사유에 VOTE_MAX_VUS / (b) -e VOTE_PRE_VUS=abc → exit=$(rc_of i7b) · 사유에 VOTE_PRE_VUS"
else
  fail 7 "양의 정수 아니면 거부" \
    "(a) -e VOTE_MAX_VUS=0 · (b) -e VOTE_PRE_VUS=abc → 둘 다 exit≠0 · 'mixed_1561: 구성 거부' 사유에 그 env 이름" \
    "$(printf '%s / ' "${BAD7[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 #8: 고정 버전은 2.3.0
# ──────────────────────────────────────────────
if [ "${K6_VERSION_PIN:-}" = "2.3.0" ]; then
  pass 8 "source $LIB_SH → K6_VERSION_PIN=2.3.0"
else
  fail 8 "고정 버전은 2.3.0" "source $LIB_SH 뒤 K6_VERSION_PIN='2.3.0'" "K6_VERSION_PIN='${K6_VERSION_PIN:-}'"
fi

# ──────────────────────────────────────────────
# 행 #9: 고정 버전은 한 곳에만 — perf/scripts/*.sh · perf/k6/*.js 주석 아닌 줄의 리터럴 2.3.0
# ──────────────────────────────────────────────
HITS9=()
LIB9=0
for f in "$ROOT_DIR"/perf/scripts/*.sh "$ROOT_DIR"/perf/k6/*.js; do
  [ -f "$f" ] || continue
  rel="${f#"$ROOT_DIR"/}"
  case "$f" in
    *.sh) n="$(tr -d '\r' <"$f" | grep -vE '^[[:space:]]*#' | grep -cF '2.3.0' || true)" ;;
    *) n="$(tr -d '\r' <"$f" | grep -vE '^[[:space:]]*(//|/\*|\*)' | grep -cF '2.3.0' || true)" ;;
  esac
  if [ "$rel" = "$LIB_SH" ]; then
    LIB9="${n:-0}"
  elif [ "${n:-0}" != "0" ]; then
    HITS9+=("$rel ${n}줄")
  fi
done
if [ "$LIB9" = "1" ] && [ "${#HITS9[@]}" = "0" ]; then
  pass 9 "주석 아닌 줄의 '2.3.0' — $LIB_SH 1줄 · 그 밖의 perf/scripts/*.sh · perf/k6/*.js 0"
else
  fail 9 "고정 버전은 한 곳에만" \
    "perf/scripts/*.sh · perf/k6/*.js 의 주석 아닌 줄에서 리터럴 '2.3.0' — $LIB_SH 정확히 1줄 · 그 밖 0줄" \
    "$LIB_SH ${LIB9}줄 · 그 밖: ${HITS9[*]:-0}"
fi

# ──────────────────────────────────────────────
# 행 #10: 고정 버전 출력은 통과 (양방향-남김 — #11 · #12 가 짝)
# ──────────────────────────────────────────────
V10A='k6 v2.3.0 (commit/e088784614, go1.26.8, linux/amd64)'
V10B="$(printf 'k6.exe v2.3.0 (commit/e088784614, go1.26.8, windows/amd64)\r')"
run_fn f10a k6_version_ok "$V10A"
run_fn f10b k6_version_ok "$V10B"
BAD10=()
for c in f10a f10b; do
  { [ "$(rc_of "$c")" = "0" ] && [ ! -s "$WORK_DIR/$c.out" ]; } || BAD10+=("$c: $(fn_note "$c")")
done
if [ "${#BAD10[@]}" = "0" ]; then
  pass 10 "k6_version_ok — linux 줄 · windows 줄(+CR) 둘 다 exit 0 · stdout 빈 출력"
else
  fail 10 "고정 버전 출력은 통과" \
    "k6_version_ok '$V10A' · 'k6.exe v2.3.0 (… windows/amd64)'+CR → 둘 다 exit 0 · stdout 빈 출력" \
    "$(printf '%s / ' "${BAD10[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 #11: rc1 은 거른다
# ──────────────────────────────────────────────
V11='k6.exe v2.0.0-rc1 (commit/fb943a6a80, go1.26.2, windows/amd64)'
run_fn f11 k6_version_ok "$V11"
if [ "$(rc_of f11)" = "1" ]; then
  pass 11 "k6_version_ok '$V11' → exit 1"
else
  fail 11 "rc1 은 거른다" "k6_version_ok '$V11' → exit 정확히 1" "$(fn_note f11)"
fi

# ──────────────────────────────────────────────
# 행 #12: 부분 일치는 거른다 — v2.3.0-rc1 · v12.3.0 · v2.3.01
# ──────────────────────────────────────────────
BAD12=()
i=0
for ver in v2.3.0-rc1 v12.3.0 v2.3.01; do
  i=$((i + 1))
  run_fn "f12_$i" k6_version_ok "k6.exe $ver (commit/e088784614, go1.26.8, windows/amd64)"
  [ "$(rc_of "f12_$i")" = "1" ] || BAD12+=("$ver: $(fn_note "f12_$i")")
done
if [ "${#BAD12[@]}" = "0" ]; then
  pass 12 "k6_version_ok — v2.3.0-rc1 · v12.3.0 · v2.3.01 셋 다 exit 1"
else
  fail 12 "부분 일치는 거른다" \
    "k6_version_ok 'k6.exe <버전> (commit/…, windows/amd64)' — v2.3.0-rc1 · v12.3.0 · v2.3.01 모두 exit 1" \
    "$(printf '%s / ' "${BAD12[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 #13: 버전을 못 읽으면 통과 안 함 — 빈 문자열 · command not found
# ──────────────────────────────────────────────
run_fn f13a k6_version_ok ""
run_fn f13b k6_version_ok "bash: k6: command not found"
BAD13=()
for c in f13a f13b; do
  [ "$(rc_of "$c")" = "1" ] || BAD13+=("$c: $(fn_note "$c")")
done
if [ "${#BAD13[@]}" = "0" ]; then
  pass 13 "k6_version_ok — 빈 문자열 · 'bash: k6: command not found' 둘 다 exit 1"
else
  fail 13 "버전을 못 읽으면 통과 안 함" \
    "k6_version_ok '' · 'bash: k6: command not found' → 둘 다 exit 1" \
    "$(printf '%s / ' "${BAD13[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 #14: 설치된 k6 가 고정 버전
# ──────────────────────────────────────────────
K6_LINE14="$(k6 version 2>&1 | head -n 1 || true)"
run_fn f14 k6_version_ok "$K6_LINE14"
if [ "$(rc_of f14)" = "0" ]; then
  pass 14 "k6 version 첫 줄 '$(printf '%s' "$K6_LINE14" | tr -d '\r')' → k6_version_ok exit 0"
else
  fail 14 "설치된 k6 가 고정 버전" \
    "실제 k6 version 첫 줄 → k6_version_ok exit 0 (K6_VERSION_PIN='${K6_VERSION_PIN:-}')" \
    "첫 줄='$(printf '%s' "$K6_LINE14" | tr -d '\r')' · $(fn_note f14)"
fi

# ──────────────────────────────────────────────
# README 공용
# ──────────────────────────────────────────────
SUB13="$(subsection 1-3)"
SUB14="$(subsection 1-4)"
SEC2="$(section 2 | tr -d '\r')"

# ──────────────────────────────────────────────
# 행 #15: README §1-3 거부 목록에 k6 버전 사유
# ──────────────────────────────────────────────
LIST15="$(printf '%s\n' "$SUB13" | awk '
  index($0, "**본 측정에서는**") { started = 1; next }
  started && /^- / { print; inlist = 1; next }
  started && inlist { exit }
')"
HIT15="$(printf '%s\n' "$LIST15" | grep -F 'k6' | grep -F '2.3.0' | grep -E 'K6_VERSION_PIN|lib\.sh' | grep -F 'smoke' | grep -F '경고' || true)"
if [ -z "$SUB13" ]; then
  fail 15 "README §1-3 거부 목록에 k6 버전 사유" "'### 1-3.' 절의 본 측정 거부 목록" "'### 1-3.' 절 없음"
elif [ -n "$HIT15" ]; then
  pass 15 "§1-3 본 측정 거부 목록: '$(printf '%s' "$HIT15" | head -n 1 | cut -c1-200)'"
else
  fail 15 "README §1-3 거부 목록에 k6 버전 사유" \
    "'### 1-3.' 절 '**본 측정에서는**' 다음 '- ' 목록의 한 줄에 'k6' · '2.3.0' · ('K6_VERSION_PIN' 또는 'lib.sh') · 'smoke' · '경고'" \
    "목록 $(count_lines "$LIST15")줄 중 해당 줄 없음 — 목록: $(printf '%s' "$LIST15" | cut -c1-60 | paste -sd'/' - | cut -c1-300)"
fi

# ──────────────────────────────────────────────
# 행 #16: README §1-4 manifest(mixed) 단락에 load_out_of_range
# ──────────────────────────────────────────────
PARA16="$(printf '%s\n' "$SUB14" | paragraph_from '`manifest.json`(mixed')"
if [ -z "$PARA16" ]; then
  fail 16 "README §1-4 manifest(mixed) 단락에 load_out_of_range" "'### 1-4.' 절의 '\`manifest.json\`(mixed' 단락에 'load_out_of_range'" "그 단락 없음"
elif printf '%s' "$PARA16" | grep -qF 'load_out_of_range'; then
  pass 16 "§1-4 manifest(mixed) 단락에 load_out_of_range"
else
  fail 16 "README §1-4 manifest(mixed) 단락에 load_out_of_range" \
    "'### 1-4.' 절의 '\`manifest.json\`(mixed' 로 시작하는 단락에 'load_out_of_range'" \
    "단락 $(count_lines "$PARA16")줄에 없음"
fi

# ──────────────────────────────────────────────
# 행 #17: README §1-4 env 표에 투표 VU 두 줄 (기본값 · smoke 기본값 = k6 inspect 기본 · SMOKE=1 구성의 값)
# ──────────────────────────────────────────────
# env_row <이름> — §1-4 표에서 첫 칸에 `<이름>` 이 든 행 (CR · 천 단위 쉼표 제거)
env_row() { printf '%s\n' "$SUB14" | nocomma | awk -F'|' -v n="\`$1\`" '/^\|/ && index($2, n) { print; exit }'; }
# cell <행> <칸 번호> — '|' 로 나눈 칸 (awk 기준 — 첫 칸 = 2)
cell() { printf '%s' "$1" | awk -F'|' -v i="$2" '{ print $i }'; }
ROW17P="$(env_row VOTE_PRE_VUS)"
ROW17M="$(env_row VOTE_MAX_VUS)"
BAD17=()
if [ -z "$ROW17P" ]; then BAD17+=("첫 칸에 \`VOTE_PRE_VUS\` 인 행 없음"); fi
if [ -z "$ROW17M" ]; then BAD17+=("첫 칸에 \`VOTE_MAX_VUS\` 인 행 없음"); fi
if [ -n "$ROW17P" ] && [ "$ROW17P" = "$ROW17M" ]; then BAD17+=("두 env 가 같은 행"); fi
# row_cells <env 이름> <행> <기본값> <smoke 기본값> — 기본값 칸(둘째) · smoke 칸(셋째)에 그 수가 없으면 BAD17 에 사유
row_cells() {
  local name="$1" row="$2" vd="$3" vs="$4" d s
  [ -n "$row" ] || return 0
  d="$(cell "$row" 3)"
  s="$(cell "$row" 4)"
  { [ -n "$vd" ] && has_num "$d" "$vd"; } || BAD17+=("$name 기본값 칸 '$(printf '%s' "$d" | cut -c1-60)' 에 ${vd:-?} 없음")
  { [ -n "$vs" ] && has_num "$s" "$vs"; } || BAD17+=("$name smoke 칸 '$(printf '%s' "$s" | cut -c1-60)' 에 ${vs:-?} 없음")
}
row_cells VOTE_PRE_VUS "$ROW17P" "$PRE_DEFAULT" "$PRE_SMOKE"
row_cells VOTE_MAX_VUS "$ROW17M" "$MAX_DEFAULT" "$MAX_SMOKE"
if [ "${#BAD17[@]}" = "0" ]; then
  pass 17 "§1-4 표 — VOTE_PRE_VUS 행(기본 $PRE_DEFAULT · smoke $PRE_SMOKE) · VOTE_MAX_VUS 행(기본 $MAX_DEFAULT · smoke $MAX_SMOKE)"
else
  fail 17 "README §1-4 env 표에 투표 VU 두 줄" \
    "'### 1-4.' 표에 첫 칸 \`VOTE_PRE_VUS\` · \`VOTE_MAX_VUS\` 인 서로 다른 행, 기본값 칸 = k6 inspect 기본 구성 값(pre $PRE_DEFAULT · max $MAX_DEFAULT), smoke 칸 = SMOKE=1 값(pre $PRE_SMOKE · max $MAX_SMOKE)" \
    "$(printf '%s / ' "${BAD17[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 #18: README §1-4 에 낡은 VU 기본값 문구 없음
# ──────────────────────────────────────────────
STALE18="$(printf '%s\n' "$SUB14" | tr -d '`' | grep -nE 'preAllocatedVUs[^0-9|]{0,6}50([^0-9]|$)' \
  | grep -E 'maxVUs[^0-9|]{0,6}400([^0-9]|$)' | grep -vF '→' | grep -vF 'PREP-5' || true)"
if [ -z "$SUB14" ]; then
  fail 18 "README §1-4 에 낡은 VU 기본값 문구 없음" "'### 1-4.' 절" "'### 1-4.' 절 없음"
elif [ -z "$STALE18" ]; then
  pass 18 "§1-4 에 'preAllocatedVUs 50 · maxVUs 400' 을 기본값으로 서술한 줄 0"
else
  fail 18 "README §1-4 에 낡은 VU 기본값 문구 없음" \
    "'### 1-4.' 절에서 preAllocatedVUs 50 과 maxVUs 400 을 함께 쓴 줄('→' · 'PREP-5' 가 든 이력 줄 제외) 0" \
    "$(count_lines "$STALE18")줄 — 절 안 줄 $(printf '%s' "$STALE18" | cut -d: -f1 | paste -sd',' -): '$(printf '%s' "$STALE18" | head -n 1 | cut -d: -f2- | cut -c1-160)'"
fi

# ──────────────────────────────────────────────
# 행 #19 · #20: README §2 의 FIX-MIXED-CALIB 행
# ──────────────────────────────────────────────
ROW19="$(printf '%s\n' "$SEC2" | grep -E '^\|' | grep -F 'FIX-MIXED-CALIB' || true)"
N19="$(count_lines "$ROW19")"
MISSING19=()
if [ "$N19" != "1" ]; then
  MISSING19+=("FIX-MIXED-CALIB 가 든 표 행 ${N19}개 (기대 1)")
else
  for w in 'v2.0.0-rc1' 'v2.3.0' 'preAllocatedVUs'; do
    printf '%s' "$ROW19" | grep -qF -- "$w" || MISSING19+=("'$w'")
  done
fi
if [ "${#MISSING19[@]}" = "0" ]; then
  pass 19 "§2 표 FIX-MIXED-CALIB 행에 v2.0.0-rc1 · v2.3.0 · preAllocatedVUs"
else
  fail 19 "README §2 에 k6 교체 행" \
    "'## 2.' 표에 FIX-MIXED-CALIB 가 든 행 하나 · 그 행에 'v2.0.0-rc1' · 'v2.3.0' · 'preAllocatedVUs'" \
    "없음: ${MISSING19[*]}"
fi

# 행 #20: §2 R 서술이 k6 기본값과 맞다
RCHG20="$(printf '%s' "$ROW19" | tr -d '`' | nocomma | grep -oE '[0-9]+/s[[:space:]]*(→|->)[[:space:]]*[0-9]+/s' || true)"
BAD20=""
if [ "$N19" != "1" ]; then
  BAD20="FIX-MIXED-CALIB 행 ${N19}개 (기대 1)"
elif ! [[ "$R_DEFAULT" =~ ^[0-9]+$ ]]; then
  BAD20="k6 inspect 기본 vote.rate 를 못 읽음 ($(inspect_note base))"
elif [ "$R_DEFAULT" = "200" ]; then
  [ -z "$RCHG20" ] || BAD20="R = 200 인데 R 변경 서술: $(printf '%s' "$RCHG20" | paste -sd',' -)"
else
  printf '%s\n' "$RCHG20" | grep -qE "^200/s[[:space:]]*(→|->)[[:space:]]*$R_DEFAULT/s$" \
    || BAD20="R = $R_DEFAULT 인데 '200/s → $R_DEFAULT/s' 없음 (R 변경 서술: ${RCHG20:-없음})"
fi
if [ -z "$BAD20" ]; then
  pass 20 "k6 기본 vote.rate=$R_DEFAULT · §2 FIX-MIXED-CALIB 행 R 변경 서술: ${RCHG20:-없음}"
else
  fail 20 "§2 R 서술이 k6 기본값과 맞다" \
    "k6 기본 vote.rate ≠ 200 이면 FIX-MIXED-CALIB 행에 '200/s → <R>/s', = 200 이면 '<수>/s → <수>/s' 서술 0" \
    "$BAD20"
fi

# ──────────────────────────────────────────────
# 행 #21: PREP-5 기록 행 불변 (START_COMMIT 의 README 와 같은 텍스트)
# ──────────────────────────────────────────────
OLD21="$(cd "$ROOT_DIR" && git show "$START_COMMIT:perf/README.md" 2>/dev/null | tr -d '\r' \
  | awk 'index($0, "## 2.") == 1 { inside = 1; next } /^## / { inside = 0 } inside' | grep -F '| PREP-5 |' || true)"
NEW21="$(printf '%s\n' "$SEC2" | grep -F '| PREP-5 |' || true)"
if [ -n "$OLD21" ] && [ "$OLD21" = "$NEW21" ]; then
  pass 21 "§2 PREP-5 행 = $START_COMMIT 의 행 ($(printf '%s' "$NEW21" | wc -c | tr -d ' ')바이트)"
else
  fail 21 "PREP-5 기록 행 불변" \
    "'## 2.' 의 '| PREP-5 |' 행이 $START_COMMIT:perf/README.md 의 같은 행과 같은 텍스트" \
    "START 행 $(count_lines "$OLD21")줄 · 현재 행 $(count_lines "$NEW21")줄 · 같음=$([ "$OLD21" = "$NEW21" ] && echo 예 || echo 아니오)"
fi

# ──────────────────────────────────────────────
# 행 #22: README 에 확정 R 과 보정 폴더
# ──────────────────────────────────────────────
# §1-4 단락(빈 줄로 나눔)을 한 줄씩으로 — '보정' 과 보정 폴더 경로와 'FIX-MIXED-CALIB' 가 함께 든 단락만
#   (FIX-MIXED-READRATE 기존테스트변경 #44 — 랭킹 도착률 보정 단락 · 표를 FIX-MIXED-CALIB 보정 단락으로 세지 않는다)
PARAS22="$(printf '%s\n' "$SUB14" | awk 'BEGIN { RS = "" } { gsub(/\n/, " "); print }' | grep -F '보정' | grep -E "$CALIB_DIR_RE" | grep -F 'FIX-MIXED-CALIB' || true)"
DIRS22="$(printf '%s\n' "$PARAS22" | grep -oE "$CALIB_DIR_RE" | LC_ALL=C sort -u || true)"
N22="$(count_lines "$DIRS22")"
CALIB_DIR=""
BAD22=()
if [ -z "$PARAS22" ]; then
  BAD22+=("'### 1-4.' 절에 '보정' · perf/results/_smoke/E0/<스탬프> · 'FIX-MIXED-CALIB' 가 함께 든 단락 없음")
elif [ "$N22" != "1" ]; then
  BAD22+=("보정 단락의 보정 폴더 ${N22}개 (기대 1): $(printf '%s' "$DIRS22" | paste -sd',' -)")
else
  CALIB_DIR="$DIRS22"
  if ! [[ "$R_DEFAULT" =~ ^[0-9]+$ ]]; then
    BAD22+=("k6 inspect 기본 vote.rate 를 못 읽음")
  elif ! printf '%s' "$PARAS22" | tr -d '`' | nocomma | grep -qE "(^|[^0-9])$R_DEFAULT/s"; then
    BAD22+=("보정 단락에 확정 R '$R_DEFAULT/s' 없음")
  fi
fi
if [ "${#BAD22[@]}" = "0" ]; then
  pass 22 "§1-4 보정 단락 — 보정 폴더 $CALIB_DIR · 확정 R $R_DEFAULT/s (= k6 기본 vote.rate)"
else
  fail 22 "README 에 확정 R 과 보정 폴더" \
    "'### 1-4.' 절에 '보정' · perf/results/_smoke/E0/<YYYYMMDDTHHMMSSZ> · 'FIX-MIXED-CALIB' 가 함께 든 단락 · 보정 폴더 정확히 1개 · 그 단락에 '<R>/s' (R = k6 기본 vote.rate ${R_DEFAULT:-?})" \
    "$(printf '%s / ' "${BAD22[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 #23–#25: 보정 결과 폴더 (게이트 1 Q6 — 폴더가 없으면 판정 불가)
# ──────────────────────────────────────────────
cat >"$WORK_DIR/calib.js" <<'JS'
const fs = require("fs");
const path = require("path");
const out = (ok, msg) => process.stdout.write((ok ? "ok" : "ng") + "\t" + String(msg).replace(/[\t\r\n]+/g, " ").slice(0, 900));
const readJSON = (p) => JSON.parse(fs.readFileSync(p, "utf8"));
const num = (x) => (typeof x === "number" ? x : typeof x === "string" && x.trim() !== "" ? Number(x) : NaN);
const obj = (x) => (x && typeof x === "object" && !Array.isArray(x) ? x : null);
const J = JSON.stringify;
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
const RUNS = ["run1", "run2", "run3"];
const sums = (dir) => RUNS.map((r) => readJSON(path.join(dir, r, "k6_summary.json")));
const H = {
  // k6v — manifest k6_version (k6_version_ok 판정은 bash 가 한다)
  k6v(dir) { process.stdout.write(String(readJSON(path.join(dir, "manifest.json")).k6_version ?? "")); },
  // #23 — 기준선 조건
  r23(dir, rate, rvus, minDur, probeTo, maxVus) {
    const m = readJSON(path.join(dir, "manifest.json"));
    const bad = [];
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
      if (num(x.vote_rate) !== num(rate)) bad.push("params.mixed.vote_rate=" + J(x.vote_rate) + " (기대 " + rate + ")");
      if (num(x.ranking_vus) !== num(rvus)) bad.push("params.mixed.ranking_vus=" + J(x.ranking_vus) + " (기대 " + rvus + ")");
      if (durationMs(x.probe_timeout) !== num(probeTo)) bad.push("params.mixed.probe_timeout=" + J(x.probe_timeout) + " (기대 " + probeTo + "ms)");
      if (num(x.vote_max_vus) !== num(maxVus)) bad.push("params.mixed.vote_max_vus=" + J(x.vote_max_vus) + " (기대 " + maxVus + ")");
    }
    if (!(durationMs(p.duration) >= num(minDur))) bad.push("params.duration=" + J(p.duration) + " (기대 ≥ " + minDur + "ms)");
    bad.length ? out(false, bad.join(", ")) : out(true, "completed · mixed · smoke · E0 · applies [] · redis false · git clean · running_containers " + rc.length + "개 모두 kbo-* · params.mixed vote_rate " + x.vote_rate + " · ranking_vus " + x.ranking_vus + " · probe_timeout " + x.probe_timeout + " · vote_max_vus " + x.vote_max_vus + " · duration " + p.duration);
  },
  // #24 — 회차마다 dropped 0 · 투표 p95 ≤ 상한
  r24(dir, p95max) {
    const m = readJSON(path.join(dir, "manifest.json"));
    const runs = Array.isArray(m.runs) ? m.runs : null;
    const bad = [], note = [];
    if (!runs || runs.length !== 3) bad.push("runs " + (runs ? runs.length + "개" : "배열 아님"));
    const S = sums(dir);
    (runs || []).forEach((r, i) => {
      if (num(r.dropped_iterations) !== 0) bad.push("runs[" + i + "].dropped_iterations=" + J(r.dropped_iterations));
      const v = obj(S[i] && S[i].vote) || {};
      const p95 = num(v["p(95)"]);
      if (!(p95 <= num(p95max))) bad.push(RUNS[i] + " vote[\"p(95)\"]=" + J(v["p(95)"]) + " (기대 ≤ " + p95max + ")");
      note.push(RUNS[i] + " dropped " + r.dropped_iterations + " · p95 " + p95.toFixed(1) + "ms");
    });
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / "));
  },
  // #25 — 투표 실패 · 500 없음 · 측정 투표 전부 201 · load_out_of_range 0
  r25(dir) {
    const bad = [], note = [];
    sums(dir).forEach((s, i) => {
      const t = RUNS[i];
      const vf = obj(s.vote_failed) || {};
      if (num(vf.rate) !== 0) bad.push(t + " vote_failed.rate=" + J(vf.rate));
      const st = obj(s.vote_status);
      if (!st || J(Object.keys(st)) !== J(["201"])) bad.push(t + " vote_status=" + J(s.vote_status));
      const rl = obj(s.reflect_lag) || {};
      if (!(Number.isFinite(num(rl.votes)) && num(rl.votes) === num(rl.votes_created))) bad.push(t + " reflect_lag.votes=" + J(rl.votes) + " ≠ votes_created " + J(rl.votes_created));
      if (num(s.load_out_of_range) !== 0) bad.push(t + " load_out_of_range=" + J(s.load_out_of_range));
      note.push(t + " " + J(s.vote_status) + " · 측정 " + rl.votes_created + "/" + rl.votes);
    });
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" / ") + " · vote_failed 0 · load_out_of_range 0");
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

# calib_row <행> <동작> <기대> <판정> [인자...] — 보정 폴더가 없으면 판정 불가로 실패
CALIB_NOTE=""
CALIB_ABS=""
if [ -z "$CALIB_DIR" ]; then
  CALIB_NOTE="판정 불가 — README §1-4 보정 단락에 보정 폴더 인용이 없다 (행 #22, 게이트 1 Q6)"
elif [ ! -f "$ROOT_DIR/$CALIB_DIR/manifest.json" ]; then
  CALIB_NOTE="판정 불가 — 보정 폴더 $CALIB_DIR/manifest.json 이 이 머신에 없다 (_smoke/ 는 git 에 없다 — 게이트 1 Q6)"
else
  CALIB_ABS="$(native_path "$ROOT_DIR/$CALIB_DIR")"
fi
calib_row() {
  local row="$1" act="$2" want="$3" res v note
  shift 3
  if [ -n "$CALIB_NOTE" ]; then
    fail "$row" "$act" "$want" "$CALIB_NOTE"
    return 0
  fi
  res="$(cj "$@")"
  IFS=$'\t' read -r v note <<<"$res"
  if [ "$v" = "ok" ]; then pass "$row" "$CALIB_DIR — $note"; else fail "$row" "$act" "$want" "$CALIB_DIR — ${note:-$res}"; fi
}

# 행 #23: 보정 실행이 기준선 조건 — manifest 판정 + k6_version_ok
if [ -z "$CALIB_NOTE" ]; then
  K6V23="$(cj k6v "$CALIB_ABS")"
  run_fn f23 k6_version_ok "$K6V23"
  if [ "$(rc_of f23)" != "0" ]; then
    fail 23 "보정 실행이 기준선 조건" \
      "manifest k6_version 이 k6_version_ok 통과" \
      "$CALIB_DIR — k6_version='$K6V23' · $(fn_note f23)"
  else
    calib_row 23 "보정 실행이 기준선 조건" \
      "manifest completed · mixed · smoke true · base E0 · applies [] · redis_enabled.requested false · git.dirty false · running_containers 전부 kbo-* · params.mixed vote_rate=$R_DEFAULT · ranking_vus=$CALIB_RANKING_VUS · probe_timeout 30s · vote_max_vus=$MAX_DEFAULT · params.duration ≥ 30s" \
      r23 "$CALIB_ABS" "$R_DEFAULT" "$CALIB_RANKING_VUS" "$CALIB_MIN_DURATION_MS" "$CALIB_PROBE_TIMEOUT_MS" "$MAX_DEFAULT"
  fi
else
  calib_row 23 "보정 실행이 기준선 조건" "README 가 인용한 보정 폴더 manifest 의 기준선 조건 (헤더 #23)" r23
fi

# 행 #24: 보정 판정 — 회차마다 dropped 0 · 투표 p95 ≤ 1s
calib_row 24 "보정 판정: 회차마다 dropped 0 · 투표 p95 ≤ 1s" \
  "runs 3개 · 회차마다 runs[].dropped_iterations 0 · run<n>/k6_summary.json vote[\"p(95)\"] ≤ ${CALIB_P95_MAX_MS}ms" \
  r24 "$CALIB_ABS" "$CALIB_P95_MAX_MS"

# 행 #25: 보정에 투표 실패 · 500 없음
calib_row 25 "보정에 투표 실패 · 500 없음" \
  "회차 요약마다 vote_failed.rate 0 · vote_status 키 '201' 뿐 · reflect_lag.votes = votes_created · load_out_of_range 0" \
  r25 "$CALIB_ABS"

# ──────────────────────────────────────────────
# 행 #50: README §1-4 요약 키 설명에 vus_peak
# ──────────────────────────────────────────────
PARA50="$(printf '%s\n' "$SUB14" | paragraph_from '`run<n>/k6_summary.json`(mixed')"
if [ -z "$PARA50" ]; then
  fail 50 "README §1-4 요약 키 설명에 vus_peak" "'### 1-4.' 절의 '\`run<n>/k6_summary.json\`(mixed' 단락에 'vus_peak'" "그 단락 없음"
elif printf '%s' "$PARA50" | grep -qF 'vus_peak'; then
  pass 50 "§1-4 요약(mixed) 단락에 vus_peak"
else
  fail 50 "README §1-4 요약 키 설명에 vus_peak" \
    "'### 1-4.' 절의 '\`run<n>/k6_summary.json\`(mixed' 로 시작하는 단락에 'vus_peak'" \
    "단락 $(count_lines "$PARA50")줄에 없음"
fi

# ──────────────────────────────────────────────
# 행 #43: 측정 대상 경로 · 1학기 자산 불변 (START_COMMIT..END_COMMIT 커밋 범위 diff)
#   (E7-CODE 기존테스트변경 #64 — FIX-MIXED-CALIB 수용 커밋으로 고정, 작업 트리 · untracked 비교 제거)
#   (FIX-READ-CONNBURST 기존테스트변경 #28 — perf/k6/ranking.js 를 뺐다. 그 이슈가 첫 반복 시차 · 연결 오류 대기를 더한다.
#    읽기 부하의 실행기 · VU · 시간 · 응답 검사 불변은 perf/checks/fixconnburst_static.sh #14 · #15 가 지킨다)
# ──────────────────────────────────────────────
S43_PATHS=(server/src db k6 docker-compose.yml nginx perf/pg perf/sql perf/bases perf/docker-compose.perf.yml)
ALL43="$(cd "$ROOT_DIR" && git diff --name-only "$START_COMMIT" "$END_COMMIT" -- "${S43_PATHS[@]}" 2>&1 | tr -d '\r' | sed '/^$/d' || true)"
N43="$(count_lines "$ALL43")"
if [ "$N43" = "0" ]; then
  pass 43 "git diff --name-only $START_COMMIT $END_COMMIT -- ${S43_PATHS[*]} = 0줄"
else
  fail 43 "측정 대상 경로 · 1학기 자산 불변" \
    "$START_COMMIT..$END_COMMIT 의 ${S43_PATHS[*]} 변경 0줄" \
    "${N43}줄: $(printf '%s' "$ALL43" | paste -sd',' - | cut -c1-240)"
fi

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "FIX-MIXED-CALIB static: 전 행 통과 (#1–#25, #43, #50)"
  exit 0
fi
echo "FIX-MIXED-CALIB static: 실패 행 ${FAILED_ROWS[*]}"
exit 1
