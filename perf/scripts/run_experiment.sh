#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-4 — 실험 1회 측정: 리셋 → 설정 · DDL 적용 → 워밍업 → 본 측정 3회 → 지표 수집
#
# 사용법:  bash perf/scripts/run_experiment.sh <ID> --base <기준ID> [--test read|mixed] [--smoke]
#   예)    bash perf/scripts/run_experiment.sh E0 --base E0 --smoke
# 인자:
#   <ID>             실험 ID — 그 적용물(perf/pg/<ID>.conf → perf/sql/experiments/<ID>.sql 중 있는 것)을 기준 위에 얹는다
#   --base <기준ID>  기준 상태 = perf/bases/<기준ID>.list — 한 줄에 적용물 하나, 적용 순서대로, perf/ 기준 경로
#                    (pg/<이름>.conf · sql/experiments/<이름>.sql 만). 빈 파일 = 아무것도 얹지 않은 기준
#   --test read      읽기 부하 perf/k6/ranking.js (기본). mixed 는 PREP-5 에서 추가한다 — 지금은 거부한다
#   --smoke          짧은 부하로 절차만 확인한다. 출력은 perf/results/_smoke/<ID>/<스탬프>/ 에만 남고,
#                    감시 경로에 커밋 안 된 변경이 있어도 경고만 한다 (본 측정은 거부)
# 전제:    override 구성(bash perf/scripts/compose.sh up -d --wait)이 떠 있고 템플릿 DB 가 있다 (perf/README.md §1-2).
#          docker · k6 · git · sha256sum 이 있다.
# 환경변수 (기본값):
#   REDIS_ENABLED=false                         app-1 · app-2 를 이 값으로 재생성한다 (true | false 외 거부). .env 는 고치지 않는다
#   VUS=400  DURATION=2m  WARMUP=30s            본 측정 부하
#   SMOKE_VUS=10  SMOKE_DURATION=10s  SMOKE_WARMUP=5s   --smoke 부하 (워밍업 시간이 0 이면 워밍업을 건너뛴다)
#   URL                                         랭킹 URL (없으면 ranking.js 기본값)
#   PG_CPUS · PG_MEM · APP_CPUS · APP_MEM · REDIS_CPUS · REDIS_MEM   compose.sh 에 그대로 넘긴다 (perf/README.md §1-1)
#   TEMPLATE_DB · SNAPSHOT_DB · PG_USER · APP_URL · APP_WAIT        lib.sh 와 같다
#   PG_CONF 는 받지 않는다 — 적용 목록의 conf 로 정한다 (없으면 base)
# 순서:    사전 검사(인자 · 기준 목록 · 커밋 안 된 변경) → lock → 결과 폴더 → 리셋 → 1561 투표 수 → prometheus · grafana 정지 →
#          DDL(목록 순) → postgres 재생성(PG_CONF) → app-1 · app-2 재생성(REDIS_ENABLED) → nginx 재시작 →
#          앱 /check/db · env · 기동 로그 확인 → Redis FLUSHALL → manifest(running) → pg_stat_statements 초기화 → 워밍업 →
#          회차 ×3 (health → pgss · pg_stat_io 초기화 → 샘플러 → k6 → 샘플러 정지 → pgss · pg_stat_io 덤프 → health) →
#          EXPLAIN → manifest(completed)
#          끝나거나 실패하면 (trap) 샘플러 정리 → (실패면) 멈춘 앱 시작 · manifest(failed) → 모니터링 재시작 → lock 해제 (이 실행이 만든 lock 만)
# 종료 후: app-1 · app-2(REDIS_ENABLED) · postgres(PG_CONF) 는 측정 상태 그대로 둔다 — 되돌리는 명령을 출력한다
# 산출물:  <결과 폴더>/manifest.json · explain.txt · run1~3/{k6_summary.json, pgss.csv, pg_stat_io.csv, wait_events.csv, docker_stats.csv}
#          결과 폴더 = perf/results/<ID>/<UTC 스탬프>/ (smoke 는 perf/results/_smoke/<ID>/<UTC 스탬프>/), 이미 있으면 거부
# 종료 코드: 0 = 완료, 1 = 거부 · 실패 (stderr 에 이유)
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

RUNS=3
# 회차 유효 기준 — 랭킹 응답 실패율(k6 요약 ranking_failed.rate) 상한 (experiment-protocol §4 유효성: 실패율 ≤ 1%)
MAX_FAIL_RATE=0.01
RANKING_JS="perf/k6/ranking.js"
SNAPSHOT_SQL="perf/sql/snapshot_stats.sql"
EXPLAIN_SQL="perf/sql/explain_ranking.sql"
# 측정 중 정지하는 compose 서비스 (자원 제한이 없는 컨테이너를 변수에서 뺀다)
MON_SERVICES=(prometheus grafana)
USAGE="사용법: bash perf/scripts/run_experiment.sh <ID> --base <기준ID> [--test read|mixed] [--smoke]"

# manifest 의 show — 주요 설정 (SHOW 형태 값 + source · sourcefile)
SHOW_NAMES="'shared_buffers', 'effective_cache_size', 'work_mem', 'maintenance_work_mem', 'random_page_cost', 'max_connections', 'jit', 'max_parallel_workers_per_gather', 'shared_preload_libraries', 'pg_stat_statements.track'"

# manifest 의 PG 부분 — 한 번의 조회로 jsonb 객체 하나 (jsonb 출력은 한 줄)
PG_INFO_SQL="SELECT jsonb_build_object(
  'show', (SELECT jsonb_object_agg(name, jsonb_build_object('setting', current_setting(name), 'source', source, 'sourcefile', sourcefile))
           FROM pg_settings WHERE name IN ($SHOW_NAMES)),
  'nondefault_settings', (SELECT COALESCE(jsonb_agg(jsonb_build_object('name', name, 'setting', current_setting(name), 'source', source, 'sourcefile', sourcefile) ORDER BY name), '[]'::jsonb)
           FROM pg_settings WHERE source NOT IN ('default', 'client', 'session')),
  'pending_restart_count', (SELECT COUNT(*) FROM pg_settings WHERE pending_restart),
  'file_settings_error_count', (SELECT COUNT(*) FROM pg_file_settings WHERE error IS NOT NULL),
  'postmaster_start_time', pg_postmaster_start_time(),
  'server_version', current_setting('server_version'),
  'votes_indexes', (SELECT COALESCE(jsonb_agg(jsonb_build_object('name', indexname, 'definition', indexdef,
                      'size_bytes', pg_relation_size(format('%I.%I', schemaname, indexname)::regclass)) ORDER BY indexname), '[]'::jsonb)
           FROM pg_indexes WHERE schemaname = 'public' AND tablename = 'votes')
)"

# 회차마다 남기는 pg_stat_io (PG16) — 회차 시작 때 pg_stat_reset_shared('io') 로 초기화한다
PG_STAT_IO_SQL="SELECT backend_type, object, context, reads, read_time, writes, write_time, writebacks, writeback_time, extends, extend_time, op_bytes, hits, evictions, reuses, fsyncs, fsync_time, stats_reset FROM pg_stat_io ORDER BY backend_type, object, context;"

# ──────────────────────────────────────────────
# 공용 함수
# ──────────────────────────────────────────────

# refuse <이유> — 시작 전 거부 (아무 상태도 바꾸지 않은 때만 쓴다)
refuse() {
  echo "run_experiment: $*" >&2
  echo "$USAGE" >&2
  exit 1
}

# die <이유> — 진행 중 실패 (trap 이 정리한다)
die() {
  echo "run_experiment: $* (단계: $STEP)" >&2
  exit 1
}

now_ms() { date +%s%3N; }

# started_of <컨테이너> — State.StartedAt
started_of() { docker inspect -f '{{.State.StartedAt}}' "$1" 2>/dev/null | tr -d '\r' || true; }

# run_k6 <부하 시간> [요약 경로] — 저장소 루트에서 perf/k6/ranking.js 실행 (요약 경로는 저장소 기준 상대 경로)
run_k6() {
  local args=(run -q -e "VUS=$P_VUS" -e "DURATION=$1")
  if [ "$SMOKE" = "1" ]; then args+=(-e SMOKE=1); fi
  if [ -n "$P_URL" ]; then args+=(-e "URL=$P_URL"); fi
  if [ -n "${2:-}" ]; then args+=(-e "SUMMARY_PATH=$2"); fi
  (cd "$ROOT_DIR" && MSYS_NO_PATHCONV=1 k6 "${args[@]}" "$RANKING_JS")
}

# failed_rate_of <k6 요약 경로> — 요약의 ranking_failed.rate (ranking.js 의 2칸 들여쓴 JSON).
#   요약이 없거나 값이 숫자가 아니면(null 등) 빈 값
failed_rate_of() {
  [ -f "$1" ] || return 0
  awk '
    { sub(/\r$/, "") }
    /^ *"ranking_failed": *\{/ { inside = 1; next }
    inside && /^ *\}/ { exit }
    inside && /^ *"rate": / {
      v = $0
      sub(/^ *"rate": */, "", v)
      sub(/ *,? *$/, "", v)
      if (v ~ /^-?[0-9]+(\.[0-9]+)?([eE][-+]?[0-9]+)?$/) print v
      exit
    }
  ' "$1"
}

# within_fail_rate <실패율> — 실패율 ≤ MAX_FAIL_RATE 이면 0 (비교는 여기 한 곳)
within_fail_rate() {
  awk -v r="$1" -v max="$MAX_FAIL_RATE" 'BEGIN { exit !(r + 0 <= max + 0) }'
}

# images_json — 컨테이너별 이미지 {ref, id, repo_digests}
images_json() {
  local out="" sep="" svc c ref id dig
  for svc in postgres redis nginx app-1 app-2; do
    c="kbo-$svc"
    ref="$(docker inspect -f '{{.Config.Image}}' "$c" 2>/dev/null | tr -d '\r' || true)"
    id="$(docker inspect -f '{{.Image}}' "$c" 2>/dev/null | tr -d '\r' || true)"
    dig=""
    if [ -n "$id" ]; then dig="$(docker image inspect -f '{{join .RepoDigests ","}}' "$id" 2>/dev/null | tr -d '\r' || true)"; fi
    out="$out$sep$(json_str "$svc"): {\"ref\": $(json_str "$ref"), \"id\": $(json_str "$id"), \"repo_digests\": $(json_str "$dig")}"
    sep=", "
  done
  printf '{%s}' "$out"
}

# resources_json — 넘긴 자원 제한 환경변수 (null = compose 기본값) + 컨테이너 HostConfig 실제 값
resources_json() {
  local out="" v c nc mem swap inspect="" sep=""
  for v in PG_CPUS PG_MEM APP_CPUS APP_MEM REDIS_CPUS REDIS_MEM; do
    if [ -n "${!v:-}" ]; then out="$out\"$v\": $(json_str "${!v}"), "; else out="$out\"$v\": null, "; fi
  done
  for c in kbo-postgres kbo-app-1 kbo-app-2 kbo-redis; do
    nc="" mem="" swap=""
    read -r nc mem swap <<<"$(docker inspect -f '{{.HostConfig.NanoCpus}} {{.HostConfig.Memory}} {{.HostConfig.MemorySwap}}' "$c" 2>/dev/null | tr -d '\r' || true)"
    inspect="$inspect$sep\"$c\": {\"nano_cpus\": ${nc:-null}, \"memory\": ${mem:-null}, \"memory_swap\": ${swap:-null}}"
    sep=", "
  done
  printf '{%s"inspect": {%s}}' "$out" "$inspect"
}

# write_manifest — 지금까지 모은 값으로 <결과 폴더>/manifest.json 을 다시 쓴다 (임시 파일 → mv)
write_manifest() {
  local f="$ROOT_DIR/$OUT_DIR/manifest.json" smoke_b=false dirty_b=false pg_info
  [ "$SMOKE" = "1" ] && smoke_b=true
  [ -n "$GIT_STATUS" ] && dirty_b=true
  pg_info="${PG_INFO:-}"
  if [ -n "$pg_info" ]; then
    pg_info="${pg_info#\{}"
    pg_info="${pg_info%\}}"
  else
    # PG_INFO_SQL 의 키 목록과 같아야 한다 (키를 더하면 두 곳을 함께 고친다)
    pg_info='"show": null, "nondefault_settings": null, "pending_restart_count": null, "file_settings_error_count": null, "postmaster_start_time": null, "server_version": null, "votes_indexes": null'
  fi
  {
    printf '{\n'
    printf '  "id": %s,\n' "$(json_str "$ID")"
    printf '  "base": %s,\n' "$(json_str "$BASE")"
    printf '  "test": %s,\n' "$(json_str "$TEST")"
    printf '  "smoke": %s,\n' "$smoke_b"
    printf '  "status": %s,\n' "$(json_str "$STATUS")"
    printf '  "failed_step": %s,\n' "$([ "$STATUS" = "failed" ] && json_str "$STEP" || echo null)"
    printf '  "started_at": %s,\n' "$(json_str "$STARTED_AT")"
    printf '  "ended_at": %s,\n' "$(json_str_or_null "$ENDED_AT")"
    printf '  "output_dir": %s,\n' "$(json_str "$OUT_DIR")"
    printf '  "params": {"vus": %s, "duration": %s, "warmup": %s, "url": %s, "runs": %s},\n' \
      "$P_VUS" "$(json_str "$P_DURATION")" "$(json_str "$P_WARMUP")" \
      "$(json_str_or_null "$PARAM_URL")" "$RUNS"
    printf '  "git": {"commit": %s, "commit_time": %s, "status": %s, "dirty": %s},\n' \
      "$(json_str "$GIT_COMMIT")" "$(json_str "$GIT_COMMIT_TIME")" "$(printf '%s\n' "$GIT_STATUS" | json_lines)" "$dirty_b"
    printf '  "applies": [%s],\n' "$APPLIES_JSON"
    printf '  "pg_conf": %s,\n' "$(json_str "$PG_CONF_SEL")"
    printf '  %s,\n' "$pg_info"
    printf '  "votes_1561_after_reset": %s,\n' "${VOTES_1561:-null}"
    printf '  "reset": {"template": %s, "strategy": "WAL_LOG", "seconds": %s},\n' "$(json_str "$TEMPLATE_DB")" "${RESET_SECONDS:-null}"
    printf '  "images": %s,\n' "${IMAGES_JSON:-null}"
    printf '  "resources": %s,\n' "${RESOURCES_JSON:-null}"
    printf '  "k6_version": %s,\n' "$(json_str_or_null "$K6_VERSION")"
    printf '  "redis_enabled": {"requested": %s, "app_env": {%s}, "init_log": {%s}},\n' "$REDIS_ENABLED" "$REDIS_ENV_JSON" "$REDIS_INIT_JSON"
    printf '  "redis_flushall": %s,\n' "$(json_str_or_null "$FLUSH")"
    printf '  "apps_started_at": {%s},\n' "$APPS_STARTED_JSON"
    printf '  "postgres_started_at": %s,\n' "$(json_str_or_null "$PG_STARTED")"
    printf '  "running_containers": %s,\n' "${RUNNING_JSON:-null}"
    printf '  "monitoring_stopped": %s,\n' "$(printf '%s\n' ${MON_STOPPED[@]+"${MON_STOPPED[@]}"} | json_lines)"
    printf '  "runs": [%s]\n' "$RUNS_JSON"
    printf '}\n'
  } >"$f.tmp"
  mv -f -- "$f.tmp" "$f"
}

# print_restore <종료 코드> — 측정 상태로 남은 컨테이너와 되돌리는 명령 (게이트 1 결정 2)
print_restore() {
  local out=1
  [ "$1" = "0" ] || out=2
  {
    echo "[종료 후 상태] 측정 상태 그대로 둔다 — postgres: $([ "$PG_RECREATED" = "1" ] && echo "PG_CONF=$PG_CONF_SEL" || echo "재생성 전에 멈춤") ·" \
      "app-1 · app-2: $([ "$APPS_RECREATED" = "1" ] && echo "REDIS_ENABLED=$REDIS_ENABLED" || echo "재생성 전에 멈춤")"
    echo "  되돌리는 명령 (base 설정 · .env 의 REDIS_ENABLED):"
    echo "    bash perf/scripts/compose.sh up -d --wait --force-recreate --no-deps postgres"
    echo "    bash perf/scripts/compose.sh up -d --force-recreate --no-deps app-1 app-2"
    echo "    bash perf/scripts/compose.sh restart nginx"
  } >&"$out"
}

# ──────────────────────────────────────────────
# 인자 · 사전 검사 — 아무 상태도 바꾸지 않는다
# ──────────────────────────────────────────────
ID=""
BASE=""
TEST="read"
SMOKE=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --base)
      [ "$#" -ge 2 ] || refuse "--base 뒤에 기준 ID 가 없다"
      BASE="$2"
      shift 2
      ;;
    --test)
      [ "$#" -ge 2 ] || refuse "--test 뒤에 값이 없다 (read | mixed)"
      TEST="$2"
      shift 2
      ;;
    --smoke)
      SMOKE=1
      shift
      ;;
    -h | --help)
      echo "$USAGE"
      exit 0
      ;;
    -*)
      refuse "알 수 없는 옵션 '$1'"
      ;;
    *)
      [ -z "$ID" ] || refuse "실험 ID 는 하나만 받는다 ('$ID' 다음에 '$1')"
      ID="$1"
      shift
      ;;
  esac
done

[ -n "$ID" ] || refuse "실험 ID 가 없다"
valid_id "$ID" || refuse "실험 ID '$ID' 는 쓸 수 없다 (영문 · 숫자 · _ . - 만, 첫 글자는 영문 · 숫자 · _ — 경로 문자 금지)"
[ -n "$BASE" ] || refuse "--base <기준ID> 가 필요하다 (기준 상태 = perf/bases/<기준ID>.list)"
valid_id "$BASE" || refuse "기준 ID '$BASE' 는 쓸 수 없다 (영문 · 숫자 · _ . - 만, 첫 글자는 영문 · 숫자 · _ — 경로 문자 금지)"
case "$TEST" in
  read) ;;
  mixed) refuse "--test mixed 는 아직 지원하지 않는다 (혼합 부하는 PREP-5 에서 추가)" ;;
  *) refuse "--test '$TEST' 는 알 수 없는 값이다 (read | mixed)" ;;
esac
REDIS_ENABLED="${REDIS_ENABLED:-false}"
case "$REDIS_ENABLED" in
  true | false) ;;
  *) refuse "REDIS_ENABLED='$REDIS_ENABLED' 는 쓸 수 없다 (true 또는 false)" ;;
esac

if [ "$SMOKE" = "1" ]; then
  P_VUS="${SMOKE_VUS:-10}"
  P_DURATION="${SMOKE_DURATION:-10s}"
  P_WARMUP="${SMOKE_WARMUP:-5s}"
else
  P_VUS="${VUS:-400}"
  P_DURATION="${DURATION:-2m}"
  P_WARMUP="${WARMUP:-30s}"
fi
P_URL="${URL:-}"
[[ "$P_VUS" =~ ^[1-9][0-9]*$ ]] || refuse "VU 수 '$P_VUS' 는 양의 정수여야 한다"

# 적용 목록 — 기준 목록 + 이번 ID 의 적용물 (위치 · 존재 · 이중 적용 · conf 수 검사)
APPLIES="$(resolve_applies "$BASE" "$ID")" || refuse "적용 목록을 풀 수 없다 (--base $BASE · ID $ID)"
PG_CONF_SEL="base"
APPLIES_JSON=""
SQL_APPLIES=()
while IFS='|' read -r a_path a_kind a_src; do
  [ -n "$a_path" ] || continue
  a_sha="$(sha256sum -- "$ROOT_DIR/perf/$a_path" | cut -d' ' -f1)"
  APPLIES_JSON="$APPLIES_JSON${APPLIES_JSON:+, }{\"path\": $(json_str "$a_path"), \"kind\": \"$a_kind\", \"source\": \"$a_src\", \"sha256\": \"$a_sha\"}"
  if [ "$a_kind" = "conf" ]; then
    PG_CONF_SEL="${a_path#pg/}"
    PG_CONF_SEL="${PG_CONF_SEL%.conf}"
  else
    SQL_APPLIES+=("$a_path")
  fi
done <<<"$APPLIES"

for cmd in docker k6 git sha256sum; do
  command -v "$cmd" >/dev/null 2>&1 || refuse "$cmd 가 없다"
done

# 커밋 안 된 변경 — 본 측정은 거부, smoke 는 경고만 (manifest git.status 에 남긴다)
GIT_COMMIT="$(git -C "$ROOT_DIR" rev-parse HEAD | tr -d '\r')"
GIT_COMMIT_TIME="$(git -C "$ROOT_DIR" show -s --format=%cI HEAD | tr -d '\r')"
GIT_STATUS="$(watch_status)"
if [ -n "$GIT_STATUS" ]; then
  if [ "$SMOKE" = "1" ]; then
    echo "run_experiment: 경고 — 감시 경로에 커밋 안 된 변경이 있다 (--smoke 라 계속한다, manifest git.status 에 남긴다):" >&2
    printf '  %s\n' "$GIT_STATUS" >&2
  else
    printf '  %s\n' "$GIT_STATUS" >&2
    refuse "감시 경로(${WATCH_PATHS[*]})에 커밋 안 된 변경이 있어 본 측정을 거부한다 — 위 변경을 커밋한 뒤 다시 실행한다 (--smoke 는 경고만)"
  fi
fi

# PG_CONF · REDIS_ENABLED 는 이 실행이 정한 값으로 모든 compose.sh 호출에 넘긴다 (자원 제한은 호출한 셸 그대로)
export PG_CONF="$PG_CONF_SEL"
export REDIS_ENABLED

# ──────────────────────────────────────────────
# 정리 (trap) — 이 실행이 lock 을 만든 뒤에만 정리한다
# ──────────────────────────────────────────────
STEP="lock"
STATUS=""
STARTED_AT=""
ENDED_AT=""
OUT_DIR=""
PARAM_URL="$P_URL"
PG_RECREATED=0
APPS_RECREATED=0
MON_STOPPED=()
PG_INFO=""
VOTES_1561=""
RESET_SECONDS=""
IMAGES_JSON=""
RESOURCES_JSON=""
K6_VERSION=""
REDIS_ENV_JSON=""
REDIS_INIT_JSON=""
FLUSH=""
APPS_STARTED_JSON=""
PG_STARTED=""
RUNNING_JSON=""
RUNS_JSON=""

on_exit() {
  local rc=$?
  set +e
  stop_samplers
  if [ -n "$LOCK_TOKEN" ]; then
    if [ "$rc" != "0" ]; then
      echo "run_experiment: 실패로 끝남 (exit $rc, 단계: $STEP) — 정리한다" >&2
      restart_stopped_apps
      if [ -n "$OUT_DIR" ] && [ "$STATUS" != "completed" ]; then
        STATUS="failed"
        ENDED_AT="$(now_iso)"
        write_manifest
      fi
    fi
    if [ "${#MON_STOPPED[@]}" -gt 0 ]; then
      echo "[모니터링] ${MON_STOPPED[*]} 다시 시작"
      compose_do start "${MON_STOPPED[@]}" \
        || echo "run_experiment: 경고 — 모니터링 재시작 실패. 직접 실행: bash perf/scripts/compose.sh start ${MON_STOPPED[*]}" >&2
    fi
    [ -z "$OUT_DIR" ] || print_restore "$rc"
    release_lock
  fi
  exit "$rc"
}
trap on_exit EXIT
trap 'exit 130' INT TERM

# ──────────────────────────────────────────────
# lock → 결과 폴더
# ──────────────────────────────────────────────
acquire_lock "pid=$$ id=$ID base=$BASE smoke=$SMOKE started=$(now_iso)" || exit 1
STARTED_AT="$(now_iso)"

STEP="결과 폴더"
if [ "$SMOKE" = "1" ]; then RESULT_PARENT="perf/results/_smoke/$ID"; else RESULT_PARENT="perf/results/$ID"; fi
OUT_DIR="$(make_stamp_dir "$RESULT_PARENT")" || exit 1
STATUS="running"
echo "[시작] $ID --base $BASE --test $TEST$([ "$SMOKE" = "1" ] && echo " --smoke") · 결과 $OUT_DIR"
echo "[시작] 적용: $(printf '%s' "$APPLIES" | cut -d'|' -f1 | paste -sd' ' - | sed 's/^$/(없음)/') · PG_CONF=$PG_CONF_SEL · REDIS_ENABLED=$REDIS_ENABLED · VUS=$P_VUS · DURATION=$P_DURATION · WARMUP=$P_WARMUP"

# ──────────────────────────────────────────────
# 리셋 → 1561
# ──────────────────────────────────────────────
STEP="리셋"
T_RESET="$(now_ms)"
reset_from_template || die "리셋 실패 (TEMPLATE_DB=$TEMPLATE_DB)"
RESET_SECONDS="$(awk -v ms="$(( $(now_ms) - T_RESET ))" 'BEGIN { printf "%.3f", ms / 1000 }')"

STEP="1561 투표 수"
VOTES_1561="$(psql_do "$MEASURE_DB" "SELECT COUNT(*) FROM votes WHERE game_id = 1561")" || die "1561 투표 수 조회 실패"
echo "[리셋] ${RESET_SECONDS}s · 1561 투표 수 $VOTES_1561"

# ──────────────────────────────────────────────
# 모니터링 정지 — 리셋 뒤에 한다
# - 리셋은 app-1 · app-2 를 stop/start 하고 nginx 경유 /check/db 로 확인한다. 그 전에 prometheus · grafana 를 멈추면
#   다시 뜬 앱이 비워진 낮은 IP 를 받아 nginx(시작 때 한 번만 이름을 푼다)가 옛 IP 로 보내 502 가 난다.
#   리셋 뒤에 멈추면 앱의 IP 는 그대로이고, 이후의 app 재생성은 nginx 재시작으로 맞춘다
# ──────────────────────────────────────────────
STEP="모니터링 정지"
for svc in "${MON_SERVICES[@]}"; do
  if [ "$(docker inspect -f '{{.State.Status}}' "kbo-$svc" 2>/dev/null | tr -d '\r' || true)" = "running" ]; then
    MON_STOPPED+=("$svc")
  fi
done
if [ "${#MON_STOPPED[@]}" -gt 0 ]; then
  echo "[모니터링] ${MON_STOPPED[*]} 정지 (측정이 끝나면 다시 시작한다)"
  compose_do stop "${MON_STOPPED[@]}" || die "모니터링 정지 실패"
fi

# ──────────────────────────────────────────────
# DDL (목록 순)
# ──────────────────────────────────────────────
for a_path in ${SQL_APPLIES[@]+"${SQL_APPLIES[@]}"}; do
  STEP="DDL perf/$a_path"
  echo "[DDL] perf/$a_path"
  psql_stdin "$MEASURE_DB" <"$ROOT_DIR/perf/$a_path" || die "DDL 실패: perf/$a_path"
done

# ──────────────────────────────────────────────
# postgres · app 재생성 → nginx 재시작 → 확인
# ──────────────────────────────────────────────
STEP="postgres 재생성"
echo "[postgres] PG_CONF=$PG_CONF_SEL 로 재생성 (shared_buffers 를 비운다)"
PG_RECREATED=1
compose_do up -d --wait --force-recreate --no-deps postgres || die "postgres 재생성 실패 (PG_CONF=$PG_CONF_SEL)"
PG_STARTED="$(started_of kbo-postgres)"

STEP="app 재생성"
echo "[앱] app-1 · app-2 를 REDIS_ENABLED=$REDIS_ENABLED 로 재생성"
APPS_RECREATED=1
compose_do up -d --force-recreate --no-deps app-1 app-2 || die "app-1 · app-2 재생성 실패"
wait_apps_listen

STEP="nginx 재시작"
compose_do restart nginx || die "nginx 재시작 실패"
wait_apps

STEP="앱 확인"
HEALTH0="$(apps_db_direct)"
[ "$HEALTH0" = "ok" ] || die "두 앱 /check/db 직접 확인 실패 — $HEALTH0"
REDIS_BAD=""
sep=""
for c in "${APP_CONTAINERS[@]}"; do
  app="${c#kbo-}"
  st="$(started_of "$c")"
  envv="$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$c" 2>/dev/null | tr -d '\r' | awk '/^REDIS_ENABLED=/ { sub(/^REDIS_ENABLED=/, ""); print; exit }' || true)"
  initn="$(docker logs --since "$st" "$c" 2>&1 | grep -c 'Vote 초기화 완료' || true)"
  REDIS_ENV_JSON="$REDIS_ENV_JSON$sep\"$app\": $(json_str "$envv")"
  REDIS_INIT_JSON="$REDIS_INIT_JSON$sep\"$app\": ${initn:-0}"
  APPS_STARTED_JSON="$APPS_STARTED_JSON$sep\"$app\": $(json_str "$st")"
  sep=", "
  [ "$envv" = "$REDIS_ENABLED" ] || REDIS_BAD="$REDIS_BAD $app env REDIS_ENABLED=${envv:-없음};"
  if [ "$REDIS_ENABLED" = "true" ] && [ "${initn:-0}" = "0" ]; then REDIS_BAD="$REDIS_BAD $app 기동 로그에 'Vote 초기화 완료' 없음;"; fi
  if [ "$REDIS_ENABLED" = "false" ] && [ "${initn:-0}" != "0" ]; then REDIS_BAD="$REDIS_BAD $app 기동 로그에 'Vote 초기화 완료' ${initn}회;"; fi
done
[ -z "$REDIS_BAD" ] || die "REDIS_ENABLED=$REDIS_ENABLED 확인 실패 —$REDIS_BAD"
echo "[앱] /check/db 직접 확인 ok · REDIS_ENABLED=$REDIS_ENABLED (env · 기동 로그 일치)"

STEP="Redis FLUSHALL"
FLUSH="$(docker exec kbo-redis redis-cli FLUSHALL 2>&1 | tr -d '\r' || true)"
[ "$FLUSH" = "OK" ] || die "Redis FLUSHALL 실패 — $FLUSH"

# ──────────────────────────────────────────────
# manifest (running) → pg_stat_statements 초기화 → 워밍업
# ──────────────────────────────────────────────
STEP="manifest"
PG_INFO="$(psql_do "$MEASURE_DB" "$PG_INFO_SQL")" || die "PG 설정 · 인덱스 조회 실패"
IMAGES_JSON="$(images_json)"
RESOURCES_JSON="$(resources_json)"
K6_VERSION="$(k6 version 2>&1 | head -n 1 | tr -d '\r' || true)"
RUNNING_JSON="$(docker ps --format '{{.Names}}' | tr -d '\r' | LC_ALL=C sort | json_lines)"
write_manifest
case "$PG_INFO" in
  *'"pending_restart_count": 0'*) ;;
  *) echo "run_experiment: 경고 — pending_restart 인 설정이 있다 (manifest pending_restart_count)" >&2 ;;
esac
case "$PG_INFO" in
  *'"file_settings_error_count": 0'*) ;;
  *) echo "run_experiment: 경고 — 설정 파일 오류가 있다 (manifest file_settings_error_count)" >&2 ;;
esac

STEP="pg_stat_statements 초기화"
psql_do "$MEASURE_DB" "SELECT pg_stat_statements_reset()" >/dev/null || die "pg_stat_statements_reset 실패"

STEP="워밍업"
if [[ "$P_WARMUP" =~ ^0+(ms|s|m|h)?$ ]]; then
  echo "[워밍업] 건너뜀 (WARMUP=$P_WARMUP)"
else
  echo "[워밍업] $P_WARMUP · VUS=$P_VUS"
  WRC=0
  run_k6 "$P_WARMUP" || WRC=$?
  [ "$WRC" = "0" ] || echo "run_experiment: 경고 — 워밍업 k6 exit $WRC" >&2
fi

# ──────────────────────────────────────────────
# 회차 ×3
# ──────────────────────────────────────────────
INVALID_RUNS=""
for n in $(seq 1 "$RUNS"); do
  STEP="회차 $n"
  RUN_DIR="$OUT_DIR/run$n"
  mkdir -- "$ROOT_DIR/$RUN_DIR"
  H_BEFORE="$(apps_db_direct)"
  psql_do "$MEASURE_DB" "SELECT pg_stat_statements_reset(), pg_stat_reset_shared('io')" >/dev/null \
    || die "회차 $n 의 pg_stat_statements · pg_stat_io 초기화 실패"
  R_START="$(now_iso)"
  echo "[회차 $n] k6 $P_DURATION · VUS=$P_VUS"
  start_samplers "$RUN_DIR"
  K6RC=0
  run_k6 "$P_DURATION" "$RUN_DIR/k6_summary.json" || K6RC=$?
  stop_samplers
  R_END="$(now_iso)"
  psql_stdin "$MEASURE_DB" --csv <"$ROOT_DIR/$SNAPSHOT_SQL" >"$ROOT_DIR/$RUN_DIR/pgss.csv" || die "회차 $n pg_stat_statements 덤프 실패"
  printf '%s\n' "$PG_STAT_IO_SQL" | psql_stdin "$MEASURE_DB" --csv >"$ROOT_DIR/$RUN_DIR/pg_stat_io.csv" || die "회차 $n pg_stat_io 덤프 실패"
  H_AFTER="$(apps_db_direct)"
  FAIL_RATE="$(failed_rate_of "$ROOT_DIR/$RUN_DIR/k6_summary.json")"
  VALID=false
  # 유효 = health 전후 ok · k6 exit 0 · 실패율이 있고 MAX_FAIL_RATE 이하 (요약 · 값이 없으면 무효)
  if [ "$H_BEFORE" = "ok" ] && [ "$H_AFTER" = "ok" ] && [ "$K6RC" = "0" ] \
    && [ -n "$FAIL_RATE" ] && within_fail_rate "$FAIL_RATE"; then
    VALID=true
  else
    INVALID_RUNS="$INVALID_RUNS $n"
  fi
  if [ -z "$PARAM_URL" ] && [ -f "$ROOT_DIR/$RUN_DIR/k6_summary.json" ]; then
    PARAM_URL="$(sed -n 's/^ *"url": *"\(.*\)",*$/\1/p' "$ROOT_DIR/$RUN_DIR/k6_summary.json" | head -n 1 || true)"
  fi
  RUNS_JSON="$RUNS_JSON${RUNS_JSON:+, }{\"n\": $n, \"started_at\": $(json_str "$R_START"), \"ended_at\": $(json_str "$R_END"), \"k6_exit\": $K6RC, \"ranking_failed_rate\": ${FAIL_RATE:-null}, \"health_before\": $(json_str "$H_BEFORE"), \"health_after\": $(json_str "$H_AFTER"), \"valid\": $VALID}"
  write_manifest
  echo "[회차 $n] k6 exit=$K6RC · ranking_failed_rate=${FAIL_RATE:-null} · health $H_BEFORE → $H_AFTER · valid=$VALID"
done

# ──────────────────────────────────────────────
# EXPLAIN → 완료
# ──────────────────────────────────────────────
STEP="EXPLAIN"
psql_stdin "$MEASURE_DB" <"$ROOT_DIR/$EXPLAIN_SQL" >"$ROOT_DIR/$OUT_DIR/explain.txt" || die "EXPLAIN 실패"

STEP="완료"
STATUS="completed"
ENDED_AT="$(now_iso)"
write_manifest
echo "[완료] $OUT_DIR"
if [ -n "$INVALID_RUNS" ]; then
  echo "run_experiment: 경고 — 무효 회차:$INVALID_RUNS (manifest runs[].valid=false — health · k6 exit · ranking_failed_rate 확인)" >&2
fi
exit 0
