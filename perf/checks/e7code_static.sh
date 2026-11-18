#!/usr/bin/env bash
# ──────────────────────────────────────────────
# E7-CODE 인수 검사 — 기준 목록 · 앱 환경 적용물(perf/env) · override env · run_experiment 시작 전 거부 ·
#   source 별 EXPLAIN SQL · live SQL 불변 · README (명세표 행 #40–#51, 위치 ES)
#
# 사용법:  bash perf/checks/e7code_static.sh
# 전제:    git 저장소 안에서 실행한다. START_COMMIT 이 저장소에 있다. perf/README.md · 저장소 루트 .env 가 있다.
#          perf/.experiment.lock 이 없다. docker CLI(compose config · docker ps) · k6 · node · git · timeout · sha256sum 이 있다.
#          이 검사의 fixture 경로(perf/env/_e7_*.env · perf/bases/_e7_*.list)와 fixture ID 의 결과 폴더
#          (perf/results/_e7_* · perf/results/_smoke/_e7_*)가 없다. perf/results/_e7_dirty/card.md 가 없다 (#48 의 거부 보장).
#          컨테이너 · DB 는 바꾸지 않는다 — compose config · docker ps 만 쓴다.
# 환경변수 (기본값):
#   START_COMMIT=e817f58                  E7-CODE 시작 커밋 (행 #50 의 비교 기준)
#   README_PATH=<저장소>/perf/README.md   행 #51 이 읽는 문서
#   REFUSE_TIMEOUT=120                    run_experiment 거부 실행 1회의 상한(초)
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 행:   파일      #40 E4 기준 목록 = E4 DDL 한 줄 · #41 env 파일 내용 · #42 env 적용물은 git 무시 대상 아님
#       compose   #43 override 가 기본 live 를 앱에 넘긴다 (미설정 → live · "" / mv · 3000 export → mv · "3000")
#       거부      #44 허용 밖 키 · #45 잘못된 값 5종 · #46 env 적용물 둘 · #48 커밋 안 된 env 는 본 측정 거부
#       lib.sh    #47 올바른 env 적용물은 목록 끝에 붙는다 (resolve_applies E4 E7a)
#       SQL       #49 mv · agg EXPLAIN SQL = 모델 SQL · #50 live SQL 블록이 START_COMMIT 과 바이트가 같다
#       README    #51 §1-3 사용법 · §2 E7-CODE 행
#
# ── 계약 (GREEN 이 따른다 — 계획 §3 · §5 · D2 · G2) ──
#   env 적용물   perf/env/<이름>.env — 줄마다 KEY=VALUE, 빈 줄 · '#' 주석 줄 허용. 허용 키 RANKING_SOURCE · RANKING_REFRESH_MS 만.
#                기준 목록 항목 `env/<이름>.env`, ID 자동 해석 perf/env/<ID>.env (conf → sql → env 순으로 이번 ID 적용물 뒤에 붙는다).
#                resolve_applies 출력 줄 = "<perf/ 기준 경로>|env|<base|id>". env 는 목록 + ID 를 합쳐 하나만.
#                거부(시작 전, stderr · exit 1): 허용 밖 키(줄에 파일 이름 · 키) · RANKING_SOURCE 값(live|mv|agg 밖) ·
#                mv 인데 RANKING_REFRESH_MS 없음 · 양의 정수 아님 · mv 가 아닌데 RANKING_REFRESH_MS 있음 · 같은 키 두 번 — 줄에 키 이름.
#                env 둘 이상 — 줄에 두 경로. 감시 경로(WATCH_PATHS)에 perf/env.
#   override     app-1 · app-2 environment: RANKING_SOURCE=${RANKING_SOURCE:-live} · RANKING_REFRESH_MS=${RANKING_REFRESH_MS:-}
#   EXPLAIN      perf/sql/explain_ranking_mv.sql · explain_ranking_agg.sql — "PREPARE <이름> AS <본문>;" 본문 =
#                voteModel.js getRankingFromMv · getRankingFromAgg 의 첫 템플릿 문자열 (공백 정규화), EXPLAIN (ANALYZE, BUFFERS) EXECUTE <이름>(1561, 5)
#
# 주의: 거부 행(#44 · #45 · #46 · #48)은 run_experiment.sh 를 실제로 부른다. 검증이 빠진 구현에서 그 실행이 smoke · 본 측정으로
#       넘어가지 않게, 거부 행을 도는 동안 이 검사가 perf/.experiment.lock 을 표지(e7code-static)로 만들어 둔다 —
#       시작 전 검사를 모두 통과한 실행은 acquire_lock 에서 거부되고(상태 불변) stderr 에 기대한 사유가 없어 그 행이 실패한다.
#       "lock 없음"은 "그 실행이 lock 을 만들거나 바꾸지 않았다(내용이 표지 그대로)"로 본다. 결과 폴더는 실행 전후 하위 폴더 수로 본다.
#       #48 은 --smoke 없이 부른다 — 카드 perf/results/_e7_dirty/card.md 가 없으므로(전제) 반드시 거부된다 (본 측정은 일어나지 않는다).
#       run_experiment.sh 는 저장소 루트에서 `timeout` 으로 감싸 부르고, PG_CONF · 자원 제한 6개 · REDIS_ENABLED · 부하 파라미터 ·
#       mixed k6 env · RANKING_SOURCE · RANKING_REFRESH_MS 를 지운다.
#       #43 은 `bash perf/scripts/compose.sh config --format json` 을 node 로 읽는다 (출처: prep2_compose_static.sh).
#       #47 은 lib.sh 를 서브셸에서 source 해 resolve_applies 를 직접 부른다.
#       #49 · #50 은 prep4_static.sh S9 와 같은 추출(함수 이름 다음 첫 템플릿 문자열 · "PREPARE … AS …;")을 쓴다.
#       #50 블록 = `async function getRankingByGame` 줄부터 첫 칸 '}' 줄까지 (CR 제거).
#       trap 정리: 이 검사가 만든 fixture 파일 · 디렉터리(비었을 때) · 표지 lock(내용이 표지 그대로일 때) · fixture ID 의 결과 폴더.
#
# RED 기록 (구현 전 — E4.list · perf/env · override env · env 적용물 · explain_ranking_mv/agg.sql · getRankingFromMv/Agg · README 미갱신):
#       #40 · #41 은 파일이 없어, #43 은 override 에 env 가 없어, #44 · #45 는 E4.list 가 없어 다른 사유로 거부돼(키 이름 없음),
#       #46 은 'env/E7b.env' 가 허용 위치 밖으로 거부돼 'env/E7a.env' 가 없고, #47 은 E4.list 가 없어, #48 은 perf/env 가 감시 경로
#       밖이라 '거부:' 줄에 그 파일이 없어, #49 는 SQL 파일 · 모델 함수가 없어, #51 은 README 미갱신으로 실패한다.
#       #42 (금지 가드) · #50 (회귀) 은 구조적으로 통과한다.
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../scripts/lib.sh
source "$ROOT_DIR/perf/scripts/lib.sh"

START_COMMIT="${START_COMMIT:-e817f58}"
README_PATH="${README_PATH:-$ROOT_DIR/perf/README.md}"
REFUSE_TIMEOUT="${REFUSE_TIMEOUT:-120}"

RUN_SH="perf/scripts/run_experiment.sh"
VOTE_MODEL="server/src/models/voteModel.js"
E4_LIST="perf/bases/E4.list"
E7A_ENV="perf/env/E7a.env"
E7B_ENV="perf/env/E7b.env"
EXPLAIN_MV_SQL="perf/sql/explain_ranking_mv.sql"
EXPLAIN_AGG_SQL="perf/sql/explain_ranking_agg.sql"
SMOKE_ROOT="perf/results/_smoke"

# fixture (저장소 기준 경로) — ID 이름표 _e7_
FX_BADKEY_ID="_e7_badkey"
FX_ENV_LIST_ID="_e7_env"
FX_DIRTY_ID="_e7_dirty"
# #45 의 다섯 경우: "<ID>|<기대 키>|<내용 (\n 구분)>"
FX45=(
  "_e7_badval|RANKING_SOURCE|RANKING_SOURCE=xyz"
  "_e7_noms|RANKING_REFRESH_MS|RANKING_SOURCE=mv"
  "_e7_zero|RANKING_REFRESH_MS|RANKING_SOURCE=mv\nRANKING_REFRESH_MS=0"
  "_e7_aggms|RANKING_REFRESH_MS|RANKING_SOURCE=agg\nRANKING_REFRESH_MS=3000"
  "_e7_dupkey|RANKING_SOURCE|RANKING_SOURCE=agg\nRANKING_SOURCE=agg"
)
LOCK_MARK="e7code-static"
DIRTY_CARD="perf/results/$FX_DIRTY_ID/card.md"

# run_experiment · compose.sh 호출 전에 지우는 환경변수
MIXED_ENV_ALL=(VOTE_RATE RANKING_VUS RANKING_RATE RANKING_PRE_VUS RANKING_MAX_VUS RANKING_ONLY PROBE_INTERVAL POLL_INTERVAL PROBE_TIMEOUT
               PROBE_PLAYER LOAD_USER_START LOAD_USER_END PROBE_USER_START PROBE_USER_END FAULT_VOTE_PLAYER FAULT_POLL_URL VOTE_PRE_VUS VOTE_MAX_VUS)
RUN_CLEAR=("${CLEAR_VARS[@]}" REDIS_ENABLED VUS DURATION WARMUP URL SMOKE SMOKE_VUS SMOKE_DURATION SMOKE_WARMUP SUMMARY_PATH
           "${MIXED_ENV_ALL[@]}" K6_VERSION_PIN STAGGER_MS CONN_ERROR_SLEEP_MS RANKING_SOURCE RANKING_REFRESH_MS)
UNSET_ARGS=()
for v in "${RUN_CLEAR[@]}"; do UNSET_ARGS+=("-u" "$v"); done

# ──────────────────────────────────────────────
# 정리 (trap)
# ──────────────────────────────────────────────
WORK_DIR="$(mktemp -d)"
CREATED_FILES=()
CREATED_DIRS=()
MARK_LOCK_ARMED=0
OUT_ARMED=0

# remove_fixtures — 이 검사가 만든 fixture 파일을 지우고, 만든 디렉터리는 비었을 때만 지운다 (여러 번 불러도 된다)
remove_fixtures() {
  local f i
  for f in ${CREATED_FILES[@]+"${CREATED_FILES[@]}"}; do rm -f -- "$ROOT_DIR/$f"; done
  CREATED_FILES=()
  for ((i = ${#CREATED_DIRS[@]} - 1; i >= 0; i--)); do
    rmdir -- "$ROOT_DIR/${CREATED_DIRS[$i]}" 2>/dev/null || true
  done
  CREATED_DIRS=()
}

# drop_mark_lock — 이 검사가 만든 표지 lock 만 지운다 (내용이 표지 그대로일 때)
drop_mark_lock() {
  if [ "$MARK_LOCK_ARMED" = "1" ] && [ -f "$LOCK_FILE" ] \
     && [ "$(tr -d '\r' <"$LOCK_FILE" 2>/dev/null)" = "$LOCK_MARK" ]; then
    rm -f -- "$LOCK_FILE"
  fi
  MARK_LOCK_ARMED=0
}

cleanup() {
  local rc=$? d
  drop_mark_lock
  remove_fixtures
  if [ "$OUT_ARMED" = "1" ]; then
    for d in "$ROOT_DIR/$SMOKE_ROOT"/_e7_* "$ROOT_DIR/perf/results"/_e7_*; do
      [ -e "$d" ] && rm -rf -- "$d"
    done
  fi
  rm -rf "$WORK_DIR"
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# ──────────────────────────────────────────────
# 공용 함수
# ──────────────────────────────────────────────

# section <번호> — README 의 "## <번호>." 절 본문 (다음 "## " 전까지)
section() { awk -v n="$1" 'index($0, "## " n ".") == 1 { inside = 1; next } /^## / { inside = 0 } inside' "$README_PATH"; }

# subsection <번호> — README 의 "### <번호>." 절 본문 (다음 "##" · "###" 전까지)
subsection() { tr -d '\r' <"$README_PATH" | awk -v n="$1" 'index($0, "### " n ".") == 1 { inside = 1; next } /^##+ / { inside = 0 } inside'; }

# count_lines <문자열> — 빈 문자열이면 0
count_lines() { printf '%s' "$1" | grep -c '' || true; }

# ignored_rc <경로> — git check-ignore -q 종료 코드 (0 = 무시, 1 = 무시 안 함, 그 밖 = 오류)
ignored_rc() {
  local rc=0
  (cd "$ROOT_DIR" && git check-ignore -q -- "$1") >/dev/null 2>&1 || rc=$?
  printf '%s' "$rc"
}

# put_fixture <저장소 기준 경로> <내용 (printf %b)> — 파일을 만들고 정리 목록에 넣는다 (없는 상위 디렉터리도 만들고 기록한다)
put_fixture() {
  local rel="$1" dir
  dir="$(dirname "$rel")"
  if [ ! -d "$ROOT_DIR/$dir" ]; then
    mkdir -p -- "$ROOT_DIR/$dir"
    CREATED_DIRS+=("$dir")
  fi
  printf '%b\n' "$2" >"$ROOT_DIR/$rel"
  CREATED_FILES+=("$rel")
}

# run_exp <이름> [env 할당...] -- <run_experiment 인자...>
#   RUN_CLEAR 를 지우고 할당한 값만 넣어 저장소 루트에서 `timeout REFUSE_TIMEOUT bash perf/scripts/run_experiment.sh …` 를 실행한다.
#   stdout → $WORK_DIR/<이름>.out, stderr → <이름>.err, 종료 코드 → <이름>.rc (124 = timeout)
run_exp() {
  local name="$1"; shift
  local assigns=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do assigns+=("$1"); shift; done
  shift
  local rc=0
  (cd "$ROOT_DIR" && env "${UNSET_ARGS[@]}" ${assigns[@]+"${assigns[@]}"} timeout -k 15 "$REFUSE_TIMEOUT" bash "$RUN_SH" "$@") \
    >"$WORK_DIR/$name.out" 2>"$WORK_DIR/$name.err" || rc=$?
  echo "$rc" >"$WORK_DIR/$name.rc"
}

# err_has <이름> <문자열> — run_exp stderr 에 문자열이 있으면 0
err_has() { tr -d '\r' <"$WORK_DIR/$1.err" | grep -qF -- "$2"; }

# script_note <이름> — "exit=<rc> · stderr: <마지막 5줄>"
script_note() { printf 'exit=%s · stderr: %s' "$(rc_of "$1")" "$(err_of "$1")"; }

# subdir_count <저장소 기준 디렉터리> — 바로 아래 디렉터리 수 (없으면 0)
subdir_count() {
  [ -d "$ROOT_DIR/$1" ] || { echo 0; return 0; }
  find "$ROOT_DIR/$1" -mindepth 1 -maxdepth 1 -type d | grep -c '' || true
}

# lock_note — 표지 lock 상태 ("표지 그대로" | "없음" | "바뀜(<내용>)")
lock_note() {
  if [ ! -e "$LOCK_FILE" ]; then printf '없음'
  elif [ "$(tr -d '\r' <"$LOCK_FILE" 2>/dev/null)" = "$LOCK_MARK" ]; then printf '표지 그대로'
  else printf '바뀜(%s)' "$(tr -d '\r' <"$LOCK_FILE" 2>/dev/null | head -c 80 | tr '\n' ' ')"; fi
}

# refused_row <행> <동작> <이름> <결과 ID> <폴더 수 전> <기대 문구> <stderr 에 있어야 할 문자열...>
#   exit 1 · stderr 에 문자열 모두 · 표지 lock 그대로 · 결과 폴더(_smoke/<결과 ID> · perf/results/<결과 ID>) 하위 폴더 수 불변
refused_row() {
  local row="$1" act="$2" name="$3" rid="$4" before="$5" want="$6" s
  shift 6
  local bad=()
  [ "$(rc_of "$name")" = "1" ] || bad+=("exit=$(rc_of "$name")")
  for s in "$@"; do err_has "$name" "$s" || bad+=("stderr 에 '$s' 없음"); done
  [ "$(lock_note)" = "표지 그대로" ] || bad+=("lock $(lock_note)")
  local after
  after="$(( $(subdir_count "$SMOKE_ROOT/$rid") + $(subdir_count "perf/results/$rid") ))"
  [ "$after" = "$before" ] || bad+=("결과 폴더 $before → $after")
  if [ "${#bad[@]}" = "0" ]; then
    pass "$row" "exit 1 · stderr 에 $* · lock 은 표지 그대로 · 결과 폴더 불변"
  else
    fail "$row" "$act" "$want" "$(printf '%s / ' "${bad[@]}" | sed 's# / $##') · $(script_note "$name")"
  fi
}

# result_dirs <결과 ID> — _smoke/<ID> · perf/results/<ID> 하위 폴더 수 합
result_dirs() { echo "$(( $(subdir_count "$SMOKE_ROOT/$1") + $(subdir_count "perf/results/$1") ))"; }

# env_pairs <저장소 기준 경로> — env 파일의 주석 · 빈 줄이 아닌 줄을 "KEY=VALUE" 로 (CR · 앞뒤 공백 제거, 정렬)
env_pairs() {
  tr -d '\r' <"$ROOT_DIR/$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | grep -vE '^(#|$)' | LC_ALL=C sort || true
}

# ──────────────────────────────────────────────
# 전제
# ──────────────────────────────────────────────
require_no_lock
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
if [ ! -f "$ROOT_DIR/.env" ]; then
  echo "[전제] $ROOT_DIR/.env 가 없습니다 (compose config)" >&2
  exit 2
fi
for cmd in docker k6 node git timeout sha256sum; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "[전제] $cmd 가 없습니다" >&2
    exit 2
  fi
done
FX_ALL_IDS=("$FX_BADKEY_ID" "$FX_DIRTY_ID")
for spec in "${FX45[@]}"; do FX_ALL_IDS+=("${spec%%|*}"); done
for id in "${FX_ALL_IDS[@]}"; do
  for f in "perf/env/$id.env" "perf/results/$id" "$SMOKE_ROOT/$id" "perf/pg/$id.conf" "perf/sql/experiments/$id.sql"; do
    if [ -e "$ROOT_DIR/$f" ]; then
      echo "[전제] $f 가 이미 있습니다 — 이 검사가 만든 것이 아니므로 지우지 않는다" >&2
      exit 2
    fi
  done
done
if [ -e "$ROOT_DIR/perf/bases/$FX_ENV_LIST_ID.list" ]; then
  echo "[전제] perf/bases/$FX_ENV_LIST_ID.list 가 이미 있습니다" >&2
  exit 2
fi
if [ -e "$ROOT_DIR/$DIRTY_CARD" ]; then
  echo "[전제] $DIRTY_CARD 가 있습니다 — #48 의 본 측정 거부를 보장할 수 없다" >&2
  exit 2
fi
OUT_ARMED=1   # 전제에서 fixture ID 의 결과 폴더가 없음을 확인했다 — 이후 생기면 trap 이 지운다

# ──────────────────────────────────────────────
# 행 #40: E4 기준 목록이 E4 DDL 한 줄이다
# ──────────────────────────────────────────────
if [ ! -f "$ROOT_DIR/$E4_LIST" ]; then
  fail 40 "E4 기준 목록이 E4 DDL 한 줄이다" "$E4_LIST 의 비어 있지 않은 줄이 정확히 'sql/experiments/E4.sql' 하나" "파일 없음"
else
  LINES40="$(tr -d '\r' <"$ROOT_DIR/$E4_LIST" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | grep -v '^$' || true)"
  if [ "$LINES40" = "sql/experiments/E4.sql" ]; then
    pass 40 "$E4_LIST — 비어 있지 않은 줄 1개 = sql/experiments/E4.sql"
  else
    fail 40 "E4 기준 목록이 E4 DDL 한 줄이다" "$E4_LIST 의 비어 있지 않은 줄이 정확히 'sql/experiments/E4.sql' 하나" \
      "$(count_lines "$LINES40")줄: $(printf '%s' "$LINES40" | paste -sd',' - | cut -c1-200)"
  fi
fi

# ──────────────────────────────────────────────
# 행 #41: env 파일 내용이 정해진 값이다
# ──────────────────────────────────────────────
BAD41=()
WANT41_B="RANKING_SOURCE=agg"
WANT41_A="$(printf '%s\n%s' "RANKING_REFRESH_MS=3000" "RANKING_SOURCE=mv")"
if [ -f "$ROOT_DIR/$E7B_ENV" ]; then
  GOT41_B="$(env_pairs "$E7B_ENV")"
  [ "$GOT41_B" = "$WANT41_B" ] || BAD41+=("$E7B_ENV = {$(printf '%s' "$GOT41_B" | paste -sd',' -)}")
else
  BAD41+=("$E7B_ENV 없음")
fi
if [ -f "$ROOT_DIR/$E7A_ENV" ]; then
  GOT41_A="$(env_pairs "$E7A_ENV")"
  [ "$GOT41_A" = "$WANT41_A" ] || BAD41+=("$E7A_ENV = {$(printf '%s' "$GOT41_A" | paste -sd',' -)}")
else
  BAD41+=("$E7A_ENV 없음")
fi
if [ "${#BAD41[@]}" = "0" ]; then
  pass 41 "$E7B_ENV = {RANKING_SOURCE=agg} · $E7A_ENV = {RANKING_SOURCE=mv, RANKING_REFRESH_MS=3000}"
else
  fail 41 "env 파일 내용이 정해진 값이다" \
    "주석 · 빈 줄을 뺀 줄: $E7B_ENV = {RANKING_SOURCE=agg}, $E7A_ENV = {RANKING_SOURCE=mv, RANKING_REFRESH_MS=3000}" \
    "$(printf '%s / ' "${BAD41[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 #42: env 적용물이 git 무시 대상이 아니다
# ──────────────────────────────────────────────
BAD42=()
for p in "$E7A_ENV" "$E7B_ENV"; do
  rc="$(ignored_rc "$p")"
  if [ "$rc" != "1" ]; then
    rule="$(cd "$ROOT_DIR" && git check-ignore -v -- "$p" 2>&1 | tr -d '\r' || true)"
    BAD42+=("$p exit=$rc (규칙: ${rule:-없음})")
  fi
done
if [ "${#BAD42[@]}" = "0" ]; then
  pass 42 "git check-ignore $E7A_ENV · $E7B_ENV — 둘 다 exit=1 (무시 안 함)"
else
  fail 42 "env 적용물이 git 무시 대상이 아니다" "git check-ignore -q 두 파일 모두 exit=1" "$(printf '%s / ' "${BAD42[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 행 #43: override 가 기본 live 를 앱에 넘긴다
# ──────────────────────────────────────────────
CFG43_JS="$(cat <<'EOF'
const fs = require("fs");
const [src, refresh] = process.argv.slice(1);
const out = [];
let c;
try { c = JSON.parse(fs.readFileSync(0, "utf8")); } catch (e) { console.log("ng\tconfig 출력이 JSON 이 아님 — " + e.message); process.exit(0); }
for (const n of ["app-1", "app-2"]) {
  const svc = (c.services || {})[n];
  if (!svc) { out.push(n + " 없음"); continue; }
  const env = svc.environment || {};
  const s = Object.prototype.hasOwnProperty.call(env, "RANKING_SOURCE") ? env.RANKING_SOURCE : "(키 없음)";
  const r = Object.prototype.hasOwnProperty.call(env, "RANKING_REFRESH_MS") ? env.RANKING_REFRESH_MS : "(키 없음)";
  if (s !== src || r !== refresh) out.push(n + " RANKING_SOURCE=" + JSON.stringify(s) + " RANKING_REFRESH_MS=" + JSON.stringify(r));
}
console.log(out.length ? "ng\t" + out.join(" · ") : "ok\tapp-1 · app-2 RANKING_SOURCE=" + JSON.stringify(src) + " RANKING_REFRESH_MS=" + JSON.stringify(refresh));
EOF
)"
# cfg43 <이름> <기대 source> <기대 refresh> [env 할당...] — compose config 를 읽어 "ok|ng<TAB>…"
cfg43() {
  local name="$1" src="$2" refresh="$3" rc=0
  shift 3
  (cd "$ROOT_DIR" && env "${UNSET_ARGS[@]}" "$@" bash perf/scripts/compose.sh config --format json) \
    >"$WORK_DIR/$name.json" 2>"$WORK_DIR/$name.err" || rc=$?
  if [ "$rc" != "0" ]; then
    printf 'ng\tcompose config exit=%s · %s' "$rc" "$(tr -d '\r' <"$WORK_DIR/$name.err" | tail -3 | tr '\n' ' ' | cut -c1-200)"
    return 0
  fi
  node -e "$CFG43_JS" "$src" "$refresh" <"$WORK_DIR/$name.json" 2>&1 | tr -d '\r' || true
}
IFS=$'\t' read -r V43A N43A <<<"$(cfg43 cfg43a live "")"
IFS=$'\t' read -r V43B N43B <<<"$(cfg43 cfg43b mv 3000 RANKING_SOURCE=mv RANKING_REFRESH_MS=3000)"
if [ "$V43A" = "ok" ] && [ "$V43B" = "ok" ]; then
  pass 43 "미설정 → $N43A / RANKING_SOURCE=mv RANKING_REFRESH_MS=3000 → $N43B"
else
  fail 43 "override 가 기본 live 를 앱에 넘긴다" \
    "compose.sh config --format json: 미설정 → app-1 · app-2 RANKING_SOURCE \"live\" · RANKING_REFRESH_MS \"\" / mv · 3000 export → \"mv\" · \"3000\"" \
    "미설정: ${N43A:-$V43A} / mv·3000: ${N43B:-$V43B}"
fi

# ──────────────────────────────────────────────
# 행 #47: 올바른 env 적용물은 목록 끝에 붙는다
# ──────────────────────────────────────────────
RC47=0
OUT47="$(cd "$ROOT_DIR" && bash -c 'source perf/scripts/lib.sh && resolve_applies E4 E7a' 2>"$WORK_DIR/r47.err" | tr -d '\r')" || RC47=$?
WANT47="$(printf '%s\n%s\n%s' "sql/experiments/E4.sql|sql|base" "sql/experiments/E7a.sql|sql|id" "env/E7a.env|env|id")"
if [ "$RC47" = "0" ] && [ "$OUT47" = "$WANT47" ]; then
  pass 47 "resolve_applies E4 E7a → $(printf '%s' "$OUT47" | paste -sd' ' -)"
else
  fail 47 "올바른 env 적용물은 목록 끝에 붙는다" \
    "resolve_applies E4 E7a 가 0 으로 끝나고 3줄 순서대로 $(printf '%s' "$WANT47" | paste -sd' ' -)" \
    "rc=$RC47 · 출력 $(count_lines "$OUT47")줄: $(printf '%s' "$OUT47" | paste -sd' ' - | cut -c1-200) · stderr: $(tr -d '\r' <"$WORK_DIR/r47.err" | tail -2 | tr '\n' ' ' | cut -c1-200)"
fi

# ──────────────────────────────────────────────
# 거부 행 (#44 · #45 · #46 · #48) — 표지 lock 을 둔 채 실행한다 (머리 주석 "주의")
# ──────────────────────────────────────────────
put_fixture "perf/env/$FX_BADKEY_ID.env" "FOO=1"
for spec in "${FX45[@]}"; do
  id="${spec%%|*}"
  rest="${spec#*|}"
  put_fixture "perf/env/$id.env" "${rest#*|}"
done
put_fixture "perf/bases/$FX_ENV_LIST_ID.list" "env/E7b.env"
put_fixture "perf/env/$FX_DIRTY_ID.env" "RANKING_SOURCE=agg"

if ! ( set -o noclobber; printf '%s\n' "$LOCK_MARK" >"$LOCK_FILE" ) 2>/dev/null; then
  echo "[전제] $LOCK_FILE 을 표지로 만들 수 없다 (이미 있음) — 거부 행을 실행하지 않는다" >&2
  exit 2
fi
MARK_LOCK_ARMED=1

# 행 #44: 허용 밖 키가 든 env 는 시작 전에 거부한다
B44="$(result_dirs "$FX_BADKEY_ID")"
run_exp r44 -- "$FX_BADKEY_ID" --base E4 --smoke
refused_row 44 "허용 밖 키가 든 env 는 시작 전에 거부한다" r44 "$FX_BADKEY_ID" "$B44" \
  "run_experiment.sh $FX_BADKEY_ID --base E4 --smoke → exit 1 · stderr 에 파일 이름 $FX_BADKEY_ID.env 와 FOO · lock 을 만들지 않음 · 결과 폴더 없음" \
  "$FX_BADKEY_ID.env" "FOO"

# 행 #45: 잘못된 값의 env 는 시작 전에 거부한다 (다섯 경우 — 한 행)
BAD45=()
OK45=()
for spec in "${FX45[@]}"; do
  id="${spec%%|*}"
  rest="${spec#*|}"
  key="${rest%%|*}"
  before="$(result_dirs "$id")"
  run_exp "r45$id" -- "$id" --base E4 --smoke
  bad=()
  [ "$(rc_of "r45$id")" = "1" ] || bad+=("exit=$(rc_of "r45$id")")
  err_has "r45$id" "$key" || bad+=("stderr 에 $key 없음")
  [ "$(lock_note)" = "표지 그대로" ] || bad+=("lock $(lock_note)")
  [ "$(result_dirs "$id")" = "$before" ] || bad+=("결과 폴더 생김")
  if [ "${#bad[@]}" = "0" ]; then
    OK45+=("$id($key)")
  else
    BAD45+=("$id: $(printf '%s, ' "${bad[@]}" | sed 's#, $##') — $(err_of "r45$id" | cut -c1-120)")
  fi
done
if [ "${#BAD45[@]}" = "0" ]; then
  pass 45 "다섯 경우 모두 exit 1 · stderr 에 키 이름 · lock 그대로 — ${OK45[*]}"
else
  fail 45 "잘못된 값의 env 는 시작 전에 거부한다" \
    "RANKING_SOURCE=xyz / mv 주기 없음 / mv + 0 / agg + RANKING_REFRESH_MS=3000 / 같은 키 두 번 — 각각 --base E4 --smoke 가 exit 1 · stderr 에 키 이름 · lock 을 만들지 않음" \
    "$(printf '%s / ' "${BAD45[@]}" | sed 's# / $##' | cut -c1-900)"
fi

# 행 #46: env 적용물이 둘이면 거부한다
B46="$(result_dirs E7a)"
run_exp r46 -- E7a --base "$FX_ENV_LIST_ID" --smoke
refused_row 46 "env 적용물이 둘이면 거부한다" r46 E7a "$B46" \
  "perf/bases/$FX_ENV_LIST_ID.list = env/E7b.env 로 run_experiment.sh E7a --base $FX_ENV_LIST_ID --smoke → exit 1 · stderr 에 env 두 개(env/E7a.env · env/E7b.env) · lock 을 만들지 않음" \
  "env/E7a.env" "env/E7b.env"

# 행 #48: 커밋 안 된 env 는 본 측정을 거부한다 (카드가 없어 반드시 거부된다 — 전제)
B48="$(result_dirs "$FX_DIRTY_ID")"
run_exp r48 -- "$FX_DIRTY_ID" --base E0
REFUSE48="$(tr -d '\r' <"$WORK_DIR/r48.err" | grep -E '^거부:' || true)"
HIT48="$(printf '%s\n' "$REFUSE48" | grep -F "perf/env/$FX_DIRTY_ID.env" || true)"
BAD48=()
[ "$(rc_of r48)" = "1" ] || BAD48+=("exit=$(rc_of r48)")
[ -n "$HIT48" ] || BAD48+=("'거부:' 줄 $(count_lines "$REFUSE48")개 중 perf/env/$FX_DIRTY_ID.env 가 든 줄 없음")
[ "$(lock_note)" = "표지 그대로" ] || BAD48+=("lock $(lock_note)")
[ "$(result_dirs "$FX_DIRTY_ID")" = "$B48" ] || BAD48+=("결과 폴더 생김")
if [ "${#BAD48[@]}" = "0" ]; then
  pass 48 "exit 1 · '거부:' 줄에 perf/env/$FX_DIRTY_ID.env — $(printf '%s' "$HIT48" | head -n 1 | cut -c1-160)"
else
  fail 48 "커밋 안 된 env 는 본 측정을 거부한다" \
    "untracked perf/env/$FX_DIRTY_ID.env 로 run_experiment.sh $FX_DIRTY_ID --base E0 (smoke 아님) → exit 1 · '거부:' 줄에 perf/env/$FX_DIRTY_ID.env" \
    "$(printf '%s / ' "${BAD48[@]}" | sed 's# / $##') · 거부 줄: $(printf '%s' "$REFUSE48" | cut -c1-140 | paste -sd'|' - | cut -c1-400)"
fi

drop_mark_lock

# ──────────────────────────────────────────────
# 행 #49: mv · agg EXPLAIN SQL 이 모델 SQL 과 같다 (prep4_static.sh S9 방식)
# ──────────────────────────────────────────────
OUT49="$(cd "$ROOT_DIR" && MSYS_NO_PATHCONV=1 node -e '
  const fs = require("fs");
  const norm = (s) => s.replace(/\s+/g, " ").trim().replace(/;\s*$/, "").trim();
  const [modelPath, ...pairs] = process.argv.slice(1);
  let js = "";
  const out = [];
  try { js = fs.readFileSync(modelPath, "utf8"); } catch (e) { out.push("voteModel.js 읽기 실패 " + e.message); }
  for (let k = 0; k < pairs.length; k += 2) {
    const fn = pairs[k], file = pairs[k + 1];
    let model = null;
    const i = js.indexOf("async function " + fn + "(");
    const m = i < 0 ? null : js.slice(i).match(/`([\s\S]*?)`/);
    if (!m) out.push(fn + " SQL 을 voteModel.js 에서 찾지 못함"); else model = norm(m[1]);
    let sql = null;
    try {
      sql = fs.readFileSync(file, "utf8").split(/\r?\n/).filter((l) => !/^\s*--/.test(l)).join("\n");
    } catch (e) { out.push(file + " 읽기 실패 (" + e.code + ")"); continue; }
    const p = sql.match(/PREPARE\s+([A-Za-z_][A-Za-z0-9_]*)\s*(\([^)]*\))?\s+AS\s+([\s\S]*?);/i);
    if (!p) { out.push(file + " 에 PREPARE <이름> AS <SQL>; 없음"); continue; }
    const prep = norm(p[3]);
    if (model !== null && prep !== model) out.push(file + " PREPARE 본문 ≠ " + fn + " SQL — PREPARE: " + prep.slice(0, 160));
    const e = sql.match(/EXPLAIN\s*\(([^)]*)\)\s*EXECUTE\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(([^)]*)\)/i);
    if (!e) { out.push(file + " 에 EXPLAIN (…) EXECUTE <이름>(…) 없음"); continue; }
    const opts = e[1].split(",").map((x) => x.trim().split(/\s+/)[0].toUpperCase());
    if (!opts.includes("ANALYZE") || !opts.includes("BUFFERS")) out.push(file + " EXPLAIN 옵션=" + e[1].trim());
    if (e[2].toLowerCase() !== p[1].toLowerCase()) out.push(file + " EXECUTE 이름 " + e[2] + " ≠ PREPARE 이름 " + p[1]);
    if (e[3].replace(/\s+/g, "") !== "1561,5") out.push(file + " EXECUTE 인자=(" + e[3].trim() + ")");
  }
  process.stdout.write(out.length ? "ng\t" + out.join(" / ") : "ok\t두 파일 PREPARE 본문 = 모델 SQL · EXPLAIN (ANALYZE, BUFFERS) EXECUTE (1561, 5)");
' "$VOTE_MODEL" getRankingFromMv "$EXPLAIN_MV_SQL" getRankingFromAgg "$EXPLAIN_AGG_SQL" 2>&1 || true)"
IFS=$'\t' read -r V49 N49 <<<"$OUT49"
if [ "$V49" = "ok" ]; then
  pass 49 "$EXPLAIN_MV_SQL · $EXPLAIN_AGG_SQL — $N49"
else
  fail 49 "mv · agg EXPLAIN SQL 이 모델 SQL 과 같다" \
    "$EXPLAIN_MV_SQL · $EXPLAIN_AGG_SQL 의 PREPARE 본문(공백 정규화) = $VOTE_MODEL getRankingFromMv · getRankingFromAgg SQL · EXPLAIN 옵션에 ANALYZE · BUFFERS · EXECUTE 인자 (1561, 5)" \
    "$(printf '%s' "${N49:-$OUT49}" | cut -c1-600)"
fi

# ──────────────────────────────────────────────
# 행 #50: live SQL 블록이 시작 커밋과 바이트가 같다
# ──────────────────────────────────────────────
# live_block — stdin 의 voteModel.js 에서 `async function getRankingByGame` 줄부터 첫 칸 '}' 줄까지 (CR 제거)
live_block() { tr -d '\r' | awk 'index($0, "async function getRankingByGame") == 1 { inside = 1 } inside { print } inside && /^}/ { exit }'; }
OLD50="$(cd "$ROOT_DIR" && git show "$START_COMMIT:$VOTE_MODEL" 2>/dev/null | live_block || true)"
NEW50="$(live_block <"$ROOT_DIR/$VOTE_MODEL" || true)"
if [ -n "$OLD50" ] && [ "$OLD50" = "$NEW50" ]; then
  pass 50 "getRankingByGame 블록 $(count_lines "$NEW50")줄 = $START_COMMIT 의 텍스트"
else
  fail 50 "live SQL 블록이 시작 커밋과 바이트가 같다" \
    "$VOTE_MODEL 의 'async function getRankingByGame' 줄부터 첫 칸 '}' 줄까지가 $START_COMMIT 과 같은 텍스트" \
    "START $(count_lines "$OLD50")줄 · 현재 $(count_lines "$NEW50")줄 · 다른 줄: $(diff <(printf '%s\n' "$OLD50") <(printf '%s\n' "$NEW50") | grep -E '^[<>]' | head -3 | paste -sd'/' - | cut -c1-240 || true)"
fi

# ──────────────────────────────────────────────
# 행 #51: README 에 사용법과 §2 행이 있다
# ──────────────────────────────────────────────
SEC13="$(subsection 1-3)"
SEC2="$(section 2 | tr -d '\r')"
BAD51=()
if [ -z "$SEC13" ]; then
  BAD51+=("'### 1-3.' 절 없음")
else
  for w in 'perf/env/<ID>.env' 'RANKING_SOURCE' 'RANKING_REFRESH_MS' 'app_env' 'refresh_log.txt'; do
    printf '%s' "$SEC13" | grep -qF -- "$w" || BAD51+=("§1-3 에 '$w' 없음")
  done
fi
ROWS51="$(printf '%s\n' "$SEC2" | grep -E '^\|' | grep -F 'E7-CODE' || true)"
N51="$(count_lines "$ROWS51")"
if [ "$N51" != "1" ]; then
  BAD51+=("§2 표의 E7-CODE 행 ${N51}개")
else
  for w in 'live' 'E0' 'E4'; do
    printf '%s' "$ROWS51" | grep -qF -- "$w" || BAD51+=("§2 E7-CODE 행에 '$w' 없음")
  done
fi
if [ "${#BAD51[@]}" = "0" ]; then
  pass 51 "§1-3 에 perf/env/<ID>.env · RANKING_SOURCE · RANKING_REFRESH_MS · app_env · refresh_log.txt · §2 E7-CODE 행 1개(live · E0 · E4)"
else
  fail 51 "README 에 사용법과 §2 행이 있다" \
    "'### 1-3.' 에 perf/env/<ID>.env · RANKING_SOURCE · RANKING_REFRESH_MS · app_env · refresh_log.txt · '## 2.' 표에 E7-CODE 행 1개(live · E0 · E4 포함)" \
    "$(printf '%s / ' "${BAD51[@]}" | sed 's# / $##')"
fi

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "E7-CODE static: 전 행 통과 (#40–#51)"
  exit 0
fi
echo "E7-CODE static: 실패 행 ${FAILED_ROWS[*]}"
exit 1
