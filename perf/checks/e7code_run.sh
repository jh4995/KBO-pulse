#!/usr/bin/env bash
# ──────────────────────────────────────────────
# E7-CODE 인수 검사 — E7a · E7b smoke(read · mixed)의 적용 목록 · 앱 env 실효값 · REFRESH 로그 · 실행 계획 · 동등성,
#   기준선 smoke 의 live 불변 (명세표 행 #52–#59, 위치 ER — 컨테이너와 kbo_db 를 바꾼다)
#
# 사용법:  bash perf/checks/e7code_run.sh
# 전제:    perf/.experiment.lock 이 없다. docker 데몬이 응답한다. 저장소 루트에 .env 가 있다.
#          curl · git · k6 · node · timeout · sha256sum 이 있다 (node 는 JSON 판정용).
#          override 구성(bash perf/scripts/compose.sh up …)으로 postgres · app-1 · app-2 · nginx · redis 가 실행 중이다.
#          kbo_db 가 있고 TEMPLATE_DB 가 템플릿(datistemplate)으로 있다. perf/bases/E0.list 가 있다.
# 환경변수 (기본값):
#   PG_USER=kbo_user                컨테이너 안 psql 사용자
#   APP_URL=http://localhost        nginx 주소
#   APP_WAIT=60                     앱이 /check/db 200 을 낼 때까지 기다리는 최대 시간(초)
#   TEMPLATE_DB=kbo_perf_template   리셋 원본 템플릿 DB
#   RUN_TIMEOUT=1200                smoke 실행 1회의 상한(초) — 넘으면 TERM (read 약 1.5–2분, mixed 는 회차마다 리셋해 약 4–6분)
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 실행 (계획 §8 smoke 다섯 회 — 이 순서):
#   A  bash perf/scripts/run_experiment.sh E7a --base E4 --smoke                → #52 · #53
#   B  bash perf/scripts/run_experiment.sh E7a --base E4 --test mixed --smoke   → #54, 바로 뒤 #57 (앱 mv 그대로, 주기 + 2초 대기)
#   C  bash perf/scripts/run_experiment.sh E7b --base E4 --smoke                → #55
#   D  bash perf/scripts/run_experiment.sh E7b --base E4 --test mixed --smoke   → #56 (바로 뒤 kbo_db 조회)
#   E  RANKING_SOURCE=mv RANKING_REFRESH_MS=1 bash perf/scripts/run_experiment.sh E4 --base E0 --smoke → #58 · #59
#   E 만 호출 셸에 RANKING_SOURCE · RANKING_REFRESH_MS 를 넣는다 (run_experiment 가 호출 셸 값을 쓰지 않는지 — 계획 R9).
#
# 판정 기준 (계획 §6):
#   #52 A exit 0 · manifest status completed · runs 3개 모두 valid · applies = [E4.sql|sql|base, E7a.sql|sql|id, env/E7a.env|env|id]
#       (순서 · sha256 = 파일) · app_env.RANKING_SOURCE = "mv" · app_env.RANKING_REFRESH_MS = E7a.env 값 ·
#       실행 직후 두 컨테이너(kbo-app-1 · kbo-app-2) Config.Env 의 RANKING_SOURCE · RANKING_REFRESH_MS 가 같고 그 값
#   #53 A 의 run1~3/refresh_log.txt 가 모두 있다 · 세 파일 합 `result=refreshed` 1줄 이상 · 비어 있지 않은 줄은 모두 'app-1 ' · 'app-2 ' 로 시작 ·
#       explain.txt 에 'ranking_mv' 있고 'on votes' 없음
#   #54 B exit 0 · completed · runs 3개 모두 valid · app_env.RANKING_SOURCE = "mv" · run1~3 k6_summary.json reflect_lag.reflected 합 ≥ 1
#   #55 C exit 0 · completed · runs 3개 모두 valid · applies = [E4.sql|sql|base, E7b.sql|sql|id, env/E7b.env|env|id] (sha256 = 파일) ·
#       app_env.RANKING_SOURCE = "agg" · explain.txt 에 'ranking_agg' 있고 'on votes' 없음 · run1~3/refresh_log.txt 없음
#   #56 D exit 0 · completed · runs 3개 모두 valid · 회차마다 reflect_lag.first_poll = reflected (판정 가능 조건 reflected ≥ 1) ·
#       D 직후 kbo_db: ranking_agg(game_id, player_id, vote_count) 와 votes GROUP BY EXCEPT 양방향 0행
#   #57 B 직후(판정 가능 조건 — B 의 폴더가 있다) E7a.env 의 주기 + 2초 쉰 뒤 kbo_db: ranking_mv(game_id, player_id, vote_count) 와
#       votes GROUP BY EXCEPT 양방향 0행
#   #58 E exit 0 · completed · app_env.RANKING_SOURCE = "live" · applies 에 kind env 없음
#   #59 E 직후: 두 앱의 docker logs(컨테이너 StartedAt 이후)에 '[ranking-refresh]' 0줄 · pg_stat_activity 의
#       application_name = kbo_ranking_refresh 세션 0 (모든 DB) · run1~3/refresh_log.txt 없음
#
# 가정 (계획 §5 에 이름이 없어 이 검사가 정한다 — GREEN 이 따른다): MV ranking_mv 의 표 수 열 이름은 vote_count (ranking_agg 와 같다).
#       manifest 최상위 app_env = {"RANKING_SOURCE": …, "RANKING_REFRESH_MS": …} (값은 문자열, 없으면 "" 또는 null — #52 는 문자열 비교).
#
# 주의: 컨테이너와 kbo_db 를 실제로 바꾼다 (리셋 · postgres · app 재생성). 순서: ① 전제 ② 시작 상태 · 정리 무장 ③ A ④ B → #57 조회
#       ⑤ C ⑥ D → #56 조회 ⑦ E → #59 조회 ⑧ 판정.
#       결과 폴더는 지우지 않는다 — smoke 출력(perf/results/_smoke/<ID>/, gitignore)은 D6 근거(explain.txt · MV 크기)로 남긴다.
#       그 실행이 만든 폴더 = 실행 전후 _smoke/<ID>/ 하위 폴더 차이가 정확히 1개일 때 그 폴더 (아니면 판정 불가).
#       run_experiment.sh 는 저장소 루트에서 `timeout` 으로 감싸 부르고, PG_CONF · 자원 제한 6개 · REDIS_ENABLED · VUS · DURATION · WARMUP ·
#       URL · SMOKE* · SUMMARY_PATH · mixed k6 env · K6_VERSION_PIN · STAGGER_MS · CONN_ERROR_SLEEP_MS · RANKING_SOURCE · RANKING_REFRESH_MS 를
#       지운 뒤 행이 정한 값만 넣는다.
#       판정 가능 조건 — 행은 그 실행이 exit 0 이고 새 폴더가 정확히 1개 · manifest.json 이 있을 때만 통과할 수 있다.
#       trap 정리: 맨 끝(모든 판정 뒤)에 환경 복구 — PG_CONF=base 로 postgres 재생성 → .env 값(RANKING_* 없음 = live)으로 app-1 · app-2
#         재생성 → nginx 재시작 → 두 앱 확인 (출처: fixconnburst_run.sh restore_env). lock 이 있으면 건너뛴다. 실패해도 판정 · exit 코드는 바꾸지 않는다.
#
# RED 기록: RED 단계에서는 실행하지 않았다 (smoke 다섯 회 — 메인 세션이 GREEN 뒤 실행한다). bash -n 문법 확인만 했다.
#       구현 전이면 E4.list 가 없어 A–D 가 시작 전 거부(exit 1)로 판정 불가, E 는 완료되지만 manifest 에 app_env 가 없어 #58 이 실패하고
#       #59 는 스케줄러가 없어 구조적으로 통과할 것으로 예상한다 (금지 가드).
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../scripts/lib.sh
source "$ROOT_DIR/perf/scripts/lib.sh"

RUN_TIMEOUT="${RUN_TIMEOUT:-1200}"

RUN_SH="perf/scripts/run_experiment.sh"
SMOKE_ROOT="perf/results/_smoke"
E4_SQL="perf/sql/experiments/E4.sql"
E7A_SQL="perf/sql/experiments/E7a.sql"
E7B_SQL="perf/sql/experiments/E7b.sql"
E7A_ENV="perf/env/E7a.env"
E7B_ENV="perf/env/E7b.env"
REFRESH_APP_NAME="kbo_ranking_refresh"
REFRESH_LOG_MARK="[ranking-refresh]"
# #57 — 주기 뒤 더 기다리는 시간(ms) · E7a.env 주기를 못 읽었을 때의 대기(ms)
REFRESH_SLACK_MS=2000
REFRESH_FALLBACK_MS=5000

# lib.sh MIXED_ENV 의 사본 + 랭킹 env (fixconnburst_run.sh 와 같다)
MIXED_ENV_ALL=(VOTE_RATE RANKING_VUS RANKING_RATE RANKING_PRE_VUS RANKING_MAX_VUS RANKING_ONLY PROBE_INTERVAL POLL_INTERVAL PROBE_TIMEOUT
               PROBE_PLAYER LOAD_USER_START LOAD_USER_END PROBE_USER_START PROBE_USER_END FAULT_VOTE_PLAYER FAULT_POLL_URL VOTE_PRE_VUS VOTE_MAX_VUS)
# run_experiment 호출 전에 지우는 환경변수 (CLEAR_VARS + 측정 파라미터 + mixed k6 env + 버전 핀 + read env + 이 이슈의 앱 env 2개)
RUN_CLEAR=("${CLEAR_VARS[@]}" REDIS_ENABLED VUS DURATION WARMUP URL SMOKE SMOKE_VUS SMOKE_DURATION SMOKE_WARMUP SUMMARY_PATH
           "${MIXED_ENV_ALL[@]}" K6_VERSION_PIN STAGGER_MS CONN_ERROR_SLEEP_MS RANKING_SOURCE RANKING_REFRESH_MS)

# ──────────────────────────────────────────────
# 정리 (trap)
# ──────────────────────────────────────────────
WORK_DIR="$(mktemp -d)"
ENV_RESTORE_ARMED=0

# restore_env — 측정 상태로 남은 컨테이너를 기본 구성으로 되돌린다 (출처: perf/checks/fixconnburst_run.sh, 판정 없음 · 실패는 경고하고 1)
restore_env() {
  if [ -e "$LOCK_FILE" ]; then
    echo "[정리] 경고: $LOCK_FILE 가 있어 환경 복구를 건너뛴다 (측정 중일 수 있음)" >&2
    return 1
  fi
  echo "[정리] 환경 복구 — postgres(PG_CONF=base) · app-1 · app-2(.env 값, RANKING_* 없음 = live) 재생성 · nginx 재시작" >&2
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
  local rc=$?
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
# 공용 함수 (출처: perf/checks/fixconnburst_run.sh)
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

# snap_dirs <이름> <ID> — 실행 전 _smoke/<ID>/ 하위 폴더 목록을 남긴다
snap_dirs() { subdirs "$SMOKE_ROOT/$2" >"$WORK_DIR/$1.before"; }

# new_dir <이름> <ID> — 그 실행이 exit 0 이고 실행 전후 새 폴더가 정확히 1개 · manifest.json 이 있으면 그 경로, 아니면 빈 출력
new_dir() {
  local fresh n
  subdirs "$SMOKE_ROOT/$2" >"$WORK_DIR/$1.after"
  fresh="$(LC_ALL=C comm -13 "$WORK_DIR/$1.before" "$WORK_DIR/$1.after")"
  n="$(count_lines "$fresh")"
  if [ "$(rc_of "$1")" = "0" ] && [ "$n" = "1" ] && [ -f "$ROOT_DIR/$fresh/manifest.json" ]; then printf '%s' "$fresh"; fi
}

# dir_note <이름> <ID> — 판정 불가 사유
dir_note() {
  local n
  n="$(count_lines "$(LC_ALL=C comm -13 "$WORK_DIR/$1.before" "$WORK_DIR/$1.after" 2>/dev/null || true)")"
  printf '판정 불가 — 실행 exit 0 · %s 아래 새 폴더 1개 · manifest.json 이 있어야 판정한다 (%s · 새 폴더 %s개)' "$SMOKE_ROOT/$2" "$(script_note "$1")" "$n"
}

# sha_of <저장소 기준 경로> — sha256 (파일이 없으면 "없음")
sha_of() {
  if [ -f "$ROOT_DIR/$1" ]; then sha256sum -- "$ROOT_DIR/$1" | cut -d' ' -f1; else printf '없음'; fi
}

# env_value <저장소 기준 경로> <키> — env 파일에서 키의 값 (주석 · 빈 줄 무시, 없으면 빈 출력)
env_value() {
  [ -f "$ROOT_DIR/$1" ] || return 0
  tr -d '\r' <"$ROOT_DIR/$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' \
    | awk -v k="$2" 'index($0, k "=") == 1 { print substr($0, length(k) + 2); exit }'
}

# container_env <컨테이너> <키> — 컨테이너 Config.Env 의 값 (키가 없으면 "(없음)")
container_env() {
  local v
  v="$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$1" 2>/dev/null | tr -d '\r' \
    | awk -v k="$2" 'index($0, k "=") == 1 { print substr($0, length(k) + 2); found = 1; exit } END { if (!found) print "(없음)" }' || true)"
  printf '%s' "$v"
}

# apps_env_note — "app-1=<RANKING_SOURCE>/<RANKING_REFRESH_MS> app-2=…"
apps_env_note() {
  local c out=""
  for c in "${APP_CONTAINERS[@]}"; do
    out="$out${c#kbo-}=$(container_env "$c" RANKING_SOURCE)/$(container_env "$c" RANKING_REFRESH_MS) "
  done
  printf '%s' "${out% }"
}

# except_both <뷰 · 테이블> — kbo_db 에서 "<뷰 − GROUP BY 행 수>|<GROUP BY − 뷰 행 수>" (실패면 "ERR:…")
except_both() {
  psql_q "$MEASURE_DB" "SELECT
    (SELECT COUNT(*) FROM (SELECT game_id, player_id, vote_count FROM $1
                           EXCEPT SELECT game_id, player_id, COUNT(*) FROM votes GROUP BY game_id, player_id) a),
    (SELECT COUNT(*) FROM (SELECT game_id, player_id, COUNT(*) FROM votes GROUP BY game_id, player_id
                           EXCEPT SELECT game_id, player_id, vote_count FROM $1) b)"
}

# ──────────────────────────────────────────────
# 판정기 (node) — manifest · 회차 파일을 읽어 "ok<TAB>요약" 또는 "ng<TAB>실제" 를 출력한다
# ──────────────────────────────────────────────
cat >"$WORK_DIR/judge.js" <<'JS'
const fs = require("fs");
const path = require("path");

const out = (ok, msg) =>
  process.stdout.write((ok ? "ok" : "ng") + "\t" + String(msg).replace(/[\t\r\n]+/g, " ").slice(0, 1500));
const readJSON = (p) => JSON.parse(fs.readFileSync(p, "utf8"));
const J = JSON.stringify;
const RUNS = ["run1", "run2", "run3"];
const sumOf = (dir, i) => { try { return readJSON(path.join(dir, RUNS[i], "k6_summary.json")); } catch (e) { return null; } };
const manifest = (dir) => readJSON(path.join(dir, "manifest.json"));
const str = (v) => (v === null || v === undefined ? v : String(v));

// 공통 — status completed · runs 3개 · 모두 valid
function runsValid(m, bad) {
  const runs = Array.isArray(m.runs) ? m.runs : null;
  if (m.status !== "completed") bad.push("status=" + J(m.status) + " (기대 completed)");
  if (!runs || runs.length !== 3) bad.push("runs " + (runs ? runs.length + "개" : "배열 아님") + " (기대 3)");
  (runs || []).forEach((r, i) => { if (r.valid !== true) bad.push(RUNS[i] + " valid=" + J(r.valid)); });
}

// applies 가 기대 목록(순서 · kind · source · sha256)과 같은지. want = ["path|kind|source|sha", …]
function appliesEq(m, want, bad) {
  const got = Array.isArray(m.applies) ? m.applies : null;
  if (!got) { bad.push("applies 배열 아님=" + J(m.applies)); return; }
  const g = got.map((a) => [a.path, a.kind, a.source, a.sha256].join("|"));
  if (J(g) !== J(want)) bad.push("applies=" + J(g) + " (기대 " + J(want) + ")");
}

// app_env 의 키 값
function appEnv(m, key) {
  return m.app_env && typeof m.app_env === "object" ? m.app_env[key] : undefined;
}

function refreshLogs(dir) {
  return RUNS.map((r) => {
    const p = path.join(dir, r, "refresh_log.txt");
    return fs.existsSync(p) ? fs.readFileSync(p, "utf8") : null;
  });
}

function explainText(dir) {
  try { return fs.readFileSync(path.join(dir, "explain.txt"), "utf8"); } catch (e) { return null; }
}

function explainUses(dir, rel, bad) {
  const t = explainText(dir);
  if (t === null) { bad.push("explain.txt 없음"); return; }
  if (!t.includes(rel)) bad.push("explain.txt 에 " + rel + " 없음");
  if (/\bon votes\b/i.test(t)) bad.push("explain.txt 에 'on votes' 있음");
}

const H = {
  // runs <폴더> — 회차별 진단 줄 (판정 없음)
  runs(dir) {
    const m = manifest(dir);
    const runs = Array.isArray(m.runs) ? m.runs : [];
    const lines = ["status=" + J(m.status) + " · runs " + runs.length + "개 · app_env=" + J(m.app_env) + " · applies=" +
      J((m.applies || []).map((a) => a.path + "|" + a.kind + "|" + a.source))];
    for (let i = 0; i < 3; i++) {
      const r = runs[i] || {}, s = sumOf(dir, i);
      const rl = s && s.reflect_lag;
      lines.push(RUNS[i] + " valid=" + J(r.valid) + " ranking_failed_rate=" + J(r.ranking_failed_rate) +
        (r.vote_failed_rate !== undefined ? " vote_failed_rate=" + J(r.vote_failed_rate) : "") +
        (rl ? " reflect reflected=" + J(rl.reflected) + " first_poll=" + J(rl.first_poll) + " unreflected=" + J(rl.unreflected) : ""));
    }
    process.stdout.write(lines.join("\n") + "\n");
  },
  // r52 <폴더> <E4 sha> <E7a sha> <E7a.env sha> <주기 값> <컨테이너 env 메모> — #52 (컨테이너 env 는 bash 가 읽어 넘긴다)
  r52(dir, sE4, sE7a, sEnv, refresh, apps) {
    const m = manifest(dir);
    const bad = [];
    runsValid(m, bad);
    appliesEq(m, ["sql/experiments/E4.sql|sql|base|" + sE4, "sql/experiments/E7a.sql|sql|id|" + sE7a, "env/E7a.env|env|id|" + sEnv], bad);
    if (str(appEnv(m, "RANKING_SOURCE")) !== "mv") bad.push("app_env.RANKING_SOURCE=" + J(appEnv(m, "RANKING_SOURCE")));
    if (!refresh || str(appEnv(m, "RANKING_REFRESH_MS")) !== refresh) bad.push("app_env.RANKING_REFRESH_MS=" + J(appEnv(m, "RANKING_REFRESH_MS")) + " (기대 E7a.env " + J(refresh) + ")");
    const want = "app-1=mv/" + refresh + " app-2=mv/" + refresh;
    if (apps !== want) bad.push("컨테이너 env " + apps + " (기대 " + want + ")");
    bad.length ? out(false, bad.join(", ")) : out(true, "valid ×3 · applies 3개(sha256 = 파일) · app_env mv/" + refresh + " · " + apps);
  },
  // r53 <폴더> — #53
  r53(dir) {
    const bad = [];
    const logs = refreshLogs(dir);
    let refreshed = 0;
    const counts = [];
    logs.forEach((t, i) => {
      if (t === null) { bad.push(RUNS[i] + "/refresh_log.txt 없음"); counts.push("없음"); return; }
      const lines = t.split(/\r?\n/).filter((l) => l.trim() !== "");
      const badLines = lines.filter((l) => !(l.startsWith("app-1 ") || l.startsWith("app-2 ")));
      if (badLines.length) bad.push(RUNS[i] + " 앱 이름 없는 줄 " + badLines.length + "개: " + J(badLines[0].slice(0, 120)));
      const n = lines.filter((l) => l.includes("result=refreshed")).length;
      refreshed += n;
      counts.push(lines.length + "줄/refreshed " + n);
    });
    if (refreshed < 1) bad.push("세 파일 result=refreshed 합 " + refreshed);
    explainUses(dir, "ranking_mv", bad);
    bad.length ? out(false, bad.join(", ") + " | " + counts.join(" · ")) : out(true, "refresh_log.txt " + counts.join(" · ") + " · explain.txt ranking_mv · 'on votes' 없음");
  },
  // r54 <폴더> — #54
  r54(dir) {
    const m = manifest(dir);
    const bad = [];
    runsValid(m, bad);
    if (str(appEnv(m, "RANKING_SOURCE")) !== "mv") bad.push("app_env.RANKING_SOURCE=" + J(appEnv(m, "RANKING_SOURCE")));
    const rs = [0, 1, 2].map((i) => { const s = sumOf(dir, i); return s && s.reflect_lag ? s.reflect_lag.reflected : undefined; });
    const total = rs.reduce((a, b) => a + (typeof b === "number" ? b : 0), 0);
    if (!(total >= 1)) bad.push("reflect_lag.reflected " + J(rs) + " 합 " + total + " (기대 ≥ 1)");
    bad.length ? out(false, bad.join(", ")) : out(true, "valid ×3 · app_env mv · reflected " + J(rs) + " 합 " + total);
  },
  // r55 <폴더> <E4 sha> <E7b sha> <E7b.env sha> — #55
  r55(dir, sE4, sE7b, sEnv) {
    const m = manifest(dir);
    const bad = [];
    runsValid(m, bad);
    appliesEq(m, ["sql/experiments/E4.sql|sql|base|" + sE4, "sql/experiments/E7b.sql|sql|id|" + sE7b, "env/E7b.env|env|id|" + sEnv], bad);
    if (str(appEnv(m, "RANKING_SOURCE")) !== "agg") bad.push("app_env.RANKING_SOURCE=" + J(appEnv(m, "RANKING_SOURCE")));
    explainUses(dir, "ranking_agg", bad);
    refreshLogs(dir).forEach((t, i) => { if (t !== null) bad.push(RUNS[i] + "/refresh_log.txt 있음"); });
    bad.length ? out(false, bad.join(", ")) : out(true, "valid ×3 · applies 3개(sha256 = 파일) · app_env agg · explain.txt ranking_agg · 'on votes' 없음 · refresh_log.txt 없음");
  },
  // r56 <폴더> — #56 의 manifest · 요약 부분 (kbo_db 조회는 bash)
  r56(dir) {
    const m = manifest(dir);
    const bad = [];
    runsValid(m, bad);
    const note = [];
    for (let i = 0; i < 3; i++) {
      const s = sumOf(dir, i);
      const rl = s && s.reflect_lag;
      if (!rl) { bad.push(RUNS[i] + " reflect_lag 없음"); continue; }
      if (!(typeof rl.reflected === "number" && rl.reflected >= 1)) bad.push(RUNS[i] + " 판정 가능 조건 — reflected=" + J(rl.reflected));
      if (rl.first_poll !== rl.reflected) bad.push(RUNS[i] + " first_poll=" + J(rl.first_poll) + " ≠ reflected=" + J(rl.reflected));
      note.push(RUNS[i] + " " + rl.first_poll + "/" + rl.reflected);
    }
    bad.length ? out(false, bad.join(", ")) : out(true, "valid ×3 · first_poll/reflected " + note.join(" · "));
  },
  // r58 <폴더> — #58
  r58(dir) {
    const m = manifest(dir);
    const bad = [];
    if (m.status !== "completed") bad.push("status=" + J(m.status));
    if (str(appEnv(m, "RANKING_SOURCE")) !== "live") bad.push("app_env.RANKING_SOURCE=" + J(appEnv(m, "RANKING_SOURCE")) + " (app_env=" + J(m.app_env) + ")");
    const envs = (Array.isArray(m.applies) ? m.applies : []).filter((a) => a.kind === "env").map((a) => a.path);
    if (envs.length) bad.push("applies 에 env " + J(envs));
    bad.length ? out(false, bad.join(", ")) : out(true, "app_env.RANKING_SOURCE live · applies 에 env 없음 (" + J((m.applies || []).map((a) => a.path)) + ")");
  },
  // nolog <폴더> — run1~3/refresh_log.txt 가 없는지 (#59 의 일부)
  nolog(dir) {
    const has = refreshLogs(dir).map((t, i) => (t !== null ? RUNS[i] : null)).filter(Boolean);
    has.length ? out(false, "refresh_log.txt 있음: " + has.join(",")) : out(true, "refresh_log.txt 없음");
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
for cmd in curl git k6 node timeout sha256sum; do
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

# ──────────────────────────────────────────────
# ② 시작 상태 · 정리 무장
# ──────────────────────────────────────────────
HEAD0="$(git -C "$ROOT_DIR" rev-parse HEAD | tr -d '\r')"
ENV_RESTORE_ARMED=1  # 여기부터 컨테이너를 바꿀 수 있다 — trap 이 끝에서 기본 구성으로 되돌린다
REFRESH_MS="$(env_value "$E7A_ENV" RANKING_REFRESH_MS)"
SHA_E4="$(sha_of "$E4_SQL")"
SHA_E7A="$(sha_of "$E7A_SQL")"
SHA_E7B="$(sha_of "$E7B_SQL")"
SHA_E7A_ENV="$(sha_of "$E7A_ENV")"
SHA_E7B_ENV="$(sha_of "$E7B_ENV")"
echo "[준비] 검사 시작 $(date -u +%Y-%m-%dT%H:%M:%SZ) · HEAD=$HEAD0 · k6 $(k6 version 2>&1 | head -n 1 | tr -d '\r') · $(uname -s)"
echo "[준비] E7a.env RANKING_REFRESH_MS=${REFRESH_MS:-(없음)} · 시작 앱 env $(apps_env_note)"

# ──────────────────────────────────────────────
# ③ A — E7a read smoke (#52 · #53)
# ──────────────────────────────────────────────
echo "[실행] A E7a --base E4 --smoke"
snap_dirs a E7a
run_exp a "$RUN_TIMEOUT" -- E7a --base E4 --smoke
DIR_A="$(new_dir a E7a)"
NOTE_A="$(dir_note a E7a)"
APPS_A="$(apps_env_note)"
echo "[실행] A $(script_note a | cut -c1-160) · 대상=${DIR_A:-없음} · 앱 env $APPS_A"
[ -z "$DIR_A" ] || jsj runs "$DIR_A" | sed 's/^/[A]  /'

# ──────────────────────────────────────────────
# ④ B — E7a mixed smoke (#54) → 바로 #57 조회 (앱 mv 그대로)
# ──────────────────────────────────────────────
echo "[실행] B E7a --base E4 --test mixed --smoke"
snap_dirs b E7a
run_exp b "$RUN_TIMEOUT" -- E7a --base E4 --test mixed --smoke
DIR_B="$(new_dir b E7a)"
NOTE_B="$(dir_note b E7a)"
WAIT57_MS="$REFRESH_FALLBACK_MS"
if [[ "$REFRESH_MS" =~ ^[1-9][0-9]*$ ]]; then WAIT57_MS=$((REFRESH_MS + REFRESH_SLACK_MS)); fi
EXCEPT57=""
APPS_B="$(apps_env_note)"
if [ -n "$DIR_B" ]; then
  sleep "$(ms_to_s "$WAIT57_MS")"
  EXCEPT57="$(except_both ranking_mv)"
fi
echo "[실행] B $(script_note b | cut -c1-160) · 대상=${DIR_B:-없음} · 앱 env $APPS_B · ${WAIT57_MS}ms 뒤 MV EXCEPT=${EXCEPT57:-조회 안 함}"
[ -z "$DIR_B" ] || jsj runs "$DIR_B" | sed 's/^/[B]  /'

# ──────────────────────────────────────────────
# ⑤ C — E7b read smoke (#55)
# ──────────────────────────────────────────────
echo "[실행] C E7b --base E4 --smoke"
snap_dirs c E7b
run_exp c "$RUN_TIMEOUT" -- E7b --base E4 --smoke
DIR_C="$(new_dir c E7b)"
NOTE_C="$(dir_note c E7b)"
echo "[실행] C $(script_note c | cut -c1-160) · 대상=${DIR_C:-없음} · 앱 env $(apps_env_note)"
[ -z "$DIR_C" ] || jsj runs "$DIR_C" | sed 's/^/[C]  /'

# ──────────────────────────────────────────────
# ⑥ D — E7b mixed smoke (#56) → 바로 kbo_db 조회
# ──────────────────────────────────────────────
echo "[실행] D E7b --base E4 --test mixed --smoke"
snap_dirs d E7b
run_exp d "$RUN_TIMEOUT" -- E7b --base E4 --test mixed --smoke
DIR_D="$(new_dir d E7b)"
NOTE_D="$(dir_note d E7b)"
EXCEPT56=""
[ -z "$DIR_D" ] || EXCEPT56="$(except_both ranking_agg)"
echo "[실행] D $(script_note d | cut -c1-160) · 대상=${DIR_D:-없음} · agg EXCEPT=${EXCEPT56:-조회 안 함}"
[ -z "$DIR_D" ] || jsj runs "$DIR_D" | sed 's/^/[D]  /'

# ──────────────────────────────────────────────
# ⑦ E — 기준선 smoke, 호출 셸에 RANKING_SOURCE=mv · RANKING_REFRESH_MS=1 (#58 · #59)
# ──────────────────────────────────────────────
echo "[실행] E RANKING_SOURCE=mv RANKING_REFRESH_MS=1 E4 --base E0 --smoke"
snap_dirs e E4
run_exp e "$RUN_TIMEOUT" RANKING_SOURCE=mv RANKING_REFRESH_MS=1 -- E4 --base E0 --smoke
DIR_E="$(new_dir e E4)"
NOTE_E="$(dir_note e E4)"
LOGS59=()
for c in "${APP_CONTAINERS[@]}"; do
  st="$(docker inspect -f '{{.State.StartedAt}}' "$c" 2>/dev/null | tr -d '\r' || true)"
  n="$(docker logs --since "$st" "$c" 2>&1 | grep -cF -- "$REFRESH_LOG_MARK" || true)"
  LOGS59+=("${c#kbo-}=${n:-?}")
done
SESS59="$(psql_q postgres "SELECT COUNT(*) FROM pg_stat_activity WHERE application_name = '$REFRESH_APP_NAME'")"
echo "[실행] E $(script_note e | cut -c1-160) · 대상=${DIR_E:-없음} · 앱 env $(apps_env_note) · 로그 ${LOGS59[*]} · 세션 $SESS59"
[ -z "$DIR_E" ] || jsj runs "$DIR_E" | sed 's/^/[E]  /'
echo

# ──────────────────────────────────────────────
# 행 #52: E7a read smoke 의 적용 목록과 실효값이 맞다
# ──────────────────────────────────────────────
dir_row 52 "E7a read smoke 의 적용 목록과 실효값이 맞다" \
  "A exit 0 · completed · runs 3 valid · applies = [E4.sql base, E7a.sql id, env/E7a.env id] · sha256 = 파일 · app_env RANKING_SOURCE=mv · RANKING_REFRESH_MS=E7a.env 값(${REFRESH_MS:-?}) · 두 컨테이너 env 같음" \
  "$DIR_A" "$NOTE_A" r52 "$DIR_A" "$SHA_E4" "$SHA_E7A" "$SHA_E7A_ENV" "$REFRESH_MS" "$APPS_A"

# ──────────────────────────────────────────────
# 행 #53: E7a 는 REFRESH 줄을 결과 폴더에 남기고 MV 를 읽는다
# ──────────────────────────────────────────────
dir_row 53 "E7a 는 REFRESH 줄을 결과 폴더에 남기고 MV 를 읽는다" \
  "A 의 run1~3/refresh_log.txt 존재 · 합해 result=refreshed 1줄 이상 · 줄 앞 'app-1 '/'app-2 ' · explain.txt 에 ranking_mv 있고 'on votes' 없음" \
  "$DIR_A" "$NOTE_A" r53 "$DIR_A"

# ──────────────────────────────────────────────
# 행 #54: E7a mixed smoke 는 회차마다 env 를 확인하고 반영이 보인다
# ──────────────────────────────────────────────
dir_row 54 "E7a mixed smoke 는 회차마다 env 를 확인하고 반영이 보인다" \
  "B exit 0 · completed · runs 3 valid · app_env RANKING_SOURCE=mv · 회차 reflect_lag.reflected 합 ≥ 1" \
  "$DIR_B" "$NOTE_B" r54 "$DIR_B"

# ──────────────────────────────────────────────
# 행 #55: E7b read smoke 는 집계 테이블을 읽는다
# ──────────────────────────────────────────────
dir_row 55 "E7b read smoke 는 집계 테이블을 읽는다" \
  "C exit 0 · completed · runs 3 valid · applies = [E4.sql base, E7b.sql id, env/E7b.env id] · app_env RANKING_SOURCE=agg · explain.txt 에 ranking_agg 있고 'on votes' 없음 · refresh_log.txt 없음" \
  "$DIR_C" "$NOTE_C" r55 "$DIR_C" "$SHA_E4" "$SHA_E7B" "$SHA_E7B_ENV"

# ──────────────────────────────────────────────
# 행 #56: E7b mixed smoke 뒤 집계가 GROUP BY 와 같다
# ──────────────────────────────────────────────
WANT56="D exit 0 · completed · runs 3 valid · 회차마다 reflect_lag.first_poll = reflected (≥ 1) · 직후 kbo_db ranking_agg 와 votes GROUP BY EXCEPT 양방향 0행"
if [ -z "$DIR_D" ]; then
  fail 56 "E7b mixed smoke 뒤 집계가 GROUP BY 와 같다" "$WANT56" "$NOTE_D"
else
  IFS=$'\t' read -r V56 N56 <<<"$(jsj r56 "$DIR_D")"
  if [ "$V56" = "ok" ] && [ "$EXCEPT56" = "0|0" ]; then
    pass 56 "$N56 · ranking_agg EXCEPT 양방향 0|0"
  else
    fail 56 "E7b mixed smoke 뒤 집계가 GROUP BY 와 같다" "$WANT56" "판정기: ${N56:-$V56} · ranking_agg EXCEPT(agg−GROUP BY|GROUP BY−agg)=${EXCEPT56:-없음}"
  fi
fi

# ──────────────────────────────────────────────
# 행 #57: E7a 는 REFRESH 한 주기 뒤 MV 가 GROUP BY 와 같다
# ──────────────────────────────────────────────
WANT57="B 직후(앱 mv 그대로) E7a.env 주기 + ${REFRESH_SLACK_MS}ms 뒤 kbo_db ranking_mv 와 votes GROUP BY EXCEPT 양방향 0행"
if [ -z "$DIR_B" ]; then
  fail 57 "E7a 는 REFRESH 한 주기 뒤 MV 가 GROUP BY 와 같다" "$WANT57" "$NOTE_B"
elif [ "$EXCEPT57" = "0|0" ]; then
  pass 57 "${WAIT57_MS}ms 뒤 ranking_mv EXCEPT 양방향 0|0 · 앱 env $APPS_B"
else
  fail 57 "E7a 는 REFRESH 한 주기 뒤 MV 가 GROUP BY 와 같다" "$WANT57" \
    "${WAIT57_MS}ms 뒤 ranking_mv EXCEPT(MV−GROUP BY|GROUP BY−MV)=${EXCEPT57:-없음} · 앱 env $APPS_B"
fi

# ──────────────────────────────────────────────
# 행 #58: 기준선 smoke 는 live 그대로다
# ──────────────────────────────────────────────
dir_row 58 "기준선 smoke 는 live 그대로다" \
  "호출 셸 RANKING_SOURCE=mv · RANKING_REFRESH_MS=1 로 E4 --base E0 --smoke → exit 0 · completed · app_env RANKING_SOURCE=live · applies 에 env 없음" \
  "$DIR_E" "$NOTE_E" r58 "$DIR_E"

# ──────────────────────────────────────────────
# 행 #59: 기준선 smoke 에서는 REFRESH 가 돌지 않는다
# ──────────────────────────────────────────────
WANT59="E 직후 두 앱 docker logs(StartedAt 이후) '[ranking-refresh]' 0줄 · pg_stat_activity kbo_ranking_refresh 세션 0 · run1~3/refresh_log.txt 없음"
if [ -z "$DIR_E" ]; then
  fail 59 "기준선 smoke 에서는 REFRESH 가 돌지 않는다" "$WANT59" "$NOTE_E"
else
  IFS=$'\t' read -r V59 N59 <<<"$(jsj nolog "$DIR_E")"
  BAD59=()
  for kv in "${LOGS59[@]}"; do [ "${kv#*=}" = "0" ] || BAD59+=("로그 $kv"); done
  [ "$SESS59" = "0" ] || BAD59+=("세션 $SESS59")
  [ "$V59" = "ok" ] || BAD59+=("$N59")
  if [ "${#BAD59[@]}" = "0" ]; then
    pass 59 "로그 ${LOGS59[*]} · 세션 0 · $N59"
  else
    fail 59 "기준선 smoke 에서는 REFRESH 가 돌지 않는다" "$WANT59" "$(printf '%s / ' "${BAD59[@]}" | sed 's# / $##')"
  fi
fi

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "E7-CODE run: 전 행 통과 (#52–#59)"
  exit 0
fi
echo "E7-CODE run: 실패 행 ${FAILED_ROWS[*]}"
exit 1
