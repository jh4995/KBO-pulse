#!/usr/bin/env bash
# ──────────────────────────────────────────────
# FIX-READ-CONNBURST 인수 검사 — ranking.js 처음 연결 시차 · 연결 오류 대기 · 요약 키 (로컬 mock 대상 k6 run) ·
#   k6 inspect · run_experiment.sh 정적 · README · git (명세표 행 #1–#20, #31, #32, 위치 FCS — 컨테이너는 쓰지 않는다)
#
# 사용법:  bash perf/checks/fixconnburst_static.sh
# 전제:    git 저장소 안에서 실행한다. START_COMMIT · END_COMMIT 이 저장소에 있다. perf/README.md 가 있다.
#          k6 · node · git · timeout 이 있다. 컨테이너 · 앱 · DB 는 쓰지 않는다 — k6 run 은 이 검사가 띄우는 로컬 mock(127.0.0.1)만 부른다.
# 환경변수 (기본값):
#   START_COMMIT=12ab6be0d16d8e9111bf17bd12efbdddec44ee47   FIX-READ-CONNBURST 시작 커밋 (행 #15 · #16 · #19 의 비교 기준)
#   END_COMMIT=20f001a                                      FIX-READ-CONNBURST 수용 커밋 (행 #16 의 비교 끝 · #19 가 읽는 README —
#                                                           E7-CODE 기존테스트변경 #66: 이후 이슈의 정당한 변경(E2 · E4 측정의 perf/pg/E2.conf ·
#                                                           perf/sql/experiments/E4.sql, E7-CODE 의 server/src · perf/scripts · README §2 행 등)으로
#                                                           HEAD 비교가 깨짐, 그 이슈의 수용 커밋으로 고정)
#   README_PATH=<저장소>/perf/README.md                    행 #18–#20 이 읽는 문서
#   K6_TIMEOUT=120                                          mock 대상 k6 run 1회의 상한(초)
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 행:   mock k6   #1 첫 반복 전 VU별 시차 · #2 두 번째 반복부터는 쉬지 않는다 · #3 STAGGER_MS=0 이면 시차 없음 · #4 기본 시차 10ms ·
#                 #5 연결 실패(status 0) 뒤에는 쉰다 · #6 HTTP 500 실패에는 쉬지 않는다 · #7 정상 응답(200)에는 쉬지 않는다 ·
#                 #8 연결 실패는 실패로 센다 · #9 연결 오류 대기 0 이면 쉬지 않는다 · #10 기본 연결 오류 대기 100ms ·
#                 #11 요약에 시차 · 대기 실효값 · #12 연결 실패가 없으면 0 · #13 기존 요약 형식 유지
#       k6 구성   #14 실행기 · VU · 시간 그대로 · #31 잘못된 env 값은 초기화 거부 · #32 0 · 양의 정수 env 값은 받는다
#       불변      #15 응답 검사 그대로 · #16 범위 밖 경로 불변 · #17 워밍업과 회차가 같은 스크립트 · 설정 (run_experiment.sh 정적)
#       README    #18 §2 기준선 행 · #19 §2 기존 행 불변 · #20 §1-3 env · 요약 키 문서화
#       (#21–#23 은 perf/checks/fixconnburst_run.sh, #24 · #25 는 기존 검사 · npm test 재실행, #26–#30 은 기존 검사의 기존테스트변경)
#
# ── ranking.js 계약 (이 검사와 fixconnburst_run.sh 가 쓰는 이름 — 게이트 1 결정 1) ──
#   __ENV                 기본값   뜻
#   STAGGER_MS            10       첫 반복 전에만 VU 마다 (__VU − 1) × STAGGER_MS ms 를 쉰다. 두 번째 반복부터는 쉬지 않는다
#   CONN_ERROR_SLEEP_MS   100      응답 status === 0(연결 실패)일 때만 그 ms 를 쉬고 다음 반복으로 간다. 그 요청은 ranking_failed 실패 그대로
#     둘 다 0 이상의 정수만 받는다 — 그 밖(abc · 음수 · 소수)은 초기화 거부 (k6 inspect / run exit ≠ 0, 출력에 그 env 이름) (#31).
#   요약 JSON(SUMMARY_PATH, JSON.stringify(…, null, 2)) 최상위 숫자 `stagger_ms` · `conn_error_sleep_ms` (실효값),
#     블록 `conn_failed: { "count": <status 0 건수> }` — 0 이면 null 이 아니라 0. lib.sh `k6_value_of <요약> conn_failed count` 로 읽힌다.
#   기존 요약 키(vus · duration · url · smoke · http_reqs · http_req_duration · http_req_failed · ranking_failed · iterations ·
#     test_run_duration_ms)는 그대로 (#13).
#
# ── mock (WORK_DIR/mock.js — node HTTP 서버, 127.0.0.1 빈 포트) ──
#   연결마다 id 를 붙이고 k6 요청마다 연결별 첫 요청 시각 · 요청 수를 센다 (/__ 로 시작하는 관리 경로는 세지 않는다).
#   /ok      200 + 올바른 랭킹 JSON (limit=5 이하 5행 · vote_count 문자열 내림차순 — ranking_failed 성공)
#   /e500    HTTP 500 (오류 JSON — ranking_failed 실패, status ≠ 0)
#   /reset   요청을 받자마자 소켓을 끊는다 (resetAndDestroy — RST, 없으면 destroy) → k6 status 0
#   /__dump?name=<이름>  지금까지 센 연결 목록을 WORK_DIR/<이름>.conns.json 에 쓰고 비운다 (k6 run 이 끝날 때마다 부른다)
#   /__quit  서버를 끝낸다
#   k6 run 은 `-e URL=http://127.0.0.1:<포트>/<경로>?limit=5 -e SUMMARY_PATH=<WORK_DIR 네이티브 경로>` 로 부른다
#   (출처: prep4_run.sh K1 — mock 대상 k6 run 을 검사 안에서 직접 실행). 호출 환경의 STAGGER_MS · CONN_ERROR_SLEEP_MS · VUS ·
#   DURATION · URL · SMOKE · SUMMARY_PATH 는 지우고 행이 정한 -e 값만 넣는다 (k6 는 시스템 env 도 __ENV 로 읽는다 — 기본값 판정 #4 · #10).
#
# 판정 기준 (계획 §6):
#   #1  r1(/ok · VUS=5 · STAGGER_MS=1000 · DURATION=6s): 서로 다른 연결 ≥ 5 · 연결별 첫 요청 시각 오름차순 앞 5개에서
#       k번째 − 1번째 ∈ [(k−1)·1000 − 200, (k−1)·1000 + 600] ms (k = 2..5)
#   #2  r1: 같은 앞 5개 연결 모두 첫 요청 뒤 요청 수(count − 1) ≥ 20
#       판정 가능 조건 — r1 요약 stagger_ms = 1000 (게이트 2 — #6 · #7 과 같은 이유: 시차가 없는 스크립트가 그냥 통과하지 않게)
#   #3  r3(/ok · VUS=5 · STAGGER_MS=0 · DURATION=2s): 앞 5개 연결 첫 요청 범위 ≤ 300ms · 요약 stagger_ms = 0
#   #4  r4(/ok · VUS=50 · DURATION=3s · STAGGER_MS 없음): 요약 stagger_ms = 10 · 앞 50개 연결 첫 요청 범위 ∈ [340, 1090] ms
#   /reset 실행(#5 · #9 · #10)은 요약 conn_failed.count = http_reqs.count ≥ 3 일 때만 판정한다 — 아니면 판정 불가로 실패
#   #5  r5(/reset · VUS=1 · DURATION=3s · CONN_ERROR_SLEEP_MS=300): iterations ≤ 12
#   #6  r6(/e500 · #5 와 같은 env): iterations ≥ 50 · conn_failed.count = 0 · ranking_failed.rate = 1
#   #7  r7(/ok · VUS=1 · DURATION=3s · CONN_ERROR_SLEEP_MS=300 · STAGGER_MS=1000): iterations ≥ 50 · ranking_failed.rate = 0
#       #6 · #7 판정 가능 조건 — 요약 conn_error_sleep_ms = 300 (#7 은 stagger_ms = 1000 도). env 가 스크립트에 닿았을 때만
#       "쉬지 않는다"를 판정한다 (계획 §6 RED 예상 "요약 키 없음" — 지금 스크립트가 sleep 이 없어 그냥 통과하지 않게)
#   #8  r5 요약: lib.sh k6_rate_of ranking_failed = 1 · ranking_failed.passes = conn_failed.count
#   #9  r9(/reset · VUS=1 · DURATION=3s · CONN_ERROR_SLEEP_MS=0): iterations > r5 iterations × 3 · conn_error_sleep_ms = 0
#       (r5 도 /reset 판정 조건을 만족해야 한다)
#   #10 r10(/reset · VUS=1 · DURATION=3s · CONN_ERROR_SLEEP_MS 없음): conn_error_sleep_ms = 100 · iterations ≤ 32
#   #11 r1 요약 stagger_ms = 1000 · conn_error_sleep_ms = 100 (JSON 숫자) / r5 요약 conn_error_sleep_ms = 300
#   #12 r7 요약: lib.sh k6_value_of conn_failed count = 0 · JSON 값이 숫자 0 (누락 · null 아님)
#   #13 r7 요약: 기존 키 모두 존재 · http_req_duration 7통계 · lib.sh k6_rate_of ranking_failed · k6_value_of ranking_failed passes = JSON 값
#   #14 k6 inspect 기본 / -e STAGGER_MS=50 -e CONN_ERROR_SLEEP_MS=200 → 시나리오 1개 constant-vus · 400 · 2m0s / -e SMOKE=1 → constant-vus · 10 · 10s
#   #15 START_COMMIT 과 현재 ranking.js 의 `function rankingOk(` 줄부터 첫 칸 '}' 줄까지 · `const LIMIT_MATCH =` · `const LIMIT =` ·
#       `const URL =` 줄 (CR 제거) 이 같다
#   #16 START_COMMIT..END_COMMIT 커밋 범위 diff — 범위 밖 경로 0줄 (작업 트리 · untracked 는 보지 않는다 — 뜻 = "FIX-READ-CONNBURST 가
#       범위 밖을 건드리지 않았다". E7-CODE 기존테스트변경 #66 — 그 전에는 START_COMMIT 대비 작업 트리 diff + untracked)
#   #17 run_experiment.sh 주석 아닌 줄에 'STAGGER' · 'CONN_ERROR_SLEEP' 0 · pre_measure · load_k6_args 함수 본문(주석 아닌 줄)이 모두 read_k6_args 를 부른다
#   #18 README '## 2.' 표에 'FIX-READ-CONNBURST' 가 든 행 정확히 1개 — 'read' · '시차' · 숫자 토큰 10 · 100 · '4초' · '연결' 포함,
#       'FIX-MIXED-READRATE' · 'FIX-MIXED-CALIB' · 'PREP-5' 없음 (그 문자열로 행을 찾는 fixreadrate #16 · fixcalib #19 · prep5 #25 와 겹치지 않게)
#   #19 END_COMMIT:perf/README.md 의 '## 2.' 표 행 중 FIX-READ-CONNBURST 행을 뺀 줄 = START_COMMIT 의 '## 2.' 표 행
#       (E7-CODE 기존테스트변경 #66 — 그 전에는 현재 README 의 표 행)
#   #20 README '### 1-3.' 절 — 한 줄에 `STAGGER_MS` 와 숫자 10, 한 줄에 `CONN_ERROR_SLEEP_MS` 와 숫자 100 ·
#       첫 칸이 `run<n>/k6_summary.json` 인 표 행에 'stagger_ms' · 'conn_error_sleep_ms' · 'conn_failed'
#   #31 k6 inspect -e STAGGER_MS=abc / -1 / 1.5 · -e CONN_ERROR_SLEEP_MS=abc / -1 — 다섯 경우 모두 exit ≠ 0 · 출력에 그 env 이름
#   #32 k6 inspect -e STAGGER_MS=0 / 25 · -e CONN_ERROR_SLEEP_MS=0 / 250 — 네 경우 모두 exit 0 · 시나리오 1개 constant-vus · 400
#
# 주의: mock 대상 k6 run 8회(약 30초 부하 + 시작 · 정리)를 한다. 픽스처 · mock · 판정기 · 요약은 전부 WORK_DIR(mktemp, 저장소 밖)에 둔다.
#       trap 정리: mock 서버 종료(/__quit, 안 되면 kill) · WORK_DIR 삭제.
#
# RED 기록 (구현 전 — ranking.js 에 STAGGER_MS · CONN_ERROR_SLEEP_MS 없음 · 요약에 stagger_ms · conn_error_sleep_ms · conn_failed 없음,
#           README 미갱신):
#       실패 — #1(연결 5개 첫 요청 차 3–8ms) · #4(50 연결 범위 14ms · stagger_ms 없음) · #2 · #3 · #11(요약 키 없음) ·
#         #5 · #8 · #9 · #10(conn_failed 없어 /reset 판정 불가) · #6 · #7(판정 가능 조건 — 요약 키 없음) · #12(conn_failed 블록 없음) ·
#         #18 · #20(README 미갱신) · #31(env 를 무시해 inspect 가 exit 0).
#       통과 — #13 · #17(회귀) · #14 · #15 · #16 · #19(금지 가드) · #32(남김 행).
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../scripts/lib.sh
source "$ROOT_DIR/perf/scripts/lib.sh"

START_COMMIT="${START_COMMIT:-12ab6be0d16d8e9111bf17bd12efbdddec44ee47}"
END_COMMIT="${END_COMMIT:-20f001a}"
README_PATH="${README_PATH:-$ROOT_DIR/perf/README.md}"
K6_TIMEOUT="${K6_TIMEOUT:-120}"

RUN_SH="perf/scripts/run_experiment.sh"
RANKING_JS="perf/k6/ranking.js"
# k6 호출 전에 지우는 환경변수 — k6 는 시스템 env 를 __ENV 로 읽는다 (기본값 판정 #4 · #10 · #14)
K6_CLEAR=(STAGGER_MS CONN_ERROR_SLEEP_MS VUS DURATION URL SMOKE SUMMARY_PATH)
K6_UNSET=()
for v in "${K6_CLEAR[@]}"; do K6_UNSET+=("-u" "$v"); done

# 계획 §6 판정 한계
STAGGER_LO_MS=200      # #1 기대 시차보다 이만큼 이르면 실패
STAGGER_HI_MS=600      # #1 기대 시차보다 이만큼 늦으면 실패
AFTER_MIN=20           # #2 첫 요청 뒤 요청 수 하한
NOSTAGGER_MAX_MS=300   # #3 시차 없음의 첫 요청 범위 상한
DEF_RANGE_LO_MS=340    # #4 50 VU · 기본 10ms 의 첫 요청 범위 (기대 490ms)
DEF_RANGE_HI_MS=1090
RESET_MIN_REQS=3       # /reset 판정 조건 — http_reqs.count 하한
SLEEP300_MAX_ITER=12   # #5 CONN_ERROR_SLEEP_MS=300 · 3초
NOSLEEP_MIN_ITER=50    # #6 · #7 쉬지 않으면 3초에 이 이상
NOSLEEP_FACTOR=3       # #9 대기 0 이면 #5 의 이 배수 초과
SLEEP100_MAX_ITER=32   # #10 기본 100ms · 3초

WORK_DIR="$(mktemp -d)"
MOCK_PID=""
MOCK_PORT=""

# mock_get <경로> — mock 관리 경로 GET (성공 0). 판정 없음
mock_get() {
  [ -n "$MOCK_PORT" ] || return 1
  MSYS_NO_PATHCONV=1 node -e '
    const req = require("http").get({ host: "127.0.0.1", port: Number(process.argv[1]), path: process.argv[2], timeout: 5000 }, (r) => {
      r.resume();
      r.on("end", () => process.exit(r.statusCode === 200 ? 0 : 1));
    });
    req.on("timeout", () => { req.destroy(); process.exit(1); });
    req.on("error", () => process.exit(1));
  ' "$MOCK_PORT" "$1" >/dev/null 2>&1
}

cleanup() {
  local rc=$?
  if [ -n "$MOCK_PID" ]; then
    mock_get /__quit || true
    kill "$MOCK_PID" 2>/dev/null || true
    wait "$MOCK_PID" 2>/dev/null || true
  fi
  rm -rf "$WORK_DIR"
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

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
for cmd in k6 node git timeout; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "[전제] $cmd 가 없습니다" >&2
    exit 2
  fi
done

# ──────────────────────────────────────────────
# 공용 함수 (출처: perf/checks/fixreadrate_static.sh · prep4_static.sh)
# ──────────────────────────────────────────────

# section <번호> — README 의 "## <번호>." 절 본문 (다음 "## " 전까지)
section() { awk -v n="$1" 'index($0, "## " n ".") == 1 { inside = 1; next } /^## / { inside = 0 } inside' "$README_PATH"; }

# subsection <번호> — README 의 "### <번호>." 절 본문 (다음 "## " · "### " 전까지), CR 제거
subsection() { tr -d '\r' <"$README_PATH" | awk -v n="$1" 'index($0, "### " n ".") == 1 { inside = 1; next } /^##+ / { inside = 0 } inside'; }

# nocomma — 숫자 사이 천 단위 쉼표를 지운다 (1,000 → 1000)
nocomma() { sed -E ':a; s/([0-9]),([0-9]{3})/\1\2/; ta'; }

# has_num <텍스트> <수> — 텍스트에 그 수가 숫자 토큰으로 있으면 0 (앞뒤가 숫자가 아님)
has_num() { printf '%s' "$1" | grep -qE "(^|[^0-9])$2([^0-9]|$)"; }

# count_lines <문자열> — 빈 문자열이면 0
count_lines() { printf '%s' "$1" | grep -c '' || true; }

# native_path <경로> — Windows(Git Bash)면 cygpath -m (k6 · node 는 네이티브 프로그램). Linux 는 그대로
native_path() {
  if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi
}

# join_bad <배열 원소...> — " / " 로 잇는다
join_bad() { printf '%s / ' "$@" | sed 's# / $##'; }

# out_tail <이름> — WORK_DIR/<이름>.out 의 빈 줄 아닌 마지막 3줄 (한 줄, 240자)
out_tail() { tr -d '\r' <"$WORK_DIR/$1.out" | grep -vE '^[[:space:]]*$' | tail -3 | tr '\n' ' ' | cut -c1-240; }

# k6_scenario [-e K=V ...] — k6 inspect ranking.js 결과 "시나리오 수|executor|vus|duration" (실패하면 "ERR:exit=<rc> <출력>")
#   (출처: prep4_static.sh k6_scenario — 호출 환경의 K6_CLEAR 를 지운다)
k6_scenario() {
  local out rc=0
  out="$(cd "$ROOT_DIR" && env "${K6_UNSET[@]}" MSYS_NO_PATHCONV=1 k6 inspect "$@" "$RANKING_JS" 2>&1)" || rc=$?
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

# inspect_raw <이름> [-e K=V ...] — k6 inspect ranking.js, stdout+stderr → <이름>.out, 종료 코드 → <이름>.rc
inspect_raw() {
  local name="$1" rc=0
  shift
  (cd "$ROOT_DIR" && env "${K6_UNSET[@]}" MSYS_NO_PATHCONV=1 k6 inspect "$@" "$RANKING_JS") >"$WORK_DIR/$name.out" 2>&1 || rc=$?
  echo "$rc" >"$WORK_DIR/$name.rc"
}

# ──────────────────────────────────────────────
# mock 서버 · 판정기 (node)
# ──────────────────────────────────────────────
cat >"$WORK_DIR/mock.js" <<'JS'
// FIX-READ-CONNBURST 인수 검사용 mock — 연결별 첫 요청 시각 · 요청 수를 센다 (헤더 계약)
const http = require("http");
const fs = require("fs");
const path = require("path");
const [portFile, dumpDir] = process.argv.slice(2);
const OK_BODY = JSON.stringify({
  success: true,
  data: [
    { player_id: 1, vote_count: "50" },
    { player_id: 2, vote_count: "40" },
    { player_id: 3, vote_count: "30" },
    { player_id: 4, vote_count: "20" },
    { player_id: 5, vote_count: "10" },
  ],
});
const ERR_BODY = JSON.stringify({ success: false, error: { code: "INTERNAL_ERROR", message: "mock 500" } });
let nextId = 0;
let conns = new Map();
const server = http.createServer((req, res) => {
  const u = new URL(req.url, "http://127.0.0.1");
  if (u.pathname === "/__dump") {
    const list = [...conns.entries()].map(([id, c]) => ({ id, first: c.first, last: c.last, count: c.count }));
    fs.writeFileSync(path.join(dumpDir, u.searchParams.get("name") + ".conns.json"), JSON.stringify({ conns: list }));
    conns = new Map();
    res.end("ok");
    return;
  }
  if (u.pathname === "/__quit") {
    res.end("bye");
    server.close();
    setTimeout(() => process.exit(0), 50);
    return;
  }
  const now = Date.now();
  const id = req.socket.__connId;
  let c = conns.get(id);
  if (!c) { c = { first: now, last: now, count: 0 }; conns.set(id, c); }
  c.count++;
  c.last = now;
  if (u.pathname === "/ok") {
    res.writeHead(200, { "Content-Type": "application/json" });
    res.end(OK_BODY);
  } else if (u.pathname === "/e500") {
    res.writeHead(500, { "Content-Type": "application/json" });
    res.end(ERR_BODY);
  } else if (u.pathname === "/reset") {
    const s = req.socket;
    if (typeof s.resetAndDestroy === "function") s.resetAndDestroy();
    else s.destroy();
  } else {
    res.writeHead(404);
    res.end();
  }
});
server.on("connection", (s) => { s.__connId = ++nextId; });
server.keepAliveTimeout = 60000;
server.listen(0, "127.0.0.1", () => fs.writeFileSync(portFile, String(server.address().port)));
JS

cat >"$WORK_DIR/judge.js" <<'JS'
// FIX-READ-CONNBURST 판정기 — 출력 "ok<TAB>요약" 또는 "ng<TAB>실제"
const fs = require("fs");
const out = (ok, msg) => process.stdout.write((ok ? "ok" : "ng") + "\t" + String(msg).replace(/[\t\r\n]+/g, " ").slice(0, 900));
const J = JSON.stringify;
const isNum = (x) => typeof x === "number" && Number.isFinite(x);
const readJSON = (p) => JSON.parse(fs.readFileSync(p, "utf8"));
// sum — 요약 JSON (없으면 문자열 사유)
function sum(p) {
  if (!fs.existsSync(p)) return "판정 불가 — 요약 파일 없음";
  try { return readJSON(p); } catch (e) { return "판정 불가 — 요약 JSON 아님 (" + e.message + ")"; }
}
const get = (o, k) => k.split(".").reduce((a, x) => (a && typeof a === "object" ? a[x] : undefined), o);
// conns — mock 연결 목록 (첫 요청 시각 오름차순)
function conns(p) {
  if (!fs.existsSync(p)) return "판정 불가 — mock 연결 기록 없음";
  const j = readJSON(p);
  return (j.conns || []).slice().sort((a, b) => a.first - b.first);
}
// resetPre — /reset 실행 판정 조건: conn_failed.count = http_reqs.count ≥ min (아니면 사유)
function resetPre(s, min) {
  const cf = get(s, "conn_failed.count"), hr = get(s, "http_reqs.count");
  if (!isNum(cf) || !isNum(hr) || cf !== hr || hr < min)
    return "판정 불가 — /reset 전제 conn_failed.count = http_reqs.count ≥ " + min + " 아님 (conn_failed.count=" + J(cf) + " · http_reqs.count=" + J(hr) + ")";
  return "";
}
const H = {
  // r1 <conns> <n> <step> <lo> <hi> — #1 연결별 첫 요청 시차
  r1(cp, n, step, lo, hi) {
    const c = conns(cp);
    if (typeof c === "string") return out(false, c);
    n = Number(n); step = Number(step); lo = Number(lo); hi = Number(hi);
    if (c.length < n) return out(false, "서로 다른 연결 " + c.length + "개 (기대 ≥ " + n + ")");
    const t0 = c[0].first, bad = [], note = [];
    for (let k = 2; k <= n; k++) {
      const d = c[k - 1].first - t0, want = (k - 1) * step;
      note.push(k + "번째 −1번째 = " + d + "ms");
      if (!(d >= want - lo && d <= want + hi)) bad.push(k + "번째 − 1번째 = " + d + "ms (기대 " + (want - lo) + "–" + (want + hi) + ")");
    }
    bad.length ? out(false, bad.join(", ") + " | 연결 " + c.length + "개") : out(true, "연결 " + c.length + "개 · " + note.join(" · "));
  },
  // after <conns> <n> <min> <요약> <stagger 기대> — #2 앞 n 연결 모두 첫 요청 뒤 요청 수 ≥ min
  //   (판정 가능 조건 — 요약 stagger_ms = 기대값)
  after(cp, n, min, sp, want) {
    const s = sum(sp);
    if (typeof s === "string") return out(false, s);
    if (get(s, "stagger_ms") !== Number(want)) return out(false, "판정 불가 — 요약 stagger_ms=" + J(get(s, "stagger_ms")) + " (기대 " + want + " — env 반영 확인)");
    const c = conns(cp);
    if (typeof c === "string") return out(false, c);
    n = Number(n); min = Number(min);
    if (c.length < n) return out(false, "서로 다른 연결 " + c.length + "개 (기대 ≥ " + n + ")");
    const after = c.slice(0, n).map((x) => x.count - 1);
    const bad = after.map((a, i) => (a >= min ? null : (i + 1) + "번째 연결 " + a)).filter(Boolean);
    bad.length ? out(false, "첫 요청 뒤 요청 수 < " + min + ": " + bad.join(", ") + " | 전체 " + J(after))
               : out(true, "앞 " + n + "개 연결(첫 요청 순) 첫 요청 뒤 요청 수 " + J(after));
  },
  // range <conns> <n> <lo> <hi> <요약> <stagger 기대> — #3 · #4 앞 n 연결 첫 요청 범위 · 요약 stagger_ms
  range(cp, n, lo, hi, sp, want) {
    const c = conns(cp), s = sum(sp), bad = [];
    n = Number(n); lo = Number(lo); hi = Number(hi);
    let r = "?";
    if (typeof c === "string") bad.push(c);
    else if (c.length < n) bad.push("서로 다른 연결 " + c.length + "개 (기대 ≥ " + n + ")");
    else {
      r = c[n - 1].first - c[0].first;
      if (!(r >= lo && r <= hi)) bad.push("앞 " + n + "개 연결 첫 요청 범위 " + r + "ms (기대 " + lo + "–" + hi + ")");
    }
    if (typeof s === "string") bad.push(s);
    else if (get(s, "stagger_ms") !== Number(want)) bad.push("요약 stagger_ms=" + J(get(s, "stagger_ms")) + " (기대 " + want + ")");
    bad.length ? out(false, bad.join(", ")) : out(true, "앞 " + n + "개 연결 첫 요청 범위 " + r + "ms · stagger_ms " + want);
  },
  // r5 <요약> <max> — #5
  r5(sp, max) {
    const s = sum(sp);
    if (typeof s === "string") return out(false, s);
    const pre = resetPre(s, 3);
    if (pre) return out(false, pre);
    const it = get(s, "iterations");
    isNum(it) && it <= Number(max) ? out(true, "conn_failed.count = http_reqs.count = " + get(s, "http_reqs.count") + " · iterations " + it + " ≤ " + max)
                                   : out(false, "iterations=" + J(it) + " (기대 ≤ " + max + ") · http_reqs.count=" + get(s, "http_reqs.count"));
  },
  // r6 <요약> <min> — #6 (판정 가능 조건 conn_error_sleep_ms = 300)
  r6(sp, min) {
    const s = sum(sp);
    if (typeof s === "string") return out(false, s);
    if (get(s, "conn_error_sleep_ms") !== 300) return out(false, "판정 불가 — 요약 conn_error_sleep_ms=" + J(get(s, "conn_error_sleep_ms")) + " (기대 300 — env 반영 확인) · iterations=" + J(get(s, "iterations")));
    const bad = [], it = get(s, "iterations"), cf = get(s, "conn_failed.count"), rr = get(s, "ranking_failed.rate");
    if (!(isNum(it) && it >= Number(min))) bad.push("iterations=" + J(it) + " (기대 ≥ " + min + ")");
    if (cf !== 0) bad.push("conn_failed.count=" + J(cf) + " (기대 0)");
    if (rr !== 1) bad.push("ranking_failed.rate=" + J(rr) + " (기대 1)");
    bad.length ? out(false, bad.join(", ")) : out(true, "iterations " + it + " · conn_failed.count 0 · ranking_failed.rate 1");
  },
  // r7 <요약> <min> — #7 (판정 가능 조건 conn_error_sleep_ms = 300 · stagger_ms = 1000)
  r7(sp, min) {
    const s = sum(sp);
    if (typeof s === "string") return out(false, s);
    if (get(s, "conn_error_sleep_ms") !== 300 || get(s, "stagger_ms") !== 1000)
      return out(false, "판정 불가 — 요약 conn_error_sleep_ms=" + J(get(s, "conn_error_sleep_ms")) + " · stagger_ms=" + J(get(s, "stagger_ms")) +
        " (기대 300 · 1000 — env 반영 확인) · iterations=" + J(get(s, "iterations")) + " · ranking_failed.rate=" + J(get(s, "ranking_failed.rate")));
    const bad = [], it = get(s, "iterations"), rr = get(s, "ranking_failed.rate");
    if (!(isNum(it) && it >= Number(min))) bad.push("iterations=" + J(it) + " (기대 ≥ " + min + ")");
    if (rr !== 0) bad.push("ranking_failed.rate=" + J(rr) + " (기대 0)");
    bad.length ? out(false, bad.join(", ")) : out(true, "iterations " + it + " · ranking_failed.rate 0");
  },
  // r8 <요약> <k6_rate_of 값> — #8
  r8(sp, rate) {
    const s = sum(sp);
    if (typeof s === "string") return out(false, s);
    const pre = resetPre(s, 3);
    if (pre) return out(false, pre + " · k6_rate_of ranking_failed='" + rate + "'");
    const bad = [], ps = get(s, "ranking_failed.passes"), cf = get(s, "conn_failed.count");
    if (!(rate !== "" && Number(rate) === 1)) bad.push("k6_rate_of ranking_failed='" + rate + "' (기대 1)");
    if (!(isNum(ps) && ps === cf)) bad.push("ranking_failed.passes=" + J(ps) + " ≠ conn_failed.count=" + J(cf));
    bad.length ? out(false, bad.join(", ")) : out(true, "k6_rate_of ranking_failed=" + rate + " · ranking_failed.passes " + ps + " = conn_failed.count " + cf);
  },
  // r9 <요약 r9> <요약 r5> <배수> — #9
  r9(sp, sp5, factor) {
    const s = sum(sp), s5 = sum(sp5);
    if (typeof s === "string") return out(false, s);
    if (typeof s5 === "string") return out(false, "r5 " + s5);
    const pre = resetPre(s, 3), pre5 = resetPre(s5, 3);
    if (pre) return out(false, pre);
    if (pre5) return out(false, "r5 " + pre5);
    const bad = [], it = get(s, "iterations"), it5 = get(s5, "iterations"), cs = get(s, "conn_error_sleep_ms");
    if (!(isNum(it) && isNum(it5) && it > it5 * Number(factor))) bad.push("iterations=" + J(it) + " (기대 > r5 iterations " + J(it5) + " × " + factor + ")");
    if (cs !== 0) bad.push("conn_error_sleep_ms=" + J(cs) + " (기대 0)");
    bad.length ? out(false, bad.join(", ")) : out(true, "iterations " + it + " > r5 " + it5 + " × " + factor + " · conn_error_sleep_ms 0");
  },
  // r10 <요약> <max> — #10
  r10(sp, max) {
    const s = sum(sp);
    if (typeof s === "string") return out(false, s);
    const bad = [], cs = get(s, "conn_error_sleep_ms");
    if (cs !== 100) bad.push("conn_error_sleep_ms=" + J(cs) + " (기대 100)");
    const pre = resetPre(s, 3);
    if (pre) bad.push(pre);
    else {
      const it = get(s, "iterations");
      if (!(isNum(it) && it <= Number(max))) bad.push("iterations=" + J(it) + " (기대 ≤ " + max + ")");
    }
    bad.length ? out(false, bad.join(", ")) : out(true, "conn_error_sleep_ms 100 · iterations " + get(s, "iterations") + " ≤ " + max);
  },
  // r11 <요약 r1> <요약 r5> — #11
  r11(sp1, sp5) {
    const s1 = sum(sp1), s5 = sum(sp5), bad = [];
    if (typeof s1 === "string") bad.push("r1 " + s1);
    else {
      if (get(s1, "stagger_ms") !== 1000) bad.push("r1 stagger_ms=" + J(get(s1, "stagger_ms")) + " (기대 숫자 1000)");
      if (get(s1, "conn_error_sleep_ms") !== 100) bad.push("r1 conn_error_sleep_ms=" + J(get(s1, "conn_error_sleep_ms")) + " (기대 숫자 100)");
    }
    if (typeof s5 === "string") bad.push("r5 " + s5);
    else if (get(s5, "conn_error_sleep_ms") !== 300) bad.push("r5 conn_error_sleep_ms=" + J(get(s5, "conn_error_sleep_ms")) + " (기대 숫자 300)");
    bad.length ? out(false, bad.join(", ")) : out(true, "r1 stagger_ms 1000 · conn_error_sleep_ms 100 / r5 conn_error_sleep_ms 300");
  },
  // r12 <요약> <k6_value_of 값> — #12
  r12(sp, v) {
    const s = sum(sp);
    if (typeof s === "string") return out(false, s);
    const cf = get(s, "conn_failed.count"), bad = [];
    if (v !== "0") bad.push("k6_value_of conn_failed count='" + v + "' (기대 0)");
    if (cf !== 0) bad.push("JSON conn_failed.count=" + J(cf) + " (기대 숫자 0)" + (get(s, "conn_failed") === undefined ? " — conn_failed 블록 없음" : ""));
    bad.length ? out(false, bad.join(", ")) : out(true, "k6_value_of conn_failed count=0 · JSON 숫자 0");
  },
  // r13 <요약> <k6_rate_of ranking_failed> <k6_value_of ranking_failed passes> — #13
  r13(sp, rate, passes) {
    const s = sum(sp);
    if (typeof s === "string") return out(false, s);
    const bad = [];
    for (const k of ["vus", "duration", "url", "smoke", "http_reqs.count", "http_reqs.rate", "http_req_failed.rate",
                     "ranking_failed.rate", "ranking_failed.passes", "ranking_failed.fails", "iterations", "test_run_duration_ms"])
      if (get(s, k) === undefined) bad.push(k + " 없음");
    for (const k of ["avg", "min", "med", "max", "p(90)", "p(95)", "p(99)"])
      if (!s.http_req_duration || s.http_req_duration[k] === undefined) bad.push("http_req_duration." + k + " 없음");
    const jr = get(s, "ranking_failed.rate"), jp = get(s, "ranking_failed.passes");
    if (!(rate !== "" && isNum(jr) && Number(rate) === jr)) bad.push("k6_rate_of ranking_failed='" + rate + "' ≠ JSON " + J(jr));
    if (!(passes !== "" && isNum(jp) && Number(passes) === jp)) bad.push("k6_value_of ranking_failed passes='" + passes + "' ≠ JSON " + J(jp));
    bad.length ? out(false, bad.join(", ")) : out(true, "기존 키 모두 있음 · k6_rate_of ranking_failed=" + rate + " · k6_value_of ranking_failed passes=" + passes + " = JSON");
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

# jsj <판정> [인자...] — 판정기 실행. 출력 "ok|ng<TAB>…"
jsj() { MSYS_NO_PATHCONV=1 node "$JUDGE_JS" "$@" 2>&1 || true; }

# judge_row <행> <동작> <기대> <판정> [인자...] — 판정기 결과로 pass / fail (출처: fixreadrate_run.sh)
judge_row() {
  local row="$1" act="$2" want="$3" res v note
  shift 3
  res="$(jsj "$@")"
  IFS=$'\t' read -r v note <<<"$res"
  if [ "$v" = "ok" ]; then pass "$row" "$note"; else fail "$row" "$act" "$want" "${note:-$res}"; fi
}

# sum_path <이름> — mock 실행 <이름> 의 요약 경로 (네이티브) · conns_path <이름> — mock 연결 기록 경로 (네이티브)
sum_path() { native_path "$WORK_DIR/$1.summary.json"; }
conns_path() { native_path "$WORK_DIR/$1.conns.json"; }

# k6_mock <이름> <mock 경로> [-e K=V ...] — mock 대상 k6 run (저장소 루트, K6_CLEAR 를 지운 뒤 행의 -e 만).
#   stdout+stderr → <이름>.out, 종료 코드 → <이름>.rc, 요약 → <이름>.summary.json, 끝난 뒤 mock 연결 기록 → <이름>.conns.json
k6_mock() {
  local name="$1" mpath="$2" rc=0
  shift 2
  (cd "$ROOT_DIR" && env "${K6_UNSET[@]}" K6_NO_USAGE_REPORT=true MSYS_NO_PATHCONV=1 timeout -k 10 "$K6_TIMEOUT" \
    k6 run -q -e "URL=http://127.0.0.1:$MOCK_PORT$mpath?limit=5" -e "SUMMARY_PATH=$(sum_path "$name")" "$@" "$RANKING_JS") \
    >"$WORK_DIR/$name.out" 2>&1 || rc=$?
  echo "$rc" >"$WORK_DIR/$name.rc"
  mock_get "/__dump?name=$name" || echo "[mock] 경고: $name 연결 기록을 받지 못했다" >&2
  echo "[실행] $name — k6 run $mpath $* → exit=$rc · $(out_tail "$name" | cut -c1-160)"
}

# ──────────────────────────────────────────────
# mock 기동
# ──────────────────────────────────────────────
PORT_FILE="$WORK_DIR/mock.port"
MSYS_NO_PATHCONV=1 node "$(native_path "$WORK_DIR/mock.js")" "$(native_path "$PORT_FILE")" "$(native_path "$WORK_DIR")" \
  >"$WORK_DIR/mock.log" 2>&1 &
MOCK_PID=$!
for _ in $(seq 1 100); do
  [ -s "$PORT_FILE" ] && break
  sleep 0.1
done
MOCK_PORT="$(tr -d '\r\n' <"$PORT_FILE" 2>/dev/null || true)"
if ! [[ "$MOCK_PORT" =~ ^[0-9]+$ ]]; then
  echo "[전제] mock 서버가 뜨지 않았습니다 ($(tr -d '\r' <"$WORK_DIR/mock.log" | tail -3 | tr '\n' ' '))" >&2
  exit 2
fi
echo "[준비] mock 127.0.0.1:$MOCK_PORT · k6 $(k6 version 2>&1 | head -n 1 | tr -d '\r') · node $(node --version)"

# ──────────────────────────────────────────────
# mock 대상 k6 run (r1 · r3 · r4 · r7 · r6 · r5 · r10 · r9)
# ──────────────────────────────────────────────
k6_mock r1 /ok -e VUS=5 -e STAGGER_MS=1000 -e DURATION=6s
k6_mock r3 /ok -e VUS=5 -e STAGGER_MS=0 -e DURATION=2s
k6_mock r4 /ok -e VUS=50 -e DURATION=3s
k6_mock r7 /ok -e VUS=1 -e DURATION=3s -e CONN_ERROR_SLEEP_MS=300 -e STAGGER_MS=1000
k6_mock r6 /e500 -e VUS=1 -e DURATION=3s -e CONN_ERROR_SLEEP_MS=300
k6_mock r5 /reset -e VUS=1 -e DURATION=3s -e CONN_ERROR_SLEEP_MS=300
k6_mock r10 /reset -e VUS=1 -e DURATION=3s
k6_mock r9 /reset -e VUS=1 -e DURATION=3s -e CONN_ERROR_SLEEP_MS=0
echo

# ──────────────────────────────────────────────
# 행 #1: 첫 반복 전 VU별로 시차를 둔다
# ──────────────────────────────────────────────
judge_row 1 "첫 반복 전 VU별로 시차를 둔다" \
  "r1(/ok · VUS=5 · STAGGER_MS=1000 · DURATION=6s) 서로 다른 연결 ≥ 5 · 첫 요청 순 k번째 − 1번째 ∈ [(k−1)·1000 − $STAGGER_LO_MS, (k−1)·1000 + $STAGGER_HI_MS] ms (k=2..5)" \
  r1 "$(conns_path r1)" 5 1000 "$STAGGER_LO_MS" "$STAGGER_HI_MS"

# ──────────────────────────────────────────────
# 행 #2: 두 번째 반복부터는 쉬지 않는다
# ──────────────────────────────────────────────
judge_row 2 "두 번째 반복부터는 쉬지 않는다" \
  "r1 요약 stagger_ms = 1000(판정 가능 조건) · 첫 요청 순 앞 5개 연결(첫 요청이 가장 늦은 연결 포함) 모두 첫 요청 뒤 요청 수 ≥ $AFTER_MIN" \
  after "$(conns_path r1)" 5 "$AFTER_MIN" "$(sum_path r1)" 1000

# ──────────────────────────────────────────────
# 행 #3: STAGGER_MS=0 이면 시차가 없다
# ──────────────────────────────────────────────
judge_row 3 "STAGGER_MS=0 이면 시차가 없다" \
  "r3(/ok · VUS=5 · STAGGER_MS=0 · DURATION=2s) 앞 5개 연결 첫 요청 범위 ≤ ${NOSTAGGER_MAX_MS}ms · 요약 stagger_ms = 0" \
  range "$(conns_path r3)" 5 0 "$NOSTAGGER_MAX_MS" "$(sum_path r3)" 0

# ──────────────────────────────────────────────
# 행 #4: 기본 시차는 10ms다
# ──────────────────────────────────────────────
judge_row 4 "기본 시차는 10ms다" \
  "r4(/ok · VUS=50 · DURATION=3s · STAGGER_MS 없음) 요약 stagger_ms = 10 · 앞 50개 연결 첫 요청 범위 ∈ [$DEF_RANGE_LO_MS, $DEF_RANGE_HI_MS] ms" \
  range "$(conns_path r4)" 50 "$DEF_RANGE_LO_MS" "$DEF_RANGE_HI_MS" "$(sum_path r4)" 10

# ──────────────────────────────────────────────
# 행 #5: 연결 실패(status 0) 뒤에는 쉰다
# ──────────────────────────────────────────────
judge_row 5 "연결 실패(status 0) 뒤에는 쉰다" \
  "r5(/reset · VUS=1 · DURATION=3s · CONN_ERROR_SLEEP_MS=300) 전제 conn_failed.count = http_reqs.count ≥ $RESET_MIN_REQS · iterations ≤ $SLEEP300_MAX_ITER" \
  r5 "$(sum_path r5)" "$SLEEP300_MAX_ITER"

# ──────────────────────────────────────────────
# 행 #6: HTTP 500 실패에는 쉬지 않는다
# ──────────────────────────────────────────────
judge_row 6 "HTTP 500 실패에는 쉬지 않는다" \
  "r6(/e500 · #5 와 같은 env) 요약 conn_error_sleep_ms = 300(판정 가능 조건) · iterations ≥ $NOSLEEP_MIN_ITER · conn_failed.count = 0 · ranking_failed.rate = 1" \
  r6 "$(sum_path r6)" "$NOSLEEP_MIN_ITER"

# ──────────────────────────────────────────────
# 행 #7: 정상 응답(200)에는 쉬지 않는다
# ──────────────────────────────────────────────
judge_row 7 "정상 응답(200)에는 쉬지 않는다" \
  "r7(/ok · VUS=1 · DURATION=3s · CONN_ERROR_SLEEP_MS=300 · STAGGER_MS=1000) 요약 conn_error_sleep_ms = 300 · stagger_ms = 1000(판정 가능 조건) · iterations ≥ $NOSLEEP_MIN_ITER · ranking_failed.rate = 0" \
  r7 "$(sum_path r7)" "$NOSLEEP_MIN_ITER"

# ──────────────────────────────────────────────
# 행 #8: 연결 실패는 실패로 센다 (판정 불변)
# ──────────────────────────────────────────────
RATE8="$(k6_rate_of "$WORK_DIR/r5.summary.json" ranking_failed)"
judge_row 8 "연결 실패는 실패로 센다 (판정 불변)" \
  "r5 요약 — lib.sh k6_rate_of ranking_failed = 1 · ranking_failed.passes = conn_failed.count (전제 conn_failed.count = http_reqs.count ≥ $RESET_MIN_REQS)" \
  r8 "$(sum_path r5)" "$RATE8"

# ──────────────────────────────────────────────
# 행 #9: 연결 오류 대기 0 이면 쉬지 않는다
# ──────────────────────────────────────────────
judge_row 9 "연결 오류 대기 0 이면 쉬지 않는다" \
  "r9(/reset · VUS=1 · DURATION=3s · CONN_ERROR_SLEEP_MS=0) 전제 #5 와 같음 · iterations > r5 iterations × $NOSLEEP_FACTOR · conn_error_sleep_ms = 0" \
  r9 "$(sum_path r9)" "$(sum_path r5)" "$NOSLEEP_FACTOR"

# ──────────────────────────────────────────────
# 행 #10: 기본 연결 오류 대기는 100ms다
# ──────────────────────────────────────────────
judge_row 10 "기본 연결 오류 대기는 100ms다" \
  "r10(/reset · VUS=1 · DURATION=3s · CONN_ERROR_SLEEP_MS 없음) conn_error_sleep_ms = 100 · 전제 #5 와 같음 · iterations ≤ $SLEEP100_MAX_ITER" \
  r10 "$(sum_path r10)" "$SLEEP100_MAX_ITER"

# ──────────────────────────────────────────────
# 행 #11: 요약에 시차 · 대기 실효값이 남는다
# ──────────────────────────────────────────────
judge_row 11 "요약에 시차 · 대기 실효값이 남는다" \
  "r1 요약 stagger_ms 1000 · conn_error_sleep_ms 100 (JSON 숫자) / r5 요약 conn_error_sleep_ms 300" \
  r11 "$(sum_path r1)" "$(sum_path r5)"

# ──────────────────────────────────────────────
# 행 #12: 연결 실패가 없으면 0으로 남는다
# ──────────────────────────────────────────────
V12="$(k6_value_of "$WORK_DIR/r7.summary.json" conn_failed count)"
judge_row 12 "연결 실패가 없으면 0으로 남는다" \
  "r7 요약 — lib.sh k6_value_of conn_failed count = 0 · JSON conn_failed.count 숫자 0 (누락 · null 아님)" \
  r12 "$(sum_path r7)" "$V12"

# ──────────────────────────────────────────────
# 행 #13: 기존 요약 형식이 유지된다
# ──────────────────────────────────────────────
RATE13="$(k6_rate_of "$WORK_DIR/r7.summary.json" ranking_failed)"
PASSES13="$(k6_value_of "$WORK_DIR/r7.summary.json" ranking_failed passes)"
judge_row 13 "기존 요약 형식이 유지된다" \
  "r7 요약에 vus · duration · url · smoke · http_reqs{count,rate} · http_req_duration 7통계 · http_req_failed.rate · ranking_failed{rate,passes,fails} · iterations · test_run_duration_ms · lib.sh k6_rate_of ranking_failed · k6_value_of ranking_failed passes = JSON 값" \
  r13 "$(sum_path r7)" "$RATE13" "$PASSES13"

# ──────────────────────────────────────────────
# 행 #14: 실행기 · VU · 시간이 그대로다
# ──────────────────────────────────────────────
OUT14A="$(k6_scenario)"
OUT14B="$(k6_scenario -e STAGGER_MS=50 -e CONN_ERROR_SLEEP_MS=200)"
OUT14C="$(k6_scenario -e SMOKE=1)"
BAD14=()
[ "$OUT14A" = "1|constant-vus|400|2m0s" ] || BAD14+=("기본 = $OUT14A")
[ "$OUT14B" = "1|constant-vus|400|2m0s" ] || BAD14+=("STAGGER_MS=50 · CONN_ERROR_SLEEP_MS=200 = $OUT14B")
[ "$OUT14C" = "1|constant-vus|10|10s" ] || BAD14+=("SMOKE=1 = $OUT14C")
if [ "${#BAD14[@]}" = "0" ]; then
  pass 14 "k6 inspect 기본 · STAGGER_MS=50 CONN_ERROR_SLEEP_MS=200 → constant-vus 400 2m0s / SMOKE=1 → constant-vus 10 10s"
else
  fail 14 "실행기 · VU · 시간이 그대로다" \
    "k6 inspect (시나리오 수|executor|vus|duration) 기본 = 1|constant-vus|400|2m0s · -e STAGGER_MS=50 -e CONN_ERROR_SLEEP_MS=200 = 같음 · -e SMOKE=1 = 1|constant-vus|10|10s" \
    "$(join_bad "${BAD14[@]}")"
fi

# ──────────────────────────────────────────────
# 행 #15: 응답 검사가 그대로다 (START_COMMIT 의 ranking.js 와 같은 텍스트)
# ──────────────────────────────────────────────
# ranking_parts — stdin(ranking.js) 에서 rankingOk 본문 · LIMIT_MATCH · LIMIT · URL 정의 줄 (CR 제거)
ranking_parts() {
  tr -d '\r' | awk '
    /^function rankingOk\(/ { inside = 1 }
    inside { print; if ($0 ~ /^\}/) inside = 0; next }
    /^const LIMIT_MATCH = / || /^const LIMIT = / || /^const URL = / { print }
  '
}
OLD15="$(cd "$ROOT_DIR" && git show "$START_COMMIT:$RANKING_JS" 2>/dev/null | ranking_parts || true)"
NEW15="$(ranking_parts <"$ROOT_DIR/$RANKING_JS")"
if [ -n "$OLD15" ] && [ "$OLD15" = "$NEW15" ]; then
  pass 15 "rankingOk 본문 · LIMIT_MATCH · LIMIT · URL 줄 $(count_lines "$NEW15")줄 = $START_COMMIT 의 텍스트"
else
  fail 15 "응답 검사가 그대로다" \
    "$RANKING_JS 의 rankingOk 본문 · 'const LIMIT_MATCH =' · 'const LIMIT =' · 'const URL =' 줄이 $START_COMMIT 과 같은 텍스트" \
    "START $(count_lines "$OLD15")줄 · 현재 $(count_lines "$NEW15")줄 · 다른 줄: $(diff <(printf '%s\n' "$OLD15") <(printf '%s\n' "$NEW15") | grep -E '^[<>]' | head -3 | paste -sd'/' - | cut -c1-240 || true)"
fi

# ──────────────────────────────────────────────
# 행 #16: 범위 밖 경로를 건드리지 않는다 (START_COMMIT..END_COMMIT 커밋 범위 diff)
#   (E7-CODE 기존테스트변경 #66 — FIX-READ-CONNBURST 수용 커밋으로 고정, 작업 트리 · untracked 비교 제거)
# ──────────────────────────────────────────────
S16_PATHS=(server/src db k6 docker-compose.yml nginx perf/pg perf/sql perf/bases perf/docker-compose.perf.yml perf/k6/mixed_1561.js perf/scripts)
ALL16="$(cd "$ROOT_DIR" && git diff --name-only "$START_COMMIT" "$END_COMMIT" -- "${S16_PATHS[@]}" 2>&1 | tr -d '\r' | sed '/^$/d' || true)"
N16="$(count_lines "$ALL16")"
if [ "$N16" = "0" ]; then
  pass 16 "git diff --name-only $START_COMMIT $END_COMMIT -- ${S16_PATHS[*]} = 0줄"
else
  fail 16 "범위 밖 경로를 건드리지 않는다" \
    "$START_COMMIT..$END_COMMIT 의 ${S16_PATHS[*]} 변경 0줄" \
    "${N16}줄: $(printf '%s' "$ALL16" | paste -sd',' - | cut -c1-240)"
fi

# ──────────────────────────────────────────────
# 행 #17: 워밍업과 회차가 같은 스크립트 · 설정을 쓴다 (run_experiment.sh 정적)
# ──────────────────────────────────────────────
# nc_lines <파일> — CR · # 주석 줄을 뺀 줄 ("<줄 번호>:<내용>")
nc_lines() { tr -d '\r' <"$1" | grep -nvE '^[[:space:]]*#' || true; }
# fn_body <파일> <함수 이름> — "<이름>() {" 줄 다음부터 첫 칸 '}' 줄 전까지 (CR · # 주석 줄 제외)
fn_body() {
  tr -d '\r' <"$1" | awk -v f="$2" '
    index($0, f "() {") == 1 { inside = 1; next }
    inside && /^\}/ { exit }
    inside && !/^[[:space:]]*#/ { print }
  '
}
RUN_FILE="$ROOT_DIR/$RUN_SH"
ENV17="$(nc_lines "$RUN_FILE" | grep -E 'STAGGER|CONN_ERROR_SLEEP' | cut -d: -f1 | paste -sd',' - || true)"
PRE17="$(fn_body "$RUN_FILE" pre_measure)"
LOAD17="$(fn_body "$RUN_FILE" load_k6_args)"
BAD17=()
[ -z "$ENV17" ] || BAD17+=("주석 아닌 줄의 STAGGER · CONN_ERROR_SLEEP 언급 (줄 $ENV17)")
if [ -z "$PRE17" ]; then
  BAD17+=("pre_measure() 함수 없음")
elif ! printf '%s\n' "$PRE17" | grep -qE '(^|[[:space:];])read_k6_args([[:space:]]|$)'; then
  BAD17+=("pre_measure 본문에 read_k6_args 호출 없음 (read 워밍업)")
fi
if [ -z "$LOAD17" ]; then
  BAD17+=("load_k6_args() 함수 없음")
elif ! printf '%s\n' "$LOAD17" | grep -qE '(^|[[:space:];])read_k6_args([[:space:]]|$)'; then
  BAD17+=("load_k6_args 본문에 read_k6_args 호출 없음 (read 회차)")
fi
if [ "${#BAD17[@]}" = "0" ]; then
  pass 17 "(정적) $RUN_SH 주석 아닌 줄에 STAGGER · CONN_ERROR_SLEEP 0 · pre_measure(read 워밍업) · load_k6_args(read 회차) 모두 read_k6_args 호출"
else
  fail 17 "워밍업과 회차가 같은 스크립트 · 설정을 쓴다" \
    "$RUN_SH 주석 아닌 줄에 'STAGGER' · 'CONN_ERROR_SLEEP' 0 · pre_measure · load_k6_args 본문이 모두 read_k6_args 를 부른다" \
    "$(join_bad "${BAD17[@]}")"
fi

# ──────────────────────────────────────────────
# README 공용
# ──────────────────────────────────────────────
SEC2="$(section 2 | tr -d '\r')"
SUB13="$(subsection 1-3)"

# ──────────────────────────────────────────────
# 행 #18: README §2 에 기준선 행이 있다
# ──────────────────────────────────────────────
ROW18="$(printf '%s\n' "$SEC2" | grep -E '^\|' | grep -F 'FIX-READ-CONNBURST' || true)"
N18="$(count_lines "$ROW18")"
BAD18=()
if [ "$N18" != "1" ]; then
  BAD18+=("FIX-READ-CONNBURST 가 든 표 행 ${N18}개 (기대 1)")
else
  T18="$(printf '%s' "$ROW18" | tr -d '`' | nocomma)"
  printf '%s' "$T18" | grep -qF 'read' || BAD18+=("'read' 없음")
  printf '%s' "$T18" | grep -qF '시차' || BAD18+=("'시차' 없음")
  has_num "$T18" 10 || BAD18+=("숫자 10 없음")
  has_num "$T18" 100 || BAD18+=("숫자 100 없음")
  printf '%s' "$T18" | grep -qE '(^|[^0-9])4초' || BAD18+=("'4초' 없음")
  printf '%s' "$T18" | grep -qF '연결' || BAD18+=("'연결' 없음")
  for w in FIX-MIXED-READRATE FIX-MIXED-CALIB PREP-5; do
    if printf '%s' "$ROW18" | grep -qF "$w"; then BAD18+=("'$w' 가 있음"); fi
  done
fi
if [ "${#BAD18[@]}" = "0" ]; then
  pass 18 "§2 FIX-READ-CONNBURST 행 1개 — read · 시차 · 10 · 100 · 4초 · 연결 (FIX-MIXED-READRATE · FIX-MIXED-CALIB · PREP-5 없음)"
else
  fail 18 "README §2 에 기준선 행이 있다" \
    "'## 2.' 표에 FIX-READ-CONNBURST 가 든 행 정확히 1개 · 'read' · '시차' · 숫자 10 · 100 · '4초' · '연결' · 'FIX-MIXED-READRATE' · 'FIX-MIXED-CALIB' · 'PREP-5' 없음" \
    "$(join_bad "${BAD18[@]}")"
fi

# ──────────────────────────────────────────────
# 행 #19: §2 기존 행이 그대로다 (새 행을 뺀 표 행 = START_COMMIT 의 표 행)
#   (E7-CODE 기존테스트변경 #66 — 비교 대상 표는 현재 README 가 아니라 END_COMMIT:perf/README.md 의 '## 2.' 표.
#    뜻 = "FIX-READ-CONNBURST 가 §2 기존 행을 바꾸지 않았다" — 이후 이슈가 §2 에 행을 더해도 깨지지 않는다)
# ──────────────────────────────────────────────
OLD19="$(cd "$ROOT_DIR" && git show "$START_COMMIT:perf/README.md" 2>/dev/null | tr -d '\r' \
  | awk 'index($0, "## 2.") == 1 { inside = 1; next } /^## / { inside = 0 } inside' | grep -E '^\|' || true)"
END_SEC2_19="$(cd "$ROOT_DIR" && git show "$END_COMMIT:perf/README.md" 2>/dev/null | tr -d '\r' \
  | awk 'index($0, "## 2.") == 1 { inside = 1; next } /^## / { inside = 0 } inside' || true)"
NEW19="$(printf '%s\n' "$END_SEC2_19" | grep -E '^\|' | grep -vF 'FIX-READ-CONNBURST' || true)"
if [ -n "$OLD19" ] && [ "$OLD19" = "$NEW19" ]; then
  pass 19 "$END_COMMIT 의 §2 표 행(FIX-READ-CONNBURST 행 제외) $(count_lines "$NEW19")줄 = $START_COMMIT 의 표 행"
else
  fail 19 "§2 기존 행이 그대로다" \
    "$END_COMMIT:perf/README.md '## 2.' 표 행 중 FIX-READ-CONNBURST 행을 뺀 줄이 $START_COMMIT:perf/README.md 의 '## 2.' 표 행과 같은 텍스트" \
    "START $(count_lines "$OLD19")줄 · 현재 $(count_lines "$NEW19")줄 · 다른 줄: $(diff <(printf '%s\n' "$OLD19") <(printf '%s\n' "$NEW19") | grep -E '^[<>]' | head -2 | cut -c1-120 | paste -sd'/' - || true)"
fi

# ──────────────────────────────────────────────
# 행 #20: README §1-3 에 env 와 요약 키가 문서화된다
# ──────────────────────────────────────────────
BAD20=()
if [ -z "$SUB13" ]; then
  BAD20+=("'### 1-3.' 절 없음")
else
  # line_with <이름> <수> — §1-3 에서 <이름> 과 숫자 토큰 <수> 가 함께 든 줄이 있으면 0 (백틱 · 천 단위 쉼표는 지우고 본다)
  line_with() {
    local l
    while IFS= read -r l; do
      has_num "$(printf '%s' "$l" | tr -d '`' | nocomma)" "$2" && return 0
    done < <(printf '%s\n' "$SUB13" | grep -F "$1" || true)
    return 1
  }
  line_with STAGGER_MS 10 || BAD20+=("\`STAGGER_MS\` 와 10 이 함께 든 줄 없음")
  line_with CONN_ERROR_SLEEP_MS 100 || BAD20+=("\`CONN_ERROR_SLEEP_MS\` 와 100 이 함께 든 줄 없음")
  ROW20="$(printf '%s\n' "$SUB13" | awk -F'|' '/^\|/ && index($2, "`run<n>/k6_summary.json`") { print; exit }')"
  if [ -z "$ROW20" ]; then
    BAD20+=("첫 칸이 \`run<n>/k6_summary.json\` 인 표 행 없음")
  else
    for w in stagger_ms conn_error_sleep_ms conn_failed; do
      printf '%s' "$ROW20" | grep -qF -- "$w" || BAD20+=("k6_summary.json 행에 '$w' 없음")
    done
  fi
fi
if [ "${#BAD20[@]}" = "0" ]; then
  pass 20 "§1-3 — \`STAGGER_MS\` + 10 줄 · \`CONN_ERROR_SLEEP_MS\` + 100 줄 · k6_summary.json 행에 stagger_ms · conn_error_sleep_ms · conn_failed"
else
  fail 20 "README §1-3 에 env 와 요약 키가 문서화된다" \
    "'### 1-3.' 절에 \`STAGGER_MS\` 와 10 이 든 줄 · \`CONN_ERROR_SLEEP_MS\` 와 100 이 든 줄 · 첫 칸 \`run<n>/k6_summary.json\` 표 행에 'stagger_ms' · 'conn_error_sleep_ms' · 'conn_failed'" \
    "$(join_bad "${BAD20[@]}")"
fi

# ──────────────────────────────────────────────
# 행 #31: 잘못된 env 값은 초기화를 거부한다
# ──────────────────────────────────────────────
BAD31=()
OK31=()
i31=0
for pair in STAGGER_MS=abc STAGGER_MS=-1 STAGGER_MS=1.5 CONN_ERROR_SLEEP_MS=abc CONN_ERROR_SLEEP_MS=-1; do
  i31=$((i31 + 1))
  envname="${pair%%=*}"
  inspect_raw "i31_$i31" -e "$pair"
  rc31="$(rc_of "i31_$i31")"
  named31=0
  tr -d '\r' <"$WORK_DIR/i31_$i31.out" | grep -qF "$envname" && named31=1
  if [ "$rc31" != "0" ] && [ "$named31" = "1" ]; then
    OK31+=("$pair exit=$rc31")
  else
    BAD31+=("$pair → exit=$rc31 · 출력에 '$envname' $([ "$named31" = "1" ] && echo 있음 || echo 없음) ($(out_tail "i31_$i31" | cut -c1-100))")
  fi
done
if [ "${#BAD31[@]}" = "0" ]; then
  pass 31 "k6 inspect 거부 — $(join_bad "${OK31[@]}") · 출력에 env 이름"
else
  fail 31 "잘못된 env 값은 초기화를 거부한다" \
    "k6 inspect -e STAGGER_MS=abc / -1 / 1.5 · -e CONN_ERROR_SLEEP_MS=abc / -1 → 다섯 경우 모두 exit ≠ 0 · 출력에 그 env 이름" \
    "$(join_bad "${BAD31[@]}")"
fi

# ──────────────────────────────────────────────
# 행 #32: 0 · 양의 정수 env 값은 받는다
# ──────────────────────────────────────────────
BAD32=()
for pair in STAGGER_MS=0 STAGGER_MS=25 CONN_ERROR_SLEEP_MS=0 CONN_ERROR_SLEEP_MS=250; do
  o32="$(k6_scenario -e "$pair")"
  [ "$(printf '%s' "$o32" | cut -d'|' -f1-3)" = "1|constant-vus|400" ] || BAD32+=("$pair → $o32")
done
if [ "${#BAD32[@]}" = "0" ]; then
  pass 32 "k6 inspect -e STAGGER_MS=0 / 25 · CONN_ERROR_SLEEP_MS=0 / 250 — 모두 exit 0 · constant-vus 400"
else
  fail 32 "0 · 양의 정수 env 값은 받는다" \
    "k6 inspect -e STAGGER_MS=0 / 25 · -e CONN_ERROR_SLEEP_MS=0 / 250 → 네 경우 모두 exit 0 · 시나리오 1개 constant-vus · 400" \
    "(시나리오 수|executor|vus|duration) $(join_bad "${BAD32[@]}")"
fi

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "FIX-READ-CONNBURST static: 전 행 통과 (#1–#20, #31, #32)"
  exit 0
fi
echo "FIX-READ-CONNBURST static: 실패 행 ${FAILED_ROWS[*]}"
exit 1
