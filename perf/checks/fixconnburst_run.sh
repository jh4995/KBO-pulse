#!/usr/bin/env bash
# ──────────────────────────────────────────────
# FIX-READ-CONNBURST 인수 검사 — 400 VU read smoke 세 회차 유효 · 요약의 연결 실패 수 · 시차를 끈 대조 실행
#   (명세표 행 #21–#23, 위치 FCR — 컨테이너와 kbo_db 를 바꾼다)
#
# 사용법:  bash perf/checks/fixconnburst_run.sh
# 전제:    perf/.experiment.lock 이 없다. docker 데몬이 응답한다. 저장소 루트에 .env 가 있다.
#          curl · git · k6 · node · timeout 이 있다 (node 는 JSON 판정용).
#          override 구성(bash perf/scripts/compose.sh up …)으로 postgres · app-1 · app-2 · nginx · redis 가 실행 중이다.
#          kbo_db 가 있고 TEMPLATE_DB 가 템플릿(datistemplate)으로 있다. perf/bases/E0.list 가 있다.
#          이 검사의 실험 ID(_fixconn_on · _fixconn_off)의 출력 경로(perf/results/<ID> · perf/results/_smoke/<ID>)와
#          자기 적용물(perf/pg/<ID>.conf · perf/sql/experiments/<ID>.sql)이 없다.
# 환경변수 (기본값):
#   PG_USER=kbo_user                컨테이너 안 psql 사용자
#   APP_URL=http://localhost        nginx 주소
#   APP_WAIT=60                     앱이 /check/db 200 을 낼 때까지 기다리는 최대 시간(초)
#   TEMPLATE_DB=kbo_perf_template   리셋 원본 템플릿 DB
#   RUN_TIMEOUT=900                 smoke 실행 1회의 상한(초) — 넘으면 TERM (400 VU · 워밍업 30s · 회차 30s × 3 은 약 4–5분)
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 행:   smoke ON   #21 400 VU smoke 세 회차가 모두 유효하다 (완료 기준 1) · #22 smoke 요약에 연결 실패 수가 있다 (완료 기준 1)
#       smoke OFF  #23 시차를 끄면 연결 거부가 재현된다 (완료 기준 2, 대조)
#       (#1–#20 · #31 · #32 는 perf/checks/fixconnburst_static.sh 다 — 이 파일에 없다)
#
# smoke ON  = SMOKE_VUS=400 SMOKE_DURATION=30s SMOKE_WARMUP=30s `_fixconn_on --base E0 --smoke` (STAGGER_MS · CONN_ERROR_SLEEP_MS 없음 = ranking.js 기본값)
# smoke OFF = smoke ON 과 같은 조건 + STAGGER_MS=0 `_fixconn_off --base E0 --smoke`
#   k6 는 시스템 env 를 __ENV 로 읽는다 — run_experiment.sh 를 바꾸지 않고 호출 환경의 STAGGER_MS 가 워밍업 · 회차 ranking.js 에 닿는다.
#
# ── 재현 환경 (#23 — 게이트 1 결정 2) ──
#   #23 은 k6 가 Windows 호스트에서 Docker Desktop 포트 포워딩(127.0.0.1:80 → nginx)을 거쳐 부하를 보낼 때의 연결 거부(SYN burst —
#   E0 보고 §6: 400 VU 동시 시작에서 `connectex: … actively refused` 127–165건)를 대조로 재현하는 행이다.
#   이 포워딩 경로가 없는 Linux 호스트(클라우드)에서는 시차를 꺼도 거부가 생기지 않을 수 있다 — 그때 #23 실패는 이 이슈의 결함이 아니라
#   재현 환경 밖이라는 뜻이다 (오케 결정 5: 클라우드에서도 스크립트 · 시차는 그대로 쓴다).
#
# ── ranking.js 계약 (fixconnburst_static.sh 헤더와 같다) ──
#   요약 JSON 최상위 숫자 stagger_ms · conn_error_sleep_ms (실효값), 블록 conn_failed.count (status 0 건수 — 0 이면 0).
#   run_experiment.sh 의 회차 요약 = perf/results/_smoke/<ID>/<스탬프>/run<n>/k6_summary.json, manifest runs[].ranking_failed_rate · valid.
#
# 판정 기준 (계획 §6):
#   #21 smoke ON exit 0 · manifest status completed · runs 3개 · 회차마다 ranking_failed_rate 숫자 ≤ 0.01 · valid true
#   #22 smoke ON run1~3 k6_summary.json 마다 conn_failed.count 숫자(0 이상 정수) · stagger_ms 10 · conn_error_sleep_ms 100
#   #23 smoke OFF exit 0 · 판정 가능 조건 — 회차 요약마다 conn_failed.count 숫자 · stagger_ms 0 (env 반영 확인) · 세 회차 conn_failed.count 합 > 0
#
# 주의: 컨테이너와 kbo_db 를 실제로 바꾼다 (리셋 · postgres · app 재생성). 순서: ① 전제 ② 시작 상태 · 정리 무장 ③ smoke ON ④ smoke OFF ⑤ 판정
#       run_experiment.sh 는 저장소 루트에서 `timeout` 으로 감싸 부르고, PG_CONF · 자원 제한 6개 · REDIS_ENABLED · VUS · DURATION · WARMUP ·
#       URL · SMOKE* · SUMMARY_PATH · mixed k6 env · K6_VERSION_PIN · STAGGER_MS · CONN_ERROR_SLEEP_MS 를 지운 뒤 행이 정한 값만 넣는다
#       (STAGGER_MS · CONN_ERROR_SLEEP_MS 는 이 검사만 지운다 — 게이트 1 결정 4, 기존 run 검사의 RUN_CLEAR 는 그대로).
#       판정 가능 조건 — 행은 그 실행이 exit 0 이고 _smoke/<ID>/ 아래 폴더가 정확히 1개 · manifest.json 이 있을 때만 통과할 수 있다
#         (출처: fixreadrate_run.sh smoke_dir). 아니면 "판정 불가"로 실패한다.
#       trap 정리: _smoke/_fixconn_* 출력. 맨 끝(모든 판정 뒤)에 환경 복구 — PG_CONF=base 로 postgres 재생성 → .env 값으로 app-1 · app-2
#         재생성 → nginx 재시작 → 두 앱 확인 (출처: fixreadrate_run.sh restore_env). lock 이 있으면 건너뛴다. 실패해도 판정 · exit 코드는 바꾸지 않는다.
#       회차별 ranking_failed_rate · valid · conn_failed.count · http_reqs 는 판정 전에 stdout 에 남긴다 (출력은 trap 이 지운다).
#
# RED 기록 (구현 전 — ranking.js 에 시차 · 연결 오류 대기 · conn_failed 없음, 메인 세션 실행 · exit 1 "실패 행 21 22 23"):
#       #21 — smoke ON 세 회차 ranking_failed_rate 0.428 · 0.438 · 0.383, valid false (E0 보고 §6 증상 재현).
#       #22 — 요약에 conn_failed.count · stagger_ms · conn_error_sleep_ms 없음.
#       #23 — 판정 불가 (요약 conn_failed.count · stagger_ms 없음). smoke OFF 세 회차 실패율 0.289 · 0.224 · 0.224.
#       계획 §6 은 #23 을 "구조적 통과"로 예상했으나 #23 의 기대가 conn_failed.count 합이라 요약 키가 생기기 전에는 판정할 수 없다.
#       같은 코드에서 ON(먼저) 38–44% · OFF(나중) 22–29% — 거부 건수가 실행 순서 · 상태에 따라 크게 흔들린다.
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../scripts/lib.sh
source "$ROOT_DIR/perf/scripts/lib.sh"

RUN_TIMEOUT="${RUN_TIMEOUT:-900}"

RUN_SH="perf/scripts/run_experiment.sh"

ON_ID="_fixconn_on"
OFF_ID="_fixconn_off"
ALL_IDS=("$ON_ID" "$OFF_ID")
SMOKE_ROOT="perf/results/_smoke"

# 완료 기준 1 · 2 의 smoke 조건 (이슈 원문 그대로)
SMOKE_ENV=(SMOKE_VUS=400 SMOKE_DURATION=30s SMOKE_WARMUP=30s)
# 계획 §6 판정 한계 · 기대값
MAX_FAIL=0.01
WANT_STAGGER=10
WANT_CONN_SLEEP=100

# lib.sh MIXED_ENV 의 사본 + 랭킹 env (fixreadrate_run.sh 와 같다)
MIXED_ENV_ALL=(VOTE_RATE RANKING_VUS RANKING_RATE RANKING_PRE_VUS RANKING_MAX_VUS RANKING_ONLY PROBE_INTERVAL POLL_INTERVAL PROBE_TIMEOUT
               PROBE_PLAYER LOAD_USER_START LOAD_USER_END PROBE_USER_START PROBE_USER_END FAULT_VOTE_PLAYER FAULT_POLL_URL VOTE_PRE_VUS VOTE_MAX_VUS)
# run_experiment 호출 전에 지우는 환경변수 (CLEAR_VARS + 측정 파라미터 + mixed k6 env + 버전 핀 + 이 이슈의 ranking.js env 2개)
RUN_CLEAR=("${CLEAR_VARS[@]}" REDIS_ENABLED VUS DURATION WARMUP URL SMOKE SMOKE_VUS SMOKE_DURATION SMOKE_WARMUP SUMMARY_PATH
           "${MIXED_ENV_ALL[@]}" K6_VERSION_PIN STAGGER_MS CONN_ERROR_SLEEP_MS)

# ──────────────────────────────────────────────
# 정리 (trap)
# ──────────────────────────────────────────────
WORK_DIR="$(mktemp -d)"
OUT_ARMED=0
ENV_RESTORE_ARMED=0

# restore_env — 측정 상태로 남은 컨테이너를 기본 구성으로 되돌린다 (출처: perf/checks/fixreadrate_run.sh, 판정 없음 · 실패는 경고하고 1)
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
# 공용 함수 (출처: perf/checks/fixreadrate_run.sh)
# ──────────────────────────────────────────────

# native_path <경로> — Windows(Git Bash)면 cygpath -m 으로 바꾼다 (node 는 네이티브 프로그램). Linux 는 그대로
native_path() {
  if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi
}

# UNSET_ARGS — RUN_CLEAR 를 지우는 env 인자 (-u 이름 …)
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

# ──────────────────────────────────────────────
# 판정기 (node) — manifest · 회차 k6 요약을 읽어 "ok<TAB>요약" 또는 "ng<TAB>실제" 를 출력한다
# ──────────────────────────────────────────────
cat >"$WORK_DIR/judge.js" <<'JS'
const fs = require("fs");
const path = require("path");

const out = (ok, msg) =>
  process.stdout.write((ok ? "ok" : "ng") + "\t" + String(msg).replace(/[\t\r\n]+/g, " ").slice(0, 1200));
const readJSON = (p) => JSON.parse(fs.readFileSync(p, "utf8"));
const num = (x) => (typeof x === "number" ? x : typeof x === "string" && x.trim() !== "" ? Number(x) : NaN);
const isNum = (x) => typeof x === "number" && Number.isFinite(x);
const J = JSON.stringify;
const RUNS = ["run1", "run2", "run3"];
const sumOf = (dir, i) => { try { return readJSON(path.join(dir, RUNS[i], "k6_summary.json")); } catch (e) { return null; } };
const cfOf = (s) => (s && s.conn_failed && typeof s.conn_failed === "object" ? s.conn_failed.count : undefined);

const H = {
  // runs <폴더> — 회차별 진단 줄 (판정 없음)
  runs(dir) {
    const m = readJSON(path.join(dir, "manifest.json"));
    const runs = Array.isArray(m.runs) ? m.runs : [];
    const lines = ["status=" + J(m.status) + " · runs " + runs.length + "개"];
    for (let i = 0; i < 3; i++) {
      const r = runs[i] || {}, s = sumOf(dir, i);
      lines.push(RUNS[i] + " ranking_failed_rate=" + J(r.ranking_failed_rate) + " valid=" + J(r.valid) + " k6_exit=" + J(r.k6_exit) +
        " · 요약 " + (s ? "conn_failed.count=" + J(cfOf(s)) + " stagger_ms=" + J(s.stagger_ms) + " conn_error_sleep_ms=" + J(s.conn_error_sleep_ms) +
        " http_reqs=" + J(s.http_reqs && s.http_reqs.count) + " ranking_failed.passes=" + J(s.ranking_failed && s.ranking_failed.passes) : "없음"));
    }
    process.stdout.write(lines.join("\n") + "\n");
  },
  // r21 <폴더> <최대 실패율> — #21
  r21(dir, maxFail) {
    const m = readJSON(path.join(dir, "manifest.json"));
    const runs = Array.isArray(m.runs) ? m.runs : null;
    const bad = [], note = [];
    if (m.status !== "completed") bad.push("manifest status=" + J(m.status) + " (기대 completed)");
    if (!runs || runs.length !== 3) bad.push("runs " + (runs ? runs.length + "개" : "배열 아님") + " (기대 3)");
    (runs || []).forEach((r, i) => {
      const fr = num(r.ranking_failed_rate);
      if (!(Number.isFinite(fr) && fr <= Number(maxFail))) bad.push(RUNS[i] + " ranking_failed_rate=" + J(r.ranking_failed_rate) + " (기대 ≤ " + maxFail + ")");
      if (r.valid !== true) bad.push(RUNS[i] + " valid=" + J(r.valid) + " (기대 true)");
      note.push(RUNS[i] + " 실패율 " + J(r.ranking_failed_rate) + " · valid " + J(r.valid));
    });
    bad.length ? out(false, bad.join(", ") + " | " + note.join(" / ")) : out(true, "status completed · " + note.join(" / "));
  },
  // r22 <폴더> <stagger 기대> <대기 기대> — #22
  r22(dir, wantStagger, wantSleep) {
    const bad = [], note = [];
    for (let i = 0; i < 3; i++) {
      const s = sumOf(dir, i);
      if (!s) { bad.push(RUNS[i] + "/k6_summary.json 없음 · 읽기 실패"); continue; }
      const cf = cfOf(s);
      if (!(isNum(cf) && Number.isInteger(cf) && cf >= 0)) bad.push(RUNS[i] + " conn_failed.count=" + J(cf) + " (기대 0 이상 정수)");
      if (s.stagger_ms !== Number(wantStagger)) bad.push(RUNS[i] + " stagger_ms=" + J(s.stagger_ms) + " (기대 " + wantStagger + ")");
      if (s.conn_error_sleep_ms !== Number(wantSleep)) bad.push(RUNS[i] + " conn_error_sleep_ms=" + J(s.conn_error_sleep_ms) + " (기대 " + wantSleep + ")");
      note.push(RUNS[i] + " conn_failed.count " + J(cf));
    }
    bad.length ? out(false, bad.join(", ")) : out(true, note.join(" · ") + " · stagger_ms " + wantStagger + " · conn_error_sleep_ms " + wantSleep);
  },
  // r23 <폴더> — #23 (판정 가능 조건: 회차 요약마다 conn_failed.count 숫자 · stagger_ms 0)
  r23(dir) {
    const pre = [], counts = [];
    for (let i = 0; i < 3; i++) {
      const s = sumOf(dir, i);
      if (!s) { pre.push(RUNS[i] + "/k6_summary.json 없음 · 읽기 실패"); continue; }
      const cf = cfOf(s);
      if (!isNum(cf)) pre.push(RUNS[i] + " conn_failed.count=" + J(cf));
      if (s.stagger_ms !== 0) pre.push(RUNS[i] + " stagger_ms=" + J(s.stagger_ms) + " (기대 0 — env 반영 확인)");
      counts.push(cf);
    }
    if (pre.length) return out(false, "판정 불가 — " + pre.join(", "));
    const total = counts.reduce((a, b) => a + b, 0);
    total > 0 ? out(true, "세 회차 conn_failed.count " + J(counts) + " 합 " + total + " > 0 (stagger_ms 0)")
              : out(false, "세 회차 conn_failed.count " + J(counts) + " 합 0 (기대 > 0 — 재현 환경: Windows → Docker Desktop)");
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

# ──────────────────────────────────────────────
# ② 시작 상태 · 정리 무장
# ──────────────────────────────────────────────
HEAD0="$(git -C "$ROOT_DIR" rev-parse HEAD | tr -d '\r')"
OUT_ARMED=1          # 전제에서 출력 경로가 없음을 확인했다 — 이후 생기면 trap 이 지운다
ENV_RESTORE_ARMED=1  # 여기부터 컨테이너를 바꿀 수 있다 — trap 이 끝에서 기본 구성으로 되돌린다
echo "[준비] 검사 시작 $(date -u +%Y-%m-%dT%H:%M:%SZ) · HEAD=$HEAD0 · k6 $(k6 version 2>&1 | head -n 1 | tr -d '\r') · $(uname -s)"
echo "[준비] smoke 조건 ${SMOKE_ENV[*]} · 지우는 env STAGGER_MS · CONN_ERROR_SLEEP_MS (그 밖 ${#RUN_CLEAR[@]}개 목록)"

# ──────────────────────────────────────────────
# ③ smoke ON — ranking.js 기본 시차 · 대기 (#21 · #22)
# ──────────────────────────────────────────────
echo "[실행] smoke ON ($ON_ID --base E0 --smoke · ${SMOKE_ENV[*]}) — 약 4–5분"
run_exp on "$RUN_TIMEOUT" "${SMOKE_ENV[@]}" -- "$ON_ID" --base E0 --smoke
ON="$(smoke_dir on "$ON_ID")"
ON_NOTE="$(smoke_note on "$ON_ID")"
echo "[실행] smoke ON $(script_note on | cut -c1-160) · 대상=${ON:-없음}"
[ -z "$ON" ] || jsj runs "$ON" | sed 's/^/[ON]   /'

# ──────────────────────────────────────────────
# ④ smoke OFF — 같은 조건 + STAGGER_MS=0 (#23)
# ──────────────────────────────────────────────
echo "[실행] smoke OFF ($OFF_ID --base E0 --smoke · ${SMOKE_ENV[*]} STAGGER_MS=0) — 약 4–5분"
run_exp off "$RUN_TIMEOUT" "${SMOKE_ENV[@]}" STAGGER_MS=0 -- "$OFF_ID" --base E0 --smoke
OFF="$(smoke_dir off "$OFF_ID")"
OFF_NOTE="$(smoke_note off "$OFF_ID")"
echo "[실행] smoke OFF $(script_note off | cut -c1-160) · 대상=${OFF:-없음}"
[ -z "$OFF" ] || jsj runs "$OFF" | sed 's/^/[OFF]  /'
echo

# ──────────────────────────────────────────────
# 행 #21: 400 VU smoke 세 회차가 모두 유효하다 (완료 기준 1)
# ──────────────────────────────────────────────
dir_row 21 "400 VU smoke 세 회차가 모두 유효하다" \
  "smoke ON(${SMOKE_ENV[*]} · STAGGER_MS · CONN_ERROR_SLEEP_MS 없음) exit 0 · manifest status completed · runs 3개 · 회차마다 ranking_failed_rate ≤ $MAX_FAIL · valid true" \
  "$ON" "$ON_NOTE" r21 "$ON" "$MAX_FAIL"

# ──────────────────────────────────────────────
# 행 #22: smoke 요약에 연결 실패 수가 있다 (완료 기준 1)
# ──────────────────────────────────────────────
dir_row 22 "smoke 요약에 연결 실패 수가 있다" \
  "smoke ON run1~3 k6_summary.json 마다 conn_failed.count 숫자(0 이상 정수) · stagger_ms $WANT_STAGGER · conn_error_sleep_ms $WANT_CONN_SLEEP" \
  "$ON" "$ON_NOTE" r22 "$ON" "$WANT_STAGGER" "$WANT_CONN_SLEEP"

# ──────────────────────────────────────────────
# 행 #23: 시차를 끄면 연결 거부가 재현된다 (완료 기준 2, 대조 — 재현 환경: Windows → Docker Desktop)
# ──────────────────────────────────────────────
dir_row 23 "시차를 끄면 연결 거부가 재현된다" \
  "smoke OFF(smoke ON 조건 + STAGGER_MS=0) exit 0 · 회차 요약마다 conn_failed.count 숫자 · stagger_ms 0(판정 가능 조건) · 세 회차 conn_failed.count 합 > 0 (재현 환경: Windows → Docker Desktop)" \
  "$OFF" "$OFF_NOTE" r23 "$OFF"

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "FIX-READ-CONNBURST run: 전 행 통과 (#21–#23)"
  exit 0
fi
echo "FIX-READ-CONNBURST run: 실패 행 ${FAILED_ROWS[*]}"
exit 1
