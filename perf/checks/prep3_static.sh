#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-3 인수 검사 — 파일 · git 정적 확인 (명세표 행 S1–S7)
#
# 사용법:  bash perf/checks/prep3_static.sh
# 전제:    git 저장소 안에서 실행한다. START_COMMIT 이 저장소에 있다. perf/README.md 가 있다.
# 환경변수 (기본값):
#   START_COMMIT=c34b23f                  PREP-3 시작 커밋 (행 S2 의 비교 기준)
#   README_PATH=<저장소>/perf/README.md   행 S5–S7 이 읽는 문서
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 행:   S1 LF 체크아웃 · S2 1학기 자산 불변 · S3 호스트 절대 경로 없음 · S4 리셋은 시드를 실행하지 않음 ·
#       S5 README §1 사용법 · S6 README §2 PREP-3 행 · S7 README §3 1561 차이 행
#
# 주의: 파일과 git 만 읽는다 (컨테이너 · DB 불필요).
#       행 S3 은 주석 줄까지 전 줄을 본다. 먼저 URL(스킴 2자 이상 + "://")을 지운 뒤 찾는다 — URL 은 경로가 아니다.
#         드라이브 문자: 앞 글자가 영숫자 · _ 가 아닌 "[A-Za-z]:" + "\" 또는 "/"
#         Git Bash 드라이브 경로: "/[a-z]/" 가 줄 시작 · 공백 · "=" · 따옴표 뒤에 오는 곳 (줄 중간 포함)
#         /Users/ · /home/: 어디서든
#       행 S4 는 줄 전체가 주석(# 로 시작)인 줄을 빼고 본다 — 사용법 주석은 실행이 아니다.
#         seed_perf.sql · 04_votes · 03_users 는 나머지 전 줄에서 찾는다.
#         build_template 은 echo · printf 로 시작하는 안내 줄을 더 빼고 찾는다 ("먼저 build_template.sh 를 실행" 안내).
#       README 표는 "작업 ID" 칸이 정확히 PREP-3 인 행만 본다 (출처: perf/checks/prep1_baseline_record.sh).
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../scripts/lib.sh
source "$ROOT_DIR/perf/scripts/lib.sh"

START_COMMIT="${START_COMMIT:-c34b23f}"
README_PATH="${README_PATH:-$ROOT_DIR/perf/README.md}"

RESET_SH="perf/scripts/reset_db.sh"
BUILD_SH="perf/scripts/build_template.sh"
LIB_SH="perf/scripts/lib.sh"
SEED_SQL="perf/sql/seed_perf.sql"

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
if [ ! -f "$README_PATH" ]; then
  echo "[전제] 문서가 없습니다 ($README_PATH)" >&2
  exit 2
fi

# section <번호> — README 의 "## <번호>." 절 본문 (다음 "## " 전까지)
section() { awk -v n="$1" 'index($0, "## " n ".") == 1 { inside = 1; next } /^## / { inside = 0 } inside' "$README_PATH"; }

# table_rows_with_id <절 본문> <작업 ID> — 둘째 칸(작업 ID)이 정확히 그 값인 표 행
table_rows_with_id() {
  printf '%s\n' "$1" | awk -F'|' -v want="$2" '
    /^[[:space:]]*\|/ {
      id = $3; gsub(/^[[:space:]]+|[[:space:]]+$/, "", id)
      if (id == want) print
    }'
}

# count_lines <문자열> — 빈 문자열이면 0
count_lines() { printf '%s' "$1" | grep -c '' || true; }

# ──────────────────────────────────────────────
# 행 S1: 새 sh, sql, conf 는 LF 로 체크아웃된다
# ──────────────────────────────────────────────
S1_PATHS=("$RESET_SH" "$SEED_SQL" "perf/pg/base.conf")
OUT_S1="$(cd "$ROOT_DIR" && git check-attr eol -- "${S1_PATHS[@]}" 2>&1 | tr -d '\r' || true)"
PROBLEMS_S1=()
for p in "${S1_PATHS[@]}"; do
  line="$(printf '%s\n' "$OUT_S1" | grep -F "$p: eol: " | head -n 1 || true)"
  [ "$line" = "$p: eol: lf" ] || PROBLEMS_S1+=("${line:-$p: 출력 없음}")
done
if [ "${#PROBLEMS_S1[@]}" = "0" ]; then
  pass S1 "git check-attr eol — 세 경로 모두 eol: lf"
else
  fail S1 "새 sh · sql · conf 의 LF 체크아웃" \
    "$RESET_SH · $SEED_SQL · perf/pg/base.conf 모두 'eol: lf'" \
    "$(printf '%s / ' "${PROBLEMS_S1[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 S2: 1학기 자산을 건드리지 않는다
# - START_COMMIT 대비 작업 트리 diff (커밋 · 미커밋) + untracked
# ──────────────────────────────────────────────
S2_PATHS=(db/ k6/ docker-compose.yml)
DIFF_S2="$(cd "$ROOT_DIR" && git diff --name-only "$START_COMMIT" -- "${S2_PATHS[@]}" 2>&1 | tr -d '\r' || true)"
UNTRACKED_S2="$(cd "$ROOT_DIR" && git ls-files --others --exclude-standard -- "${S2_PATHS[@]}" 2>&1 | tr -d '\r' || true)"
ALL_S2="$(printf '%s\n%s\n' "$DIFF_S2" "$UNTRACKED_S2" | sed '/^$/d' || true)"
N_S2="$(count_lines "$ALL_S2")"
if [ "$N_S2" = "0" ]; then
  pass S2 "git diff --name-only $START_COMMIT -- db/ k6/ docker-compose.yml + untracked = 0줄"
else
  fail S2 "1학기 자산 불변" \
    "$START_COMMIT 대비 db/ · k6/ · docker-compose.yml 변경 · untracked 0줄" \
    "${N_S2}줄: $(printf '%s' "$ALL_S2" | paste -sd',' - | cut -c1-240)"
fi

# ──────────────────────────────────────────────
# 행 S3: 새 스크립트 · SQL 에 호스트 절대 경로가 없다
# ──────────────────────────────────────────────
S3_FILES=("$BUILD_SH" "$RESET_SH" "$LIB_SH" "$SEED_SQL")
SQ="'"
S3_PATTERNS=(
  '(^|[^A-Za-z0-9_])[A-Za-z]:[\\/]'
  "(^|[[:space:]=\"$SQ])/[a-z]/"
  '/Users/'
  '/home/'
)

# strip_urls <파일> — CR 을 빼고 URL(스킴 2자 이상 + "://" + 공백 · 따옴표 · <> 전까지)을 <URL> 로 바꾼다.
#   줄 단위 치환이라 줄 번호는 그대로다. 스킴이 1자인 "C://" 는 URL 로 보지 않는다 (드라이브 문자로 걸린다)
strip_urls() { tr -d '\r' <"$1" | sed -E "s#[A-Za-z][A-Za-z0-9+.-]+://[^[:space:]\"$SQ<>]*#<URL>#g"; }

PROBLEMS_S3=()
for f in "${S3_FILES[@]}"; do
  if [ ! -f "$ROOT_DIR/$f" ]; then
    PROBLEMS_S3+=("$f 파일 없음")
    continue
  fi
  for pat in "${S3_PATTERNS[@]}"; do
    hits="$(strip_urls "$ROOT_DIR/$f" | LC_ALL=C grep -nE -- "$pat" | head -3 | paste -sd',' - || true)"
    [ -z "$hits" ] || PROBLEMS_S3+=("$f 패턴 '$pat': $hits")
  done
done
if [ "${#PROBLEMS_S3[@]}" = "0" ]; then
  pass S3 "${S3_FILES[*]} — 드라이브 문자 · /<드라이브>/(줄 시작 · 공백 · = · 따옴표 뒤) · /Users/ · /home/ 0 (URL 제외)"
else
  fail S3 "호스트 절대 경로 없음" \
    "${S3_FILES[*]} 모두 존재 · URL 을 뺀 전 줄에 '[A-Za-z]:[\\/]' · '/[a-z]/'(줄 시작 · 공백 · = · 따옴표 뒤) · '/Users/' · '/home/' 0" \
    "$(printf '%s / ' "${PROBLEMS_S3[@]}" | sed 's# / $##' | cut -c1-400)"
fi

# ──────────────────────────────────────────────
# 행 S4: 리셋은 시드를 실행하지 않는다
# - reset_db.sh 본문 + 그것이 (직접 · 간접으로) 부르는 lib.sh 함수 본문 (주석 줄 제외)
# - seed_perf.sql · 04_votes · 03_users: 전 줄 / build_template: echo · printf 로 시작하는 안내 줄 제외
# ──────────────────────────────────────────────
S4_WORDS_ALL=('seed_perf.sql' '04_votes' '03_users')
S4_WORDS_NOTICE_OK=('build_template')
# grep -n 출력("<번호>:<줄>")에서 echo · printf 로 시작하는 줄
S4_NOTICE_LINE='^[0-9]+:[[:space:]]*(echo|printf)([[:space:]]|$)'

# strip_comments <파일> — CR 과 줄 전체 주석을 뺀다
strip_comments() { tr -d '\r' <"$1" | grep -vE '^[[:space:]]*#' || true; }

# lib_function_body <이름> — lib.sh 의 "<이름>() {" 부터 첫 "}" 줄까지
lib_function_body() {
  tr -d '\r' <"$ROOT_DIR/$LIB_SH" | awk -v fn="$1" '
    $0 ~ "^" fn "\\(\\)[[:space:]]*\\{" { inside = 1 }
    inside { print }
    inside && /^}/ { inside = 0 }' | grep -vE '^[[:space:]]*#' || true
}

PROBLEMS_S4=()
USED_S4=()
if [ ! -f "$ROOT_DIR/$RESET_SH" ]; then
  PROBLEMS_S4+=("$RESET_SH 파일 없음")
else
  LIB_FUNCS="$(tr -d '\r' <"$ROOT_DIR/$LIB_SH" | sed -nE 's/^([A-Za-z_][A-Za-z0-9_]*)\(\)[[:space:]]*\{.*/\1/p')"
  BODY_S4="$(strip_comments "$ROOT_DIR/$RESET_SH")"
  # 호출 닫힘 — 새로 찾은 함수 본문에서 다시 찾는다
  frontier="$BODY_S4"
  while :; do
    added=0
    for fn in $LIB_FUNCS; do
      case " ${USED_S4[*]-} " in *" $fn "*) continue ;; esac
      if printf '%s\n' "$frontier" | grep -qE "(^|[^A-Za-z0-9_])$fn([^A-Za-z0-9_]|$)"; then
        USED_S4+=("$fn")
        added=1
      fi
    done
    [ "$added" = "1" ] || break
    frontier=""
    for fn in "${USED_S4[@]}"; do frontier="$frontier"$'\n'"$(lib_function_body "$fn")"; done
  done
  ALL_S4="$BODY_S4"
  for fn in ${USED_S4[@]+"${USED_S4[@]}"}; do ALL_S4="$ALL_S4"$'\n'"$(lib_function_body "$fn")"; done
  for w in "${S4_WORDS_ALL[@]}"; do
    hits="$(printf '%s\n' "$ALL_S4" | grep -nF -- "$w" | head -3 | paste -sd',' - || true)"
    [ -z "$hits" ] || PROBLEMS_S4+=("'$w': $hits")
  done
  for w in "${S4_WORDS_NOTICE_OK[@]}"; do
    hits="$(printf '%s\n' "$ALL_S4" | grep -nF -- "$w" | grep -vE -- "$S4_NOTICE_LINE" | head -3 | paste -sd',' - || true)"
    [ -z "$hits" ] || PROBLEMS_S4+=("'$w'(echo · printf 안내 줄 밖): $hits")
  done
fi
USED_S4_TEXT="${USED_S4[*]-}"
if [ "${#PROBLEMS_S4[@]}" = "0" ]; then
  pass S4 "$RESET_SH + lib.sh 함수[${USED_S4_TEXT:-없음}] — seed_perf.sql · 04_votes · 03_users 참조 0 · build_template 참조 0 (echo · printf 안내 줄 제외)"
else
  fail S4 "리셋은 시드를 실행하지 않음" \
    "$RESET_SH 와 그것이 쓰는 lib.sh 함수 본문(주석 줄 제외)에 seed_perf.sql · 04_votes · 03_users 0 · echo · printf 로 시작하는 안내 줄 밖의 build_template 0" \
    "lib.sh 함수[${USED_S4_TEXT:-없음}] · $(printf '%s / ' "${PROBLEMS_S4[@]}" | sed 's# / $##' | cut -c1-400)"
fi

# ──────────────────────────────────────────────
# 행 S5: README §1 에 템플릿 · 리셋 사용법
# ──────────────────────────────────────────────
SECTION1="$(section 1)"
S5_WORDS=('build_template.sh' 'reset_db.sh' 'kbo_perf_template' 'kbo_s1_snapshot' 'setseed')
MISSING_S5=()
if [ -z "$SECTION1" ]; then
  MISSING_S5+=("'## 1.' 절 없음")
else
  for w in "${S5_WORDS[@]}"; do
    printf '%s' "$SECTION1" | grep -qF -- "$w" || MISSING_S5+=("'$w'")
  done
fi
if [ "${#MISSING_S5[@]}" = "0" ]; then
  pass S5 "§1 에 ${S5_WORDS[*]} 모두 있음"
else
  fail S5 "README §1 템플릿 · 리셋 사용법" \
    "'## 1.' 절에 ${S5_WORDS[*]} 모두" \
    "없음: ${MISSING_S5[*]}"
fi

# ──────────────────────────────────────────────
# 행 S6: README §2 PREP-3 행 구체화
# ──────────────────────────────────────────────
ROWS_S6="$(table_rows_with_id "$(section 2)" "PREP-3")"
N_S6="$(count_lines "$ROWS_S6")"
PROBLEMS_S6=()
if [ "$N_S6" != "1" ]; then
  PROBLEMS_S6+=("PREP-3 행 ${N_S6}개")
else
  for w in '300,000' '1,000,000'; do
    printf '%s' "$ROWS_S6" | grep -qF -- "$w" || PROBLEMS_S6+=("'$w' 없음")
  done
fi
if [ "${#PROBLEMS_S6[@]}" = "0" ]; then
  pass S6 "§2 PREP-3 행 1개 · 300,000 · 1,000,000 포함"
else
  fail S6 "README §2 PREP-3 행 구체화" \
    "'## 2.' 표에 작업 ID 칸 = PREP-3 인 행 1개 · '300,000' · '1,000,000' 포함" \
    "$(printf '%s / ' "${PROBLEMS_S6[@]}" | sed 's# / $##')"
  [ -z "$ROWS_S6" ] || printf '%s\n' "$ROWS_S6" | sed 's/^/        | /'
fi

# ──────────────────────────────────────────────
# 행 S7: README §3 에 1561 차이 행
# ──────────────────────────────────────────────
SECTION3="$(section 3)"
ROWS_S7="$(printf '%s\n' "$SECTION3" | grep -E '^[[:space:]]*\|' \
  | grep -F -- '1561' | grep -F -- '196,244' | grep -F -- '200,000' | grep -F -- '1.9%' || true)"
N_S7="$(count_lines "$ROWS_S7")"
if [ -n "$SECTION3" ] && [ "$N_S7" = "1" ]; then
  pass S7 "§3 표에 1561 · 196,244 · 200,000 · 1.9% 를 모두 담은 행 1개"
else
  fail S7 "README §3 1561 차이 행" \
    "'## 3.' 표에 '1561' · '196,244' · '200,000' · '1.9%' 를 모두 담은 행 1개" \
    "$([ -n "$SECTION3" ] && echo "그런 행 ${N_S7}개" || echo "'## 3.' 절 없음")"
fi

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "PREP-3 static: 전 행 통과 (S1–S7)"
  exit 0
fi
echo "PREP-3 static: 실패 행 ${FAILED_ROWS[*]}"
exit 1
