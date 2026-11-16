#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-4 · PREP-5 — 실험 1회 측정: 리셋 → 설정 · DDL 적용 → 워밍업 → 본 측정 3회 → 지표 수집
#
# 사용법:  bash perf/scripts/run_experiment.sh <ID> --base <기준ID> [--test read|mixed] [--smoke]
#   예)    bash perf/scripts/run_experiment.sh E0 --base E0 --smoke
#          bash perf/scripts/run_experiment.sh E0 --base E0 --test mixed --smoke
# 인자:
#   <ID>             실험 ID — 그 적용물(perf/pg/<ID>.conf → perf/sql/experiments/<ID>.sql 중 있는 것)을 기준 위에 얹는다
#   --base <기준ID>  기준 상태 = perf/bases/<기준ID>.list — 한 줄에 적용물 하나, 적용 순서대로, perf/ 기준 경로
#                    (pg/<이름>.conf · sql/experiments/<이름>.sql 만). 빈 파일 = 아무것도 얹지 않은 기준
#   --test read      읽기 부하 perf/k6/ranking.js (기본). 리셋 · 재생성은 실험 시작 때 한 번
#   --test mixed     혼합 부하 perf/k6/mixed_1561.js (1561 투표 + 랭킹 + 반영 지연). 회차마다 리셋부터 워밍업까지 다시 한다
#                    (세 회차 모두 1561 = 200,000 에서 시작하고 유저 200,001~300,000 을 회차마다 다시 쓴다)
#   --smoke          짧은 부하로 절차만 확인한다. 출력은 perf/results/_smoke/<ID>/<스탬프>/ 에만 남고,
#                    k6 버전 불일치 · 커밋 안 된 변경 · kbo-* 외 실행 중 컨테이너는 경고만 하고 카드는 확인하지 않는다 (본 측정은 거부)
# 전제:    override 구성(bash perf/scripts/compose.sh up -d --wait)이 떠 있고 템플릿 DB 가 있다 (perf/README.md §1-2).
#          docker · k6 · git · sha256sum 이 있다. 본 측정은 perf/results/<ID>/card.md 가 커밋되어 있어야 하고,
#          `k6 version` 이 고정 버전(lib.sh K6_VERSION_PIN — 환경변수로 바꿀 수 없다)이어야 한다.
# 환경변수 (기본값):
#   REDIS_ENABLED=false                         app-1 · app-2 를 이 값으로 재생성한다 (true | false 외 거부). .env 는 고치지 않는다
#   VUS=400  DURATION=2m  WARMUP=30s            본 측정 부하
#   SMOKE_VUS=10  SMOKE_DURATION=10s  SMOKE_WARMUP=5s   --smoke 부하 (워밍업 시간이 0 이면 워밍업을 건너뛴다)
#   URL                                         랭킹 URL (없으면 ranking.js 기본값, read 만)
#   (mixed) VOTE_RATE RANKING_VUS PROBE_INTERVAL POLL_INTERVAL PROBE_TIMEOUT PROBE_PLAYER LOAD_USER_START LOAD_USER_END
#           PROBE_USER_START PROBE_USER_END FAULT_VOTE_PLAYER FAULT_POLL_URL VOTE_PRE_VUS VOTE_MAX_VUS (lib.sh MIXED_ENV) — 있으면 mixed_1561.js 에 -e 로 넘긴다
#           (없으면 mixed_1561.js 기본값 · --smoke 면 SMOKE=1 기본값. RANKING_VUS 는 늘 넘긴다 — 없으면 그 기본값과 같은 20 · --smoke 5).
#           DURATION · SMOKE_DURATION · WARMUP · SMOKE_WARMUP 은 read 와 같다.
#           VUS · SMOKE_VUS 는 쓰지 않는다 — 혼합 워밍업(랭킹만, ranking.js)의 VU 는 RANKING_VUS (기본 20 · --smoke 5)
#   PG_CPUS · PG_MEM · APP_CPUS · APP_MEM · REDIS_CPUS · REDIS_MEM   compose.sh 에 그대로 넘긴다 (perf/README.md §1-1)
#   TEMPLATE_DB · SNAPSHOT_DB · PG_USER · APP_URL · APP_WAIT        lib.sh 와 같다
#   PG_CONF 는 받지 않는다 — 적용 목록의 conf 로 정한다 (없으면 base)
# 순서:    사전 검사(인자 · 기준 목록 · mixed 구성(k6 inspect) · 본 측정이면 k6 버전 · 커밋 안 된 변경 · kbo-* 외 컨테이너 · 카드) →
#          lock → 결과 폴더 →
#          준비(리셋(앱 시작 뒤 nginx 재시작) → 1561 투표 수 → prometheus · grafana 정지(처음 한 번) → DDL(목록 순) →
#               postgres 재생성(PG_CONF) → app-1 · app-2 재생성(REDIS_ENABLED) → nginx 재시작 → 앱 /check/db · env · 기동 로그 확인 →
#               Redis FLUSHALL) → manifest(running) → pg_stat_statements 초기화 → 워밍업 →
#          회차 ×3 (mixed 는 회차 2 · 3 앞에서 준비 → pg_stat_statements 초기화 → 워밍업을 다시 한다 —
#                   health → (mixed) 1561 투표 수 → pgss · pg_stat_io 초기화 → 샘플러 → k6 → 샘플러 정지 →
#                   pgss · pg_stat_io 덤프 → health → 회차 PG 상태 · (mixed) 1561 투표 수 → 회차 판정 · 락 대기 집계) →
#          EXPLAIN → manifest(completed)
#          끝나거나 실패하면 (trap) 샘플러 정리 → (실패면) 멈춘 앱 시작 · manifest(failed) → 모니터링 재시작 → lock 해제 (이 실행이 만든 lock 만)
# 회차 유효: health 전후 ok · k6 exit 0 · ranking_failed.rate ≤ MAX_FAIL_RATE · (mixed) vote_failed.rate ≤ MAX_FAIL_RATE.
#          (mixed) dropped_iterations > 0 · load_out_of_range > 0 · 1561 등식 불일치(votes_1561_consistent=false)는
#          유효 판정에 넣지 않고 회차마다 경고만 한다
# 종료 후: app-1 · app-2(REDIS_ENABLED) · postgres(PG_CONF) 는 측정 상태 그대로 둔다 — 되돌리는 명령을 출력한다
# 산출물:  <결과 폴더>/manifest.json · explain.txt · run1~3/{k6_summary.json, pgss.csv, pg_stat_io.csv, wait_events.csv, docker_stats.csv}
#          결과 폴더 = perf/results/<ID>/<UTC 스탬프>/ (smoke 는 perf/results/_smoke/<ID>/<UTC 스탬프>/), 이미 있으면 거부
# 종료 코드: 0 = 완료, 1 = 거부 · 실패 (stderr 에 이유 — 본 측정 거부 사유는 사유마다 '거부:' 로 시작하는 줄 하나)
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

RUNS=3
# 회차 유효 기준 — 응답 실패율(k6 요약 ranking_failed.rate · mixed 는 vote_failed.rate 도) 상한
#   (experiment-protocol §4 유효성: 실패율 ≤ 1%)
MAX_FAIL_RATE=0.01
RANKING_JS="perf/k6/ranking.js"
MIXED_JS="perf/k6/mixed_1561.js"
SNAPSHOT_SQL="perf/sql/snapshot_stats.sql"
EXPLAIN_SQL="perf/sql/explain_ranking.sql"
# 측정 중 정지하는 compose 서비스 (자원 제한이 없는 컨테이너를 변수에서 뺀다)
MON_SERVICES=(prometheus grafana)
USAGE="사용법: bash perf/scripts/run_experiment.sh <ID> --base <기준ID> [--test read|mixed] [--smoke]"

# manifest 의 show — 주요 설정 (SHOW 형태 값 + source · sourcefile)
SHOW_NAMES="'shared_buffers', 'effective_cache_size', 'work_mem', 'maintenance_work_mem', 'random_page_cost', 'max_connections', 'jit', 'max_parallel_workers_per_gather', 'shared_preload_libraries', 'pg_stat_statements.track'"

# votes 인덱스 (이름 · 정의 · 크기) — manifest 최상위와 회차마다 같은 식
VOTES_INDEXES_SQL="(SELECT COALESCE(jsonb_agg(jsonb_build_object('name', indexname, 'definition', indexdef,
                      'size_bytes', pg_relation_size(format('%I.%I', schemaname, indexname)::regclass)) ORDER BY indexname), '[]'::jsonb)
           FROM pg_indexes WHERE schemaname = 'public' AND tablename = 'votes')"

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
  'votes_indexes', $VOTES_INDEXES_SQL
)"

# 1561 투표 수
COUNT_1561_SQL="SELECT COUNT(*) FROM votes WHERE game_id = 1561"

# 회차마다 남기는 PG 상태 — postmaster 시작 시각(회차 사이 재시작 여부) · votes 인덱스(mixed 는 회차마다 DDL 을 다시 적용한다)
RUN_PG_SQL="SELECT jsonb_build_object('postmaster_start_time', pg_postmaster_start_time(), 'votes_indexes', $VOTES_INDEXES_SQL)"
# (mixed) 위 PG 상태 + 회차 끝 1561 투표 수를 한 번에 — 결과 "<jsonb>|<수>" (덤프 뒤에 읽어 회차 지표에 섞이지 않는다)
RUN_PG_MIXED_SQL="$RUN_PG_SQL, ($COUNT_1561_SQL)"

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

# started_of <컨테이너> — State.StartedAt
started_of() { docker inspect -f '{{.State.StartedAt}}' "$1" 2>/dev/null | tr -d '\r' || true; }

# k6_at_root <k6 인자...> — 저장소 루트에서 k6 를 실행한다 (스크립트 · 요약 경로는 저장소 기준 상대 경로,
#   MSYS_NO_PATHCONV — Git Bash 가 -e 값의 경로를 바꾸지 않게)
k6_at_root() { (cd "$ROOT_DIR" && MSYS_NO_PATHCONV=1 k6 "$@"); }

# run_k6 <부하 시간> [요약 경로] — perf/k6/ranking.js 실행. read 의 워밍업 · 회차, mixed 의 워밍업(랭킹만)
run_k6() {
  local args=(run -q -e "VUS=$P_VUS" -e "DURATION=$1")
  if [ "$SMOKE" = "1" ]; then args+=(-e SMOKE=1); fi
  if [ -n "$P_URL" ]; then args+=(-e "URL=$P_URL"); fi
  if [ -n "${2:-}" ]; then args+=(-e "SUMMARY_PATH=$2"); fi
  k6_at_root "${args[@]}" "$RANKING_JS"
}

# run_k6_mixed <요약 경로> — perf/k6/mixed_1561.js 회차 실행. 구성(부하 시간 포함)은 사전 검사에서 만든 MIXED_E_ARGS
run_k6_mixed() {
  k6_at_root run -q "${MIXED_E_ARGS[@]}" -e "SUMMARY_PATH=$1" "$MIXED_JS"
}

# within_fail_rate <실패율> — 실패율 ≤ MAX_FAIL_RATE 이면 0 (비교는 여기 한 곳)
within_fail_rate() {
  awk -v r="$1" -v max="$MAX_FAIL_RATE" 'BEGIN { exit !(r + 0 <= max + 0) }'
}

# count_1561 — kbo_db 의 1561 투표 수 (실패면 stderr · 1)
count_1561() { psql_do "$MEASURE_DB" "$COUNT_1561_SQL"; }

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
#   mixed 는 준비를 회차마다 다시 하므로 최상위 준비 값(PG 정보 · 리셋 · 앱 · postgres 시작 시각 …)은 마지막 준비의 값이다
write_manifest() {
  local f="$ROOT_DIR/$OUT_DIR/manifest.json" smoke_b=false dirty_b=false pg_info
  [ "$SMOKE" = "1" ] && smoke_b=true
  [ -n "$GIT_STATUS" ] && dirty_b=true
  # 대체 목록은 PG_INFO_SQL 의 키 목록과 같아야 한다 (키를 더하면 두 곳을 함께 고친다)
  pg_info="$(json_inner_or "${PG_INFO:-}" '"show": null, "nondefault_settings": null, "pending_restart_count": null, "file_settings_error_count": null, "postmaster_start_time": null, "server_version": null, "votes_indexes": null')"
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
    printf '  "params": {"vus": %s, "duration": %s, "warmup": %s, "url": %s, "runs": %s, "mixed": %s},\n' \
      "$P_VUS" "$(json_str "$P_DURATION")" "$(json_str "$P_WARMUP")" \
      "$(json_str_or_null "$PARAM_URL")" "$RUNS" "${PARAM_MIXED:-null}"
    printf '  "git": {"commit": %s, "commit_time": %s, "status": %s, "dirty": %s},\n' \
      "$(json_str "$GIT_COMMIT")" "$(json_str "$GIT_COMMIT_TIME")" "$(printf '%s\n' "$GIT_STATUS" | json_lines)" "$dirty_b"
    printf '  "card": {"path": %s, "checked": %s, "sha256": %s},\n' \
      "$(json_str "$CARD_PATH")" "$CARD_CHECKED" "$(json_str_or_null "$CARD_SHA")"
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
  read | mixed) ;;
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
if [ "$TEST" = "mixed" ]; then
  # 혼합 워밍업(랭킹만)의 VU = 혼합 랭킹 VU (mixed_1561.js 의 RANKING_VUS 기본값과 같다). URL 은 read 만 쓴다
  if [ "$SMOKE" = "1" ]; then P_VUS="${RANKING_VUS:-5}"; else P_VUS="${RANKING_VUS:-20}"; fi
  P_URL=""
fi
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

# mixed 구성 — mixed_1561.js 에 넘기는 -e 인자 (부하 시간 · SMOKE=1 · RANKING_VUS(= 혼합 워밍업 VU, 늘 넘긴다) ·
#   호출 환경에 값이 있는 나머지 MIXED_ENV). 초기화 검사(유저 구간 · 회차 투표 상한 · 형식)를 시작 전에 k6 inspect 로 확인한다
MIXED_E_ARGS=()
if [ "$TEST" = "mixed" ]; then
  MIXED_E_ARGS=(-e "DURATION=$P_DURATION")
  if [ "$SMOKE" = "1" ]; then MIXED_E_ARGS+=(-e SMOKE=1); fi
  for v in "${MIXED_ENV[@]}"; do
    if [ "$v" = "RANKING_VUS" ]; then
      MIXED_E_ARGS+=(-e "RANKING_VUS=$P_VUS")
    elif [ -n "${!v:-}" ]; then
      MIXED_E_ARGS+=(-e "$v=${!v}")
    fi
  done
  if ! INSPECT_OUT="$(k6_at_root inspect "${MIXED_E_ARGS[@]}" "$MIXED_JS" 2>&1)"; then
    refuse "혼합 구성을 쓸 수 없다 ($MIXED_JS 초기화 거부) — $(printf '%s' "$INSPECT_OUT" | tr -d '\r' | grep -oE 'mixed_1561: [^"\\]*' | head -n 1 || true)"
  fi
fi

# 본 측정 거부 사유 — k6 버전 · 커밋 안 된 변경 · kbo-* 외 실행 중 컨테이너 · 카드. 사유를 모두 모아 사유마다 '거부:' 줄 하나로 낸다.
#   smoke 는 앞의 셋을 경고만 하고(manifest k6_version · git.status · running_containers 에 남는다) 카드는 확인하지 않는다
REFUSALS=()
# k6 버전 — `k6 version` 첫 줄이 고정 버전(lib.sh K6_VERSION_PIN)이 아니면 거부 (FIX-MIXED-CALIB)
K6_VERSION_LINE="$(k6 version 2>&1 | head -n 1 | tr -d '\r' || true)"
if ! k6_version_ok "$K6_VERSION_LINE"; then
  if [ "$SMOKE" = "1" ]; then
    echo "run_experiment: 경고 — k6 버전 '$K6_VERSION_LINE' 이 고정 버전 v$K6_VERSION_PIN (perf/scripts/lib.sh K6_VERSION_PIN) 과 다르다 (--smoke 라 계속한다, manifest k6_version 에 남긴다)" >&2
  else
    REFUSALS+=("k6 버전 '$K6_VERSION_LINE' 이 고정 버전 v$K6_VERSION_PIN (perf/scripts/lib.sh K6_VERSION_PIN) 과 다르다 — k6 v$K6_VERSION_PIN 을 설치한 뒤 다시 실행한다")
  fi
fi
GIT_COMMIT="$(git -C "$ROOT_DIR" rev-parse HEAD | tr -d '\r')"
GIT_COMMIT_TIME="$(git -C "$ROOT_DIR" show -s --format=%cI HEAD | tr -d '\r')"
GIT_STATUS="$(watch_status)"
if [ -n "$GIT_STATUS" ]; then
  if [ "$SMOKE" = "1" ]; then
    echo "run_experiment: 경고 — 감시 경로에 커밋 안 된 변경이 있다 (--smoke 라 계속한다, manifest git.status 에 남긴다):" >&2
    printf '  %s\n' "$GIT_STATUS" >&2
  else
    REFUSALS+=("감시 경로(${WATCH_PATHS[*]})에 커밋 안 된 변경이 있다 — $(printf '%s\n' "$GIT_STATUS" | cut -c4- | paste -sd' ' -) (커밋한 뒤 다시 실행한다)")
  fi
fi
if ! CONTAINER_NAMES="$(docker ps --format '{{.Names}}' 2>&1)"; then
  refuse "실행 중 컨테이너 목록(docker ps)을 읽을 수 없다 — $(printf '%s' "$CONTAINER_NAMES" | tr -d '\r' | head -n 1)"
fi
FOREIGN="$(printf '%s\n' "$CONTAINER_NAMES" | foreign_containers | paste -sd',' - | sed 's/,/, /g')"
if [ -n "$FOREIGN" ]; then
  if [ "$SMOKE" = "1" ]; then
    echo "run_experiment: 경고 — kbo-* 외 실행 중 컨테이너: $FOREIGN (--smoke 라 계속한다, manifest running_containers 에 남긴다)" >&2
  else
    REFUSALS+=("kbo-* 외 실행 중 컨테이너가 있다 — $FOREIGN (측정 자원을 나눠 쓴다. 정지는 사용자가 직접 한다 — 이 스크립트는 다른 프로젝트 컨테이너를 건드리지 않는다)")
  fi
fi
CARD_PATH="perf/results/$ID/card.md"
CARD_CHECKED=false
CARD_SHA=""
if [ "$SMOKE" != "1" ]; then
  CARD_STATE="$(card_state "$ROOT_DIR" "$ID")"
  case "$CARD_STATE" in
    clean) ;;
    missing) REFUSALS+=("실험 카드 $CARD_PATH 가 없다 — 카드(사전 등록)를 쓰고 커밋한 뒤 시작한다") ;;
    untracked) REFUSALS+=("실험 카드 $CARD_PATH 가 git 에 추적되지 않는다(untracked) — 카드를 커밋한 뒤 시작한다") ;;
    *) REFUSALS+=("실험 카드 $CARD_PATH 에 커밋 안 된 변경이 있다($CARD_STATE) — 카드를 커밋한 뒤 시작한다") ;;
  esac
fi
if [ "${#REFUSALS[@]}" -gt 0 ]; then
  for r in "${REFUSALS[@]}"; do echo "거부: $r" >&2; done
  echo "run_experiment: 본 측정 시작을 거부한다 — 사유 ${#REFUSALS[@]}개 (위 '거부:' 줄. --smoke 는 경고만 하고 카드를 확인하지 않는다)" >&2
  echo "$USAGE" >&2
  exit 1
fi
if [ "$SMOKE" != "1" ]; then
  # 본 측정 — 카드가 커밋되어 있고 변경이 없다 (manifest card.checked=true · sha256)
  CARD_CHECKED=true
  CARD_SHA="$(sha256sum -- "$ROOT_DIR/$CARD_PATH" | cut -d' ' -f1)"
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
PARAM_MIXED=""
PG_RECREATED=0
APPS_RECREATED=0
MON_CHECKED=0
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
# 준비 · 측정 단계 (lock 뒤에만 부른다 — 실패는 die → trap)
# ──────────────────────────────────────────────

# stop_monitoring — prometheus · grafana 중 실행 중인 것을 멈춘다 (처음 한 번만, 측정이 끝나면 trap 이 다시 시작한다)
stop_monitoring() {
  local svc
  [ "$MON_CHECKED" = "0" ] || return 0
  MON_CHECKED=1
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
}

# prepare_state — 리셋 → 1561 투표 수 → (처음 한 번) 모니터링 정지 → DDL → postgres · app 재생성 → nginx 재시작 →
#   앱 확인 → Redis FLUSHALL. read 는 실험 시작 때 한 번, mixed 는 회차마다 부른다
# - 모니터링은 리셋 뒤에 멈춘다 (PREP-4 순서 그대로). 리셋 · app 재생성 뒤에는 nginx 를 재시작한다 —
#   앱이 다른 IP 를 받으면 nginx(nginx/nginx.conf 고정 upstream, 시작 때 한 번만 이름을 푼다)가 옛 IP 로 보내 502 가 난다
#   (리셋의 nginx 재시작은 lib.sh start_apps 가 한다)
prepare_state() {
  local a_path c app st envv initn sep="" t_reset health0 redis_bad=""
  STEP="리셋"
  t_reset="$(now_ms)"
  reset_from_template || die "리셋 실패 (TEMPLATE_DB=$TEMPLATE_DB)"
  RESET_SECONDS="$(awk -v ms="$(( $(now_ms) - t_reset ))" 'BEGIN { printf "%.3f", ms / 1000 }')"

  STEP="1561 투표 수"
  VOTES_1561="$(count_1561)" || die "1561 투표 수 조회 실패"
  echo "[리셋] ${RESET_SECONDS}s · 1561 투표 수 $VOTES_1561"

  stop_monitoring

  for a_path in ${SQL_APPLIES[@]+"${SQL_APPLIES[@]}"}; do
    STEP="DDL perf/$a_path"
    echo "[DDL] perf/$a_path"
    psql_stdin "$MEASURE_DB" <"$ROOT_DIR/perf/$a_path" || die "DDL 실패: perf/$a_path"
  done

  STEP="postgres 재생성"
  echo "[postgres] PG_CONF=$PG_CONF_SEL 로 재생성 (shared_buffers 를 비운다)"
  PG_RECREATED=1
  compose_do up -d --wait --force-recreate --no-deps postgres || die "postgres 재생성 실패 (PG_CONF=$PG_CONF_SEL)"
  PG_STARTED="$(started_of kbo-postgres)"

  STEP="app 재생성"
  echo "[앱] app-1 · app-2 를 REDIS_ENABLED=$REDIS_ENABLED 로 재생성"
  APPS_RECREATED=1
  compose_do up -d --force-recreate --no-deps app-1 app-2 || die "app-1 · app-2 재생성 실패"

  STEP="nginx 재시작"
  refresh_nginx || die "nginx 재시작 실패"
  wait_apps

  STEP="앱 확인"
  health0="$(apps_db_direct)"
  [ "$health0" = "ok" ] || die "두 앱 /check/db 직접 확인 실패 — $health0"
  REDIS_ENV_JSON=""
  REDIS_INIT_JSON=""
  APPS_STARTED_JSON=""
  for c in "${APP_CONTAINERS[@]}"; do
    app="${c#kbo-}"
    st="$(started_of "$c")"
    envv="$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$c" 2>/dev/null | tr -d '\r' | awk '/^REDIS_ENABLED=/ { sub(/^REDIS_ENABLED=/, ""); print; exit }' || true)"
    initn="$(docker logs --since "$st" "$c" 2>&1 | grep -c 'Vote 초기화 완료' || true)"
    REDIS_ENV_JSON="$REDIS_ENV_JSON$sep\"$app\": $(json_str "$envv")"
    REDIS_INIT_JSON="$REDIS_INIT_JSON$sep\"$app\": ${initn:-0}"
    APPS_STARTED_JSON="$APPS_STARTED_JSON$sep\"$app\": $(json_str "$st")"
    sep=", "
    [ "$envv" = "$REDIS_ENABLED" ] || redis_bad="$redis_bad $app env REDIS_ENABLED=${envv:-없음};"
    if [ "$REDIS_ENABLED" = "true" ] && [ "${initn:-0}" = "0" ]; then redis_bad="$redis_bad $app 기동 로그에 'Vote 초기화 완료' 없음;"; fi
    if [ "$REDIS_ENABLED" = "false" ] && [ "${initn:-0}" != "0" ]; then redis_bad="$redis_bad $app 기동 로그에 'Vote 초기화 완료' ${initn}회;"; fi
  done
  [ -z "$redis_bad" ] || die "REDIS_ENABLED=$REDIS_ENABLED 확인 실패 —$redis_bad"
  echo "[앱] /check/db 직접 확인 ok · REDIS_ENABLED=$REDIS_ENABLED (env · 기동 로그 일치)"

  STEP="Redis FLUSHALL"
  FLUSH="$(docker exec kbo-redis redis-cli FLUSHALL 2>&1 | tr -d '\r' || true)"
  [ "$FLUSH" = "OK" ] || die "Redis FLUSHALL 실패 — $FLUSH"
}

# load_pg_info — PG 설정 · 인덱스를 PG_INFO 에 읽고, 재시작 대기 · 설정 파일 오류가 있으면 경고한다
load_pg_info() {
  PG_INFO="$(psql_do "$MEASURE_DB" "$PG_INFO_SQL")" || die "PG 설정 · 인덱스 조회 실패"
  case "$PG_INFO" in
    *'"pending_restart_count": 0'*) ;;
    *) echo "run_experiment: 경고 — pending_restart 인 설정이 있다 (manifest pending_restart_count)" >&2 ;;
  esac
  case "$PG_INFO" in
    *'"file_settings_error_count": 0'*) ;;
    *) echo "run_experiment: 경고 — 설정 파일 오류가 있다 (manifest file_settings_error_count)" >&2 ;;
  esac
}

# pre_measure — pg_stat_statements 초기화 → 워밍업 (ranking.js · P_VUS — mixed 도 랭킹만, 투표 없음)
pre_measure() {
  local wrc=0
  STEP="pg_stat_statements 초기화"
  psql_do "$MEASURE_DB" "SELECT pg_stat_statements_reset()" >/dev/null || die "pg_stat_statements_reset 실패"

  STEP="워밍업"
  if [[ "$P_WARMUP" =~ ^0+(ms|s|m|h)?$ ]]; then
    echo "[워밍업] 건너뜀 (WARMUP=$P_WARMUP)"
  else
    echo "[워밍업] $P_WARMUP · VUS=$P_VUS$([ "$TEST" = "mixed" ] && echo " (랭킹만 — 투표 없음)")"
    run_k6 "$P_WARMUP" || wrc=$?
    [ "$wrc" = "0" ] || echo "run_experiment: 경고 — 워밍업 k6 exit $wrc" >&2
  fi
}

# prepare_measure [first] — 준비(prepare_state) → PG 정보 → manifest(running) → pg_stat_statements 초기화 → 워밍업.
#   first 면 실행 환경(images · resources · k6_version · running_containers)도 모은다 — 실험 시작 때 한 번
prepare_measure() {
  prepare_state
  STEP="manifest"
  load_pg_info
  if [ "${1:-}" = "first" ]; then
    IMAGES_JSON="$(images_json)"
    RESOURCES_JSON="$(resources_json)"
    K6_VERSION="$(k6 version 2>&1 | head -n 1 | tr -d '\r' || true)"
    RUNNING_JSON="$(docker ps --format '{{.Names}}' | tr -d '\r' | LC_ALL=C sort | json_lines)"
  fi
  write_manifest
  pre_measure
}

# ──────────────────────────────────────────────
# lock → 결과 폴더
# ──────────────────────────────────────────────
acquire_lock "pid=$$ id=$ID base=$BASE test=$TEST smoke=$SMOKE started=$(now_iso)" || exit 1
STARTED_AT="$(now_iso)"

STEP="결과 폴더"
if [ "$SMOKE" = "1" ]; then RESULT_PARENT="perf/results/_smoke/$ID"; else RESULT_PARENT="perf/results/$ID"; fi
OUT_DIR="$(make_stamp_dir "$RESULT_PARENT")" || exit 1
STATUS="running"
echo "[시작] $ID --base $BASE --test $TEST$([ "$SMOKE" = "1" ] && echo " --smoke") · 결과 $OUT_DIR"
echo "[시작] 적용: $(printf '%s' "$APPLIES" | cut -d'|' -f1 | paste -sd' ' - | sed 's/^$/(없음)/') · PG_CONF=$PG_CONF_SEL · REDIS_ENABLED=$REDIS_ENABLED · VUS=$P_VUS · DURATION=$P_DURATION · WARMUP=$P_WARMUP"
if [ "$TEST" = "mixed" ]; then
  echo "[시작] mixed k6 인자: ${MIXED_E_ARGS[*]} (나머지는 $MIXED_JS 기본값)"
fi

# ──────────────────────────────────────────────
# 준비 → manifest (running) → pg_stat_statements 초기화 → 워밍업
# ──────────────────────────────────────────────
prepare_measure first

# ──────────────────────────────────────────────
# 회차 ×3 (mixed 는 회차 2 · 3 앞에서 준비부터 다시)
# ──────────────────────────────────────────────
# 회차 부하 — 뒤에 요약 경로를 붙여 부른다
if [ "$TEST" = "mixed" ]; then RUN_LOAD=(run_k6_mixed); else RUN_LOAD=(run_k6 "$P_DURATION"); fi
INVALID_RUNS=""
for n in $(seq 1 "$RUNS"); do
  if [ "$TEST" = "mixed" ] && [ "$n" -gt 1 ]; then
    echo "[회차 $n] 준비 (mixed — 리셋부터 워밍업까지 다시)"
    prepare_measure
  fi
  STEP="회차 $n"
  RUN_DIR="$OUT_DIR/run$n"
  SUMMARY_F="$ROOT_DIR/$RUN_DIR/k6_summary.json"
  mkdir -- "$ROOT_DIR/$RUN_DIR"
  H_BEFORE="$(apps_db_direct)"
  # (mixed) 1561 투표 수는 통계 초기화 전에 읽는다 — 그 COUNT 가 회차 pgss · pg_stat_io 에 섞이지 않게 (워밍업은 투표가 없어 값이 같다)
  V_START=""
  V_END=""
  if [ "$TEST" = "mixed" ]; then
    V_START="$(count_1561)" || die "회차 $n 시작 1561 투표 수 조회 실패"
  fi
  psql_do "$MEASURE_DB" "SELECT pg_stat_statements_reset(), pg_stat_reset_shared('io')" >/dev/null \
    || die "회차 $n 의 pg_stat_statements · pg_stat_io 초기화 실패"
  R_START="$(now_iso)"
  echo "[회차 $n] k6 $P_DURATION · $([ "$TEST" = "mixed" ] && echo "mixed (1561 투표 수 $V_START 에서 시작)" || echo "VUS=$P_VUS")"
  start_samplers "$RUN_DIR"
  K6RC=0
  "${RUN_LOAD[@]}" "$RUN_DIR/k6_summary.json" || K6RC=$?
  stop_samplers
  R_END="$(now_iso)"
  psql_stdin "$MEASURE_DB" --csv <"$ROOT_DIR/$SNAPSHOT_SQL" >"$ROOT_DIR/$RUN_DIR/pgss.csv" || die "회차 $n pg_stat_statements 덤프 실패"
  printf '%s\n' "$PG_STAT_IO_SQL" | psql_stdin "$MEASURE_DB" --csv >"$ROOT_DIR/$RUN_DIR/pg_stat_io.csv" || die "회차 $n pg_stat_io 덤프 실패"
  H_AFTER="$(apps_db_direct)"

  # 회차 판정 — 실패율은 k6 요약에서 읽는다 (요약 · 값이 없으면 빈 값 → 무효)
  FAIL_RATE="$(k6_rate_of "$SUMMARY_F" ranking_failed)"
  VOTE_FAIL_RATE=""
  if [ "$TEST" = "mixed" ]; then VOTE_FAIL_RATE="$(k6_rate_of "$SUMMARY_F" vote_failed)"; fi
  VALID=false
  # 유효 = health 전후 ok · k6 exit 0 · 랭킹 실패율이 있고 MAX_FAIL_RATE 이하 · (mixed) 투표 실패율도 그렇다
  if [ "$H_BEFORE" = "ok" ] && [ "$H_AFTER" = "ok" ] && [ "$K6RC" = "0" ] \
    && [ -n "$FAIL_RATE" ] && within_fail_rate "$FAIL_RATE" \
    && { [ "$TEST" != "mixed" ] || { [ -n "$VOTE_FAIL_RATE" ] && within_fail_rate "$VOTE_FAIL_RATE"; }; }; then
    VALID=true
  else
    INVALID_RUNS="$INVALID_RUNS $n"
  fi
  if [ "$TEST" = "read" ] && [ -z "$PARAM_URL" ] && [ -f "$SUMMARY_F" ]; then
    PARAM_URL="$(sed -n 's/^ *"url": *"\(.*\)",*$/\1/p' "$SUMMARY_F" | head -n 1 || true)"
  fi

  # 회차 상태 — postmaster 시작 시각 · votes 인덱스 · (mixed) 끝 1561 투표 수(덤프 뒤 — 회차 지표에 섞이지 않게) ·
  #   락 대기(wait_events.csv 의 Lock 세션 · 초) · docker stats 1회 소요
  if [ "$TEST" = "mixed" ]; then
    RUN_PG_ROW="$(psql_do "$MEASURE_DB" "$RUN_PG_MIXED_SQL")" || die "회차 $n 끝 1561 투표 수 조회 실패"
    V_END="${RUN_PG_ROW##*|}"
    RUN_PG_ROW="${RUN_PG_ROW%|*}"
  else
    RUN_PG_ROW="$(psql_do "$MEASURE_DB" "$RUN_PG_SQL")" || RUN_PG_ROW=""
  fi
  RUN_PG="$(json_inner_or "$RUN_PG_ROW" '"postmaster_start_time": null, "votes_indexes": null')"
  LOCK_WAIT="$(lock_wait_summary "$ROOT_DIR/$RUN_DIR/wait_events.csv")" || LOCK_WAIT="null"
  RUN_JSON="{\"n\": $n, \"started_at\": $(json_str "$R_START"), \"ended_at\": $(json_str "$R_END"), \"k6_exit\": $K6RC, \"ranking_failed_rate\": ${FAIL_RATE:-null}"

  if [ "$TEST" = "mixed" ]; then
    # 성공 투표 수 = 요약의 부하 투표 201 수 · 측정 투표 201 수 (요약이 있는데 값이 없으면 0, 요약이 없으면 null)
    LOAD_OK="" PROBE_OK="" DROPPED="" OUT_OF_RANGE=""
    if [ -f "$SUMMARY_F" ]; then
      LOAD_OK="$(k6_value_of "$SUMMARY_F" vote_status 201)"
      PROBE_OK="$(k6_value_of "$SUMMARY_F" reflect_lag votes_created)"
      DROPPED="$(k6_value_of "$SUMMARY_F" - dropped_iterations)"
      OUT_OF_RANGE="$(k6_value_of "$SUMMARY_F" - load_out_of_range)"
      LOAD_OK="${LOAD_OK:-0}"
      PROBE_OK="${PROBE_OK:-0}"
    fi
    CONSISTENT=false
    if [[ "$V_START" =~ ^[0-9]+$ ]] && [[ "$V_END" =~ ^[0-9]+$ ]] && [[ "$LOAD_OK" =~ ^[0-9]+$ ]] && [[ "$PROBE_OK" =~ ^[0-9]+$ ]] \
      && [ "$V_END" -eq $((V_START + LOAD_OK + PROBE_OK)) ]; then
      CONSISTENT=true
    fi
    if [ -z "$PARAM_MIXED" ]; then PARAM_MIXED="$(k6_block_of "$SUMMARY_F" config)"; fi
    RUN_JSON="$RUN_JSON, \"vote_failed_rate\": ${VOTE_FAIL_RATE:-null}"
    RUN_JSON="$RUN_JSON, \"votes_1561_start\": ${V_START:-null}, \"votes_1561_end\": ${V_END:-null}"
    RUN_JSON="$RUN_JSON, \"votes_load_created\": ${LOAD_OK:-null}, \"votes_probe_created\": ${PROBE_OK:-null}, \"votes_1561_consistent\": $CONSISTENT"
    RUN_JSON="$RUN_JSON, \"dropped_iterations\": ${DROPPED:-null}, \"load_out_of_range\": ${OUT_OF_RANGE:-null}"
    if [[ "$DROPPED" =~ ^[1-9][0-9]*$ ]]; then
      echo "run_experiment: 경고 — 회차 $n 투표 시나리오가 반복 ${DROPPED}개를 시작하지 못했다 (manifest runs[].dropped_iterations — 도착률을 처리하지 못함. 회차 유효 판정에는 넣지 않는다)" >&2
    fi
    if [[ "$OUT_OF_RANGE" =~ ^[1-9][0-9]*$ ]]; then
      echo "run_experiment: 경고 — 회차 $n 투표 반복 ${OUT_OF_RANGE}개를 부하 유저 구간 밖이라 요청 없이 버렸다 (manifest runs[].load_out_of_range — 회차 유효 판정에는 넣지 않는다)" >&2
    fi
    if [ "$CONSISTENT" != "true" ]; then
      echo "run_experiment: 경고 — 회차 $n 1561 투표 수 끝 ${V_END:-?} ≠ 시작 ${V_START:-?} + 부하 성공 ${LOAD_OK:-?} + 측정 성공 ${PROBE_OK:-?} (manifest runs[].votes_1561_consistent=false — 회차 유효 판정에는 넣지 않는다)" >&2
    fi
  fi
  RUN_JSON="$RUN_JSON, \"health_before\": $(json_str "$H_BEFORE"), \"health_after\": $(json_str "$H_AFTER"), \"valid\": $VALID"
  RUN_JSON="$RUN_JSON, $RUN_PG, \"lock_wait\": $LOCK_WAIT, \"docker_stats_ms\": $DOCKER_STATS_MS_JSON}"
  RUNS_JSON="$RUNS_JSON${RUNS_JSON:+, }$RUN_JSON"
  write_manifest
  echo "[회차 $n] k6 exit=$K6RC · ranking_failed_rate=${FAIL_RATE:-null}$([ "$TEST" = "mixed" ] && echo " · vote_failed_rate=${VOTE_FAIL_RATE:-null} · 1561 $V_START → $V_END") · health $H_BEFORE → $H_AFTER · valid=$VALID · lock_wait=$LOCK_WAIT"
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
  echo "run_experiment: 경고 — 무효 회차:$INVALID_RUNS (manifest runs[].valid=false — health · k6 exit · ranking_failed_rate$([ "$TEST" = "mixed" ] && echo " · vote_failed_rate") 확인)" >&2
fi
exit 0
