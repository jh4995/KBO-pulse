#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-1 사이클 2 인수 검사 — 측정 기준선 변경 기록 (명세표 행 V14)
#
# 사용법:  bash perf/checks/prep1_baseline_record.sh
# 전제:    perf/README.md 에 "## 2." 측정 기준선 변경 기록 절이 있다.
# 환경변수 (기본값):
#   README_PATH=<저장소>/perf/README.md   검사할 문서
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 주의: 파일을 읽기만 한다 (컨테이너 · DB 불필요).
#       §2 표의 "작업 ID" 칸이 정확히 PREP-1 인 행만 본다 (PREP-2 · PREP-3 행과 섞이지 않게).
#       1학기 비교 영향 문구(게이트 1 결정 2)는 판정하지 않는다 — D3 핵심어 · 자리표시 · 영향 경로만 본다.
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
README_PATH="${README_PATH:-$ROOT_DIR/perf/README.md}"

# 자리표시 (채우기 전 행의 변경 칸)
PLACEHOLDER="(PREP-1 완료 시 기록)"
# 영향 경로 칸에 있어야 하는 문구
EXPECTED_PATH="DB 모드 투표"
# D3: "응답 코드만 바뀜(500→409), 쿼리 수 · SQL 불변" 의 핵심어
KEYWORDS=("500" "409" "쿼리 수" "SQL" "불변")

# ──────────────────────────────────────────────
# 공용 함수
# ──────────────────────────────────────────────
FAILED_ROWS=()

pass() { echo "[행 $1] 통과 — $2"; }
fail() {
  echo "[행 $1] 실패 — $2"
  echo "        기대: $3"
  echo "        실제: $4"
  FAILED_ROWS+=("$1")
}

# ──────────────────────────────────────────────
# 전제
# ──────────────────────────────────────────────
if [ ! -f "$README_PATH" ]; then
  echo "[전제] 문서가 없습니다 ($README_PATH)" >&2
  exit 2
fi

# §2 절 본문 ("## 2." 부터 다음 "## " 전까지)
SECTION2="$(awk '/^## 2\./ { inside = 1; next } /^## / { inside = 0 } inside' "$README_PATH")"
if [ -z "$SECTION2" ]; then
  echo "[전제] $README_PATH 에 '## 2.' 절이 없습니다" >&2
  exit 2
fi

# ──────────────────────────────────────────────
# 행 V14: 측정 기준선 변경 기록에 PREP-1 행이 채워져 있다
# - 표 칸: | 변경 | 작업 ID | 영향 경로 | 비교 가능성 영향 |
# ──────────────────────────────────────────────
ROWS_V14="$(printf '%s\n' "$SECTION2" | awk -F'|' '
  /^[[:space:]]*\|/ {
    id = $3; gsub(/^[[:space:]]+|[[:space:]]+$/, "", id)
    if (id == "PREP-1") print
  }')"
COUNT_V14="$(printf '%s' "$ROWS_V14" | grep -c '' || true)"

PROBLEMS_V14=()
if [ "$COUNT_V14" != "1" ]; then
  PROBLEMS_V14+=("PREP-1 행 ${COUNT_V14}개")
else
  if printf '%s' "$ROWS_V14" | grep -qF "$PLACEHOLDER"; then
    PROBLEMS_V14+=("자리표시 '$PLACEHOLDER' 남음")
  fi
  PATH_CELL="$(printf '%s' "$ROWS_V14" | awk -F'|' '{ c = $4; gsub(/^[[:space:]]+|[[:space:]]+$/, "", c); print c }')"
  if ! printf '%s' "$PATH_CELL" | grep -qF "$EXPECTED_PATH"; then
    PROBLEMS_V14+=("영향 경로 칸='$PATH_CELL'")
  fi
  MISSING_KW=()
  for kw in "${KEYWORDS[@]}"; do
    printf '%s' "$ROWS_V14" | grep -qF "$kw" || MISSING_KW+=("'$kw'")
  done
  if [ "${#MISSING_KW[@]}" != "0" ]; then
    PROBLEMS_V14+=("핵심어 없음: ${MISSING_KW[*]}")
  fi
fi

if [ "${#PROBLEMS_V14[@]}" = "0" ]; then
  pass V14 "§2 PREP-1 행 1개 · 자리표시 없음 · 영향 경로 '$EXPECTED_PATH' · 핵심어 ${KEYWORDS[*]} 포함"
else
  fail V14 "측정 기준선 변경 기록의 PREP-1 행" \
    "PREP-1 행 1개 · '$PLACEHOLDER' 없음 · 영향 경로에 '$EXPECTED_PATH' · 행에 '500' '409' '쿼리 수' 'SQL' '불변' 포함" \
    "$(printf '%s / ' "${PROBLEMS_V14[@]}" | sed 's# / $##')"
  printf '%s\n' "$ROWS_V14" | sed 's/^/        | /'
fi

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "PREP-1 baseline record: 전 행 통과 (V14)"
  exit 0
fi
echo "PREP-1 baseline record: 실패 행 ${FAILED_ROWS[*]}"
exit 1
