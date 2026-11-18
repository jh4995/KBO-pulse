#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-4 인수 검사 — 파일 · git · k6 inspect 정적 확인 (명세표 행 S1–S12)
#
# 사용법:  bash perf/checks/prep4_static.sh
# 전제:    git 저장소 안에서 실행한다. START_COMMIT · END_COMMIT 이 저장소에 있다. perf/README.md 가 있다.
#          k6 · node 가 있다 (k6 inspect 출력 · SQL 비교를 node 로 판정한다). 컨테이너는 쓰지 않는다.
# 환경변수 (기본값):
#   START_COMMIT=afb5cf2                  PREP-4 시작 커밋 (행 S5 의 비교 기준)
#   END_COMMIT=0dc2d4e                    PREP-4 수용 커밋 (행 S5 의 비교 끝 — E7-CODE 기존테스트변경 #62: 이후 이슈의 정당한 변경
#                                         (E7-CODE 의 server/src · perf/docker-compose.perf.yml)으로 HEAD 비교가 깨짐, 그 이슈의 수용 커밋으로 고정)
#   README_PATH=<저장소>/perf/README.md   행 S12 가 읽는 문서
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 행:   S1 실험 폴더 카드 추적 · S2 smoke 출력 · lock · 루트 results 무시 · S3 기존 무시 대상 유지 ·
#       S4 E0 기준 목록은 빈 파일 · S5 1학기 자산 · 측정 대상 코드 · PG 기준 설정 불변 · S6 ranking.js 기본값 ·
#       S7 ranking.js __ENV · S8 원격 import 없음 (FIX-READ-CONNBURST #26 — sleep 판정 제거) · S9 EXPLAIN SQL = 측정 대상 랭킹 SQL ·
#       S10 호스트 절대 경로 없음 · S11 run_compose_sh 정의 · 호출 짝 · S12 README §1 측정 사용법
#
# 주의: S1–S3 은 `git check-ignore -q` 의 종료 코드로 판정한다 (0 = 무시, 1 = 무시 안 함).
#       S6 · S7 은 `k6 inspect` 의 scenarios 가 정확히 1개이고 그 시나리오의 executor · vus · duration 을 본다.
#       S8 은 줄 전체가 주석(//, /*, * 로 시작)인 줄을 빼고 찾는다.
#       S9 는 voteModel.js 의 getRankingByGame 첫 템플릿 문자열과 explain_ranking.sql 의
#         "PREPARE <이름>[(타입)] AS <본문>;" 본문을 공백 정규화(연속 공백 → 1칸, 앞뒤 공백 · 끝 ; 제거)해 비교하고,
#         "EXPLAIN (<옵션>) EXECUTE <같은 이름>(1561, 5)" 의 옵션에 ANALYZE · BUFFERS 가 있는지 본다 (-- 주석 줄 제외).
#       S10 은 prep3_static.sh S3 과 같은 패턴 (URL 을 지운 뒤 찾는다).
#       S11 은 lib.sh 의 "run_compose_sh() {" 정의와 run_experiment.sh 의 주석 아닌 줄의 run_compose_sh 호출을 본다.
#       S5 의 diff 범위: db · k6 · docker-compose.yml · nginx · server/src · perf/pg/base.conf · perf/docker-compose.perf.yml.
#         비교는 START_COMMIT..END_COMMIT 커밋 범위만 (작업 트리 · untracked 는 보지 않는다) — 뜻 = "PREP-4 가 범위 밖을 건드리지 않았다"
#         (E7-CODE 기존테스트변경 #62 — 그 전에는 START_COMMIT 대비 작업 트리 diff + untracked).
#
# RED 기록 (계획 §11): S5 · S8 · S10 은 금지 축 가드라 RED(stub)에서 구조적으로 통과한다 — stub 이 감시 경로를 건드리지 않고
#       (S5), ranking.js stub 에 import · sleep 이 없으며 (S8), 새 파일 stub 에 절대 경로가 없기 때문이다 (S10).
#       감도는 verifier 가 변이 실행으로 확인했다 (S5: START_COMMIT=223fe09 → voteService.js 검출, S8 · S10: 합성 파일 검출).
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../scripts/lib.sh
source "$ROOT_DIR/perf/scripts/lib.sh"

START_COMMIT="${START_COMMIT:-afb5cf2}"
END_COMMIT="${END_COMMIT:-0dc2d4e}"
README_PATH="${README_PATH:-$ROOT_DIR/perf/README.md}"

RUN_SH="perf/scripts/run_experiment.sh"
LIB_SH="perf/scripts/lib.sh"
RANKING_JS="perf/k6/ranking.js"
SNAPSHOT_SQL="perf/sql/snapshot_stats.sql"
EXPLAIN_SQL="perf/sql/explain_ranking.sql"
VOTE_MODEL="server/src/models/voteModel.js"
E0_LIST="perf/bases/E0.list"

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
for cmd in k6 node; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "[전제] $cmd 가 없습니다" >&2
    exit 2
  fi
done

# section <번호> — README 의 "## <번호>." 절 본문 (다음 "## " 전까지)
section() { awk -v n="$1" 'index($0, "## " n ".") == 1 { inside = 1; next } /^## / { inside = 0 } inside' "$README_PATH"; }

# count_lines <문자열> — 빈 문자열이면 0
count_lines() { printf '%s' "$1" | grep -c '' || true; }

# ignored_rc <경로> — git check-ignore -q 종료 코드 (0 = 무시, 1 = 무시 안 함, 그 밖 = 오류)
ignored_rc() {
  local rc=0
  (cd "$ROOT_DIR" && git check-ignore -q -- "$1") >/dev/null 2>&1 || rc=$?
  printf '%s' "$rc"
}

# k6_scenario [-e K=V ...] — k6 inspect 결과에서 "시나리오 수|executor|vus|duration" (실패하면 "ERR:<메시지>")
k6_scenario() {
  local out rc=0
  out="$(cd "$ROOT_DIR" && MSYS_NO_PATHCONV=1 k6 inspect "$@" "$RANKING_JS" 2>&1)" || rc=$?
  if [ "$rc" != "0" ]; then
    printf 'ERR:exit=%s %s' "$rc" "$(printf '%s' "$out" | tr -d '\r' | tail -3 | tr '\n' ' ' | cut -c1-200)"
    return 0
  fi
  printf '%s' "$out" | node -e '
    let s = "";
    process.stdin.on("data", (d) => (s += d));
    process.stdin.on("end", () => {
      try {
        const j = JSON.parse(s);
        const sc = j.scenarios || {};
        const names = Object.keys(sc);
        if (names.length !== 1) { process.stdout.write(names.length + "|-|-|-"); return; }
        const x = sc[names[0]];
        process.stdout.write([1, x.executor, x.vus, x.duration].join("|"));
      } catch (e) {
        process.stdout.write("ERR:inspect 출력이 JSON 이 아님 — " + e.message);
      }
    });'
}

# ──────────────────────────────────────────────
# 행 S1: 실험 폴더의 카드는 추적된다
# ──────────────────────────────────────────────
RC_S1="$(ignored_rc perf/results/E0/card.md)"
if [ "$RC_S1" = "1" ]; then
  pass S1 "git check-ignore perf/results/E0/card.md exit=1 (무시 안 함)"
else
  RULE_S1="$(cd "$ROOT_DIR" && git check-ignore -v -- perf/results/E0/card.md 2>&1 | tr -d '\r' || true)"
  fail S1 "실험 폴더의 카드는 추적된다" \
    "git check-ignore perf/results/E0/card.md exit=1" \
    "exit=$RC_S1 · 걸린 규칙: ${RULE_S1:-없음}"
fi

# ──────────────────────────────────────────────
# 행 S2: smoke 출력 · lock · 루트 results 는 무시된다
# ──────────────────────────────────────────────
S2_PATHS=(perf/results/_smoke/x/manifest.json perf/.experiment.lock results/ranking_time_DB.json)
PROBLEMS_S2=()
for p in "${S2_PATHS[@]}"; do
  rc="$(ignored_rc "$p")"
  [ "$rc" = "0" ] || PROBLEMS_S2+=("$p exit=$rc")
done
if [ "${#PROBLEMS_S2[@]}" = "0" ]; then
  pass S2 "git check-ignore ${S2_PATHS[*]} — 셋 다 exit=0 (무시)"
else
  fail S2 "smoke 출력 · lock · 루트 results 는 무시된다" \
    "git check-ignore ${S2_PATHS[*]} 셋 다 exit=0" \
    "$(printf '%s / ' "${PROBLEMS_S2[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 S3: 기존 무시 대상이 유지된다 (회귀)
# ──────────────────────────────────────────────
S3_PATHS=(.env server/node_modules/x db/seed/csv_data/x)
PROBLEMS_S3=()
for p in "${S3_PATHS[@]}"; do
  rc="$(ignored_rc "$p")"
  [ "$rc" = "0" ] || PROBLEMS_S3+=("$p exit=$rc")
done
if [ "${#PROBLEMS_S3[@]}" = "0" ]; then
  pass S3 "git check-ignore ${S3_PATHS[*]} — 모두 exit=0 (무시)"
else
  fail S3 "기존 무시 대상이 유지된다" \
    "git check-ignore ${S3_PATHS[*]} 모두 exit=0" \
    "$(printf '%s / ' "${PROBLEMS_S3[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 S4: E0 기준 목록은 빈 파일이다
# ──────────────────────────────────────────────
if [ -f "$ROOT_DIR/$E0_LIST" ]; then
  SIZE_S4="$(stat -c '%s' -- "$ROOT_DIR/$E0_LIST" 2>/dev/null || echo '?')"
  if [ "$SIZE_S4" = "0" ]; then
    pass S4 "$E0_LIST 존재 · 크기 0"
  else
    fail S4 "E0 기준 목록은 빈 파일이다" "$E0_LIST 존재 · 크기 0" "존재 · 크기 $SIZE_S4"
  fi
else
  fail S4 "E0 기준 목록은 빈 파일이다" "$E0_LIST 존재 · 크기 0" "파일 없음"
fi

# ──────────────────────────────────────────────
# 행 S5: 1학기 자산과 측정 대상 코드를 건드리지 않는다
# - START_COMMIT..END_COMMIT 커밋 범위 diff (E7-CODE 기존테스트변경 #62 — PREP-4 수용 커밋으로 고정, 작업 트리 · untracked 비교 제거)
# ──────────────────────────────────────────────
S5_PATHS=(db k6 docker-compose.yml nginx server/src perf/pg/base.conf perf/docker-compose.perf.yml)
ALL_S5="$(cd "$ROOT_DIR" && git diff --name-only "$START_COMMIT" "$END_COMMIT" -- "${S5_PATHS[@]}" 2>&1 | tr -d '\r' | sed '/^$/d' || true)"
N_S5="$(count_lines "$ALL_S5")"
if [ "$N_S5" = "0" ]; then
  pass S5 "git diff --name-only $START_COMMIT $END_COMMIT -- ${S5_PATHS[*]} = 0줄"
else
  fail S5 "1학기 자산과 측정 대상 코드를 건드리지 않는다" \
    "$START_COMMIT..$END_COMMIT 의 ${S5_PATHS[*]} 변경 0줄" \
    "${N_S5}줄: $(printf '%s' "$ALL_S5" | paste -sd',' - | cut -c1-240)"
fi

# ──────────────────────────────────────────────
# 행 S6: ranking.js 기본값은 400 VU · 2분 · constant-vus
# ──────────────────────────────────────────────
OUT_S6="$(k6_scenario)"
if [ "$OUT_S6" = "1|constant-vus|400|2m0s" ]; then
  pass S6 "k6 inspect $RANKING_JS — 시나리오 1개 · executor constant-vus · vus 400 · duration 2m0s"
else
  fail S6 "ranking.js 기본값은 400 VU · 2분 · constant-vus" \
    "k6 inspect 의 scenarios 1개 (시나리오 수|executor|vus|duration) = 1|constant-vus|400|2m0s" \
    "${OUT_S6:-출력 없음}"
fi

# ──────────────────────────────────────────────
# 행 S7: VU · 시간을 __ENV 로 바꿀 수 있다
# ──────────────────────────────────────────────
OUT_S7="$(k6_scenario -e VUS=7 -e DURATION=3s)"
S7_VUS="$(printf '%s' "$OUT_S7" | cut -d'|' -f3)"
S7_DUR="$(printf '%s' "$OUT_S7" | cut -d'|' -f4)"
S7_N="$(printf '%s' "$OUT_S7" | cut -d'|' -f1)"
if [ "$S7_N" = "1" ] && [ "$S7_VUS" = "7" ] && [ "$S7_DUR" = "3s" ]; then
  pass S7 "k6 inspect -e VUS=7 -e DURATION=3s — vus 7 · duration 3s"
else
  fail S7 "VU · 시간을 __ENV 로 바꿀 수 있다" \
    "k6 inspect -e VUS=7 -e DURATION=3s 의 scenarios 1개 · vus 7 · duration 3s" \
    "(시나리오 수|executor|vus|duration) = ${OUT_S7:-출력 없음}"
fi

# ──────────────────────────────────────────────
# 행 S8: ranking.js 는 원격 import 가 없다
#   (FIX-READ-CONNBURST 기존테스트변경 #26 — sleep 판정을 뺐다. 그 이슈가 첫 반복 전 VU 별 시차와
#    연결 실패(status 0) 뒤 짧은 대기를 sleep 으로 더한다. "정상 응답 · HTTP 오류 경로에는 sleep 없음"은
#    perf/checks/fixconnburst_static.sh #6 · #7 이 실행으로 지킨다)
# ──────────────────────────────────────────────
if [ ! -f "$ROOT_DIR/$RANKING_JS" ]; then
  fail S8 "ranking.js 는 원격 import 가 없다" "$RANKING_JS 존재 · 원격 import 0" "파일 없음"
else
  CODE_S8="$(tr -d '\r' <"$ROOT_DIR/$RANKING_JS" | grep -vE '^[[:space:]]*(//|/\*|\*)' || true)"
  IMPORT_S8="$(printf '%s\n' "$CODE_S8" | grep -nE "import[^;]*[\"'\`]https?://" | head -3 | paste -sd',' - || true)"
  if [ -z "$IMPORT_S8" ]; then
    pass S8 "$RANKING_JS (주석 줄 제외) — 원격 import 0"
  else
    fail S8 "ranking.js 는 원격 import 가 없다" \
      "주석 줄을 뺀 $RANKING_JS 에 import … \"http(s)://\" 0" \
      "원격 import: $IMPORT_S8"
  fi
fi

# ──────────────────────────────────────────────
# 행 S9: EXPLAIN SQL 이 측정 대상 랭킹 SQL 과 같다
# ──────────────────────────────────────────────
OUT_S9="$(cd "$ROOT_DIR" && MSYS_NO_PATHCONV=1 node -e '
  const fs = require("fs");
  const norm = (s) => s.replace(/\s+/g, " ").trim().replace(/;\s*$/, "").trim();
  const out = [];
  let model = null, prep = null, ok = true;
  try {
    const js = fs.readFileSync(process.argv[1], "utf8");
    const i = js.indexOf("async function getRankingByGame");
    const m = i < 0 ? null : js.slice(i).match(/`([\s\S]*?)`/);
    if (!m) { out.push("voteModel.js 에서 getRankingByGame SQL 을 찾지 못함"); ok = false; } else model = norm(m[1]);
  } catch (e) { out.push("voteModel.js 읽기 실패 " + e.message); ok = false; }
  let sql = "";
  try {
    sql = fs.readFileSync(process.argv[2], "utf8").split(/\r?\n/).filter((l) => !/^\s*--/.test(l)).join("\n");
  } catch (e) { out.push("explain_ranking.sql 읽기 실패 " + e.message); ok = false; }
  const p = sql.match(/PREPARE\s+([A-Za-z_][A-Za-z0-9_]*)\s*(\([^)]*\))?\s+AS\s+([\s\S]*?);/i);
  if (!p) { out.push("PREPARE <이름> AS <SQL>; 없음"); ok = false; }
  else {
    prep = norm(p[3]);
    if (model !== null && prep !== model) { out.push("PREPARE 본문 ≠ 랭킹 SQL — PREPARE: " + prep.slice(0, 200)); ok = false; }
    const e = sql.match(/EXPLAIN\s*\(([^)]*)\)\s*EXECUTE\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(([^)]*)\)/i);
    if (!e) { out.push("EXPLAIN (…) EXECUTE <이름>(…) 없음"); ok = false; }
    else {
      const opts = e[1].split(",").map((x) => x.trim().split(/\s+/)[0].toUpperCase());
      if (!opts.includes("ANALYZE") || !opts.includes("BUFFERS")) { out.push("EXPLAIN 옵션=" + e[1].trim()); ok = false; }
      if (e[2].toLowerCase() !== p[1].toLowerCase()) { out.push("EXECUTE 이름 " + e[2] + " ≠ PREPARE 이름 " + p[1]); ok = false; }
      const args = e[3].replace(/\s+/g, "");
      if (args !== "1561,5") { out.push("EXECUTE 인자=(" + e[3].trim() + ")"); ok = false; }
    }
  }
  process.stdout.write((ok ? "ok" : "ng") + "\t" + (ok ? "PREPARE 본문 = 랭킹 SQL · EXPLAIN (" + "ANALYZE, BUFFERS) EXECUTE (1561, 5)" : out.join(" / ")));
' "$VOTE_MODEL" "$EXPLAIN_SQL" 2>&1 || true)"
IFS=$'\t' read -r V_S9 N_S9 <<<"$OUT_S9"
if [ "$V_S9" = "ok" ]; then
  pass S9 "$EXPLAIN_SQL — $N_S9"
else
  fail S9 "EXPLAIN SQL 이 측정 대상 랭킹 SQL 과 같다" \
    "$EXPLAIN_SQL 의 PREPARE 본문(공백 정규화) = $VOTE_MODEL getRankingByGame SQL · EXPLAIN 옵션에 ANALYZE · BUFFERS · EXECUTE 인자 (1561, 5)" \
    "${N_S9:-$OUT_S9}"
fi

# ──────────────────────────────────────────────
# 행 S10: 새 파일에 호스트 절대 경로가 없다 (패턴 출처: perf/checks/prep3_static.sh S3)
# ──────────────────────────────────────────────
S10_FILES=("$RUN_SH" "$LIB_SH" "$RANKING_JS" "$SNAPSHOT_SQL" "$EXPLAIN_SQL")
SQ="'"
S10_PATTERNS=(
  '(^|[^A-Za-z0-9_])[A-Za-z]:[\\/]'
  "(^|[[:space:]=\"$SQ])/[a-z]/"
  '/Users/'
  '/home/'
)

# strip_urls <파일> — CR 을 빼고 URL(스킴 2자 이상 + "://")을 <URL> 로 바꾼다 (출처: prep3_static.sh)
strip_urls() { tr -d '\r' <"$1" | sed -E "s#[A-Za-z][A-Za-z0-9+.-]+://[^[:space:]\"$SQ<>\`]*#<URL>#g"; }

PROBLEMS_S10=()
for f in "${S10_FILES[@]}"; do
  if [ ! -f "$ROOT_DIR/$f" ]; then
    PROBLEMS_S10+=("$f 파일 없음")
    continue
  fi
  for pat in "${S10_PATTERNS[@]}"; do
    hits="$(strip_urls "$ROOT_DIR/$f" | LC_ALL=C grep -nE -- "$pat" | head -3 | paste -sd',' - || true)"
    [ -z "$hits" ] || PROBLEMS_S10+=("$f 패턴 '$pat': $hits")
  done
done
if [ "${#PROBLEMS_S10[@]}" = "0" ]; then
  pass S10 "${S10_FILES[*]} — 드라이브 문자 · /<드라이브>/ · /Users/ · /home/ 0 (URL 제외)"
else
  fail S10 "새 파일에 호스트 절대 경로가 없다" \
    "${S10_FILES[*]} 모두 존재 · URL 을 뺀 전 줄에 절대 경로 패턴 0" \
    "$(printf '%s / ' "${PROBLEMS_S10[@]}" | sed 's# / $##' | cut -c1-400)"
fi

# ──────────────────────────────────────────────
# 행 S11: run_compose_sh 는 run_experiment 가 쓸 때만 있다 (D9)
# ──────────────────────────────────────────────
DEF_S11=0
CALL_S11=0
tr -d '\r' <"$ROOT_DIR/$LIB_SH" | grep -qE '^run_compose_sh\(\)[[:space:]]*\{' && DEF_S11=1
if [ -f "$ROOT_DIR/$RUN_SH" ]; then
  tr -d '\r' <"$ROOT_DIR/$RUN_SH" | grep -vE '^[[:space:]]*#' \
    | grep -qE '(^|[^A-Za-z0-9_])run_compose_sh([^A-Za-z0-9_]|$)' && CALL_S11=1
fi
if [ "$DEF_S11" = "$CALL_S11" ]; then
  pass S11 "lib.sh 정의=$DEF_S11 · run_experiment.sh 호출=$CALL_S11 (둘 다 있음 또는 둘 다 없음)"
else
  fail S11 "run_compose_sh 는 run_experiment 가 쓸 때만 있다" \
    "lib.sh 의 run_compose_sh 정의와 run_experiment.sh 의 호출(주석 줄 제외)이 둘 다 있음 또는 둘 다 없음" \
    "lib.sh 정의 $([ "$DEF_S11" = "1" ] && echo 있음 || echo 없음) · run_experiment.sh 호출 $([ "$CALL_S11" = "1" ] && echo 있음 || echo 없음)"
fi

# ──────────────────────────────────────────────
# 행 S12: README §1 에 측정 사용법이 있다
# ──────────────────────────────────────────────
SECTION1="$(section 1)"
S12_WORDS=('run_experiment.sh' '--smoke' '--base' 'perf/bases' 'manifest.json' '.experiment.lock' 'REDIS_ENABLED' '_smoke')
MISSING_S12=()
if [ -z "$SECTION1" ]; then
  MISSING_S12+=("'## 1.' 절 없음")
else
  for w in "${S12_WORDS[@]}"; do
    printf '%s' "$SECTION1" | grep -qF -- "$w" || MISSING_S12+=("'$w'")
  done
fi
if [ "${#MISSING_S12[@]}" = "0" ]; then
  pass S12 "§1 에 ${S12_WORDS[*]} 모두 있음"
else
  fail S12 "README §1 에 측정 사용법이 있다" \
    "'## 1.' 절에 ${S12_WORDS[*]} 모두" \
    "없음: ${MISSING_S12[*]}"
fi

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "PREP-4 static: 전 행 통과 (S1–S12)"
  exit 0
fi
echo "PREP-4 static: 실패 행 ${FAILED_ROWS[*]}"
exit 1
