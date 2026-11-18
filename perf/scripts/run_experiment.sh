#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-4 · PREP-5 — 실험 1회 측정: 리셋 → 설정 · DDL 적용 → 워밍업 → 본 측정 3회 → 지표 수집
#
# 사용법:  bash perf/scripts/run_experiment.sh <ID> --base <기준ID> [--test read|mixed] [--smoke]
#   예)    bash perf/scripts/run_experiment.sh E0 --base E0 --smoke
#          bash perf/scripts/run_experiment.sh E0 --base E0 --test mixed --smoke
# 인자:
#   <ID>             실험 ID — 그 적용물(perf/pg/<ID>.conf → perf/sql/experiments/<ID>.sql → perf/env/<ID>.env 중 있는 것)을 기준 위에 얹는다
#   --base <기준ID>  기준 상태 = perf/bases/<기준ID>.list — 한 줄에 적용물 하나, 적용 순서대로, perf/ 기준 경로
#                    (pg/<이름>.conf · sql/experiments/<이름>.sql · env/<이름>.env 만). 빈 파일 = 아무것도 얹지 않은 기준
#                    앱 환경 적용물 env (E7-CODE) = app-1 · app-2 재생성에 넘기는 RANKING_SOURCE · RANKING_REFRESH_MS — 목록 + ID 를 합쳐 하나만,
#                    내용은 lib.sh check_env_apply 로 시작 전에 검사한다. 없으면 RANKING_SOURCE=live · RANKING_REFRESH_MS 빈 값 (E0 ~ E4 기준선 그대로)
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
#   (mixed) VOTE_RATE RANKING_RATE RANKING_PRE_VUS RANKING_MAX_VUS PROBE_INTERVAL POLL_INTERVAL PROBE_TIMEOUT PROBE_PLAYER
#           LOAD_USER_START LOAD_USER_END PROBE_USER_START PROBE_USER_END FAULT_VOTE_PLAYER FAULT_POLL_URL VOTE_PRE_VUS VOTE_MAX_VUS
#           (lib.sh MIXED_ENV) — 있으면 mixed_1561.js 에 -e 로 넘긴다 (없으면 mixed_1561.js 기본값 · --smoke 면 SMOKE=1 기본값).
#           없어진 RANKING_VUS 가 있으면 그대로 넘겨 mixed_1561.js 초기화 거부로 시작을 거부한다 (FIX-MIXED-READRATE).
#           RANKING_ONLY 는 받지 않는다 (호출 환경 값을 지운다) — 혼합 워밍업에만 -e RANKING_ONLY=1 로 넘긴다.
#           DURATION · SMOKE_DURATION · WARMUP · SMOKE_WARMUP 은 read 와 같다.
#           VUS · SMOKE_VUS 는 쓰지 않는다 — 혼합 워밍업은 mixed_1561.js 랭킹만 모드(같은 랭킹 도착률, 투표 없음)
#   PG_CPUS · PG_MEM · APP_CPUS · APP_MEM · REDIS_CPUS · REDIS_MEM   compose.sh 에 그대로 넘긴다 (perf/README.md §1-1)
#   TEMPLATE_DB · SNAPSHOT_DB · PG_USER · APP_URL · APP_WAIT        lib.sh 와 같다
#   PG_CONF 는 받지 않는다 — 적용 목록의 conf 로 정한다 (없으면 base)
#   RANKING_SOURCE · RANKING_REFRESH_MS 도 받지 않는다 — 적용 목록의 env 로 정한다 (없으면 live · 빈 값). 호출 셸의 값은 덮어쓴다
# 순서:    사전 검사(인자 · 기준 목록(env 내용 포함) · mixed 구성(k6 inspect) · 본 측정이면 k6 버전 · 커밋 안 된 변경 · kbo-* 외 컨테이너 · 카드) →
#          lock → 결과 폴더 →
#          준비(리셋(앱 시작 뒤 nginx 재시작) → 1561 투표 수 → prometheus · grafana 정지(처음 한 번) → DDL(목록 순) →
#               postgres 재생성(PG_CONF) → app-1 · app-2 재생성(REDIS_ENABLED · RANKING_SOURCE · RANKING_REFRESH_MS) → nginx 재시작 →
#               앱 /check/db · env · 기동 로그 확인 → Redis FLUSHALL) → manifest(running) → pg_stat_statements 초기화 → 워밍업 →
#          회차 ×3 (mixed 는 회차 2 · 3 앞에서 준비 → pg_stat_statements 초기화 → 워밍업을 다시 한다 —
#                   health → (mixed) 1561 투표 수 → pgss · pg_stat_io 초기화 → k6 (일시정지로 시작 → 부하 직전 상태 대기 →
#                   회차 시작 시각 · 샘플러 → 재개 → k6 종료 = 회차 끝 시각 → 샘플러 정지) →
#                   pgss · pg_stat_io 덤프 → (mv) 회차 구간 REFRESH 로그 → health → 회차 PG 상태 · (mixed) 1561 투표 수 → 회차 판정 · 락 대기 집계) →
#          EXPLAIN(RANKING_SOURCE 별 SQL) → manifest(completed)
#          끝나거나 실패하면 (trap) 샘플러 · k6 정리 → (실패면) 멈춘 앱 시작 · manifest(failed) → 모니터링 재시작 → lock 해제 (이 실행이 만든 lock 만)
# 회차 집계 구간 (FIX-MIXED-READRATE, read · mixed): runs[].started_at ~ ended_at · wait_events.csv · docker_stats.csv · lock_wait 는
#          k6 부하 구간이다 — k6 를 `run --paused --address K6_API_ADDR` 로 띄워 VU 초기화가 끝나 일시정지(REST API /v1/status 의
#          status 4)에 오면 회차 시작 시각을 찍고 샘플러를 띄운 뒤 PATCH /v1/status 로 재개한다. k6 가 끝난 시각이 회차 끝이고
#          샘플러는 바로 멈춘다. 뺀 시간 = runs[].excluded_start_s(k6 를 부른 뒤 재개까지) · excluded_end_s(k6 종료 뒤 샘플러가 멈출 때까지).
#          k6 가 일시정지에 오지 못하고 끝나면(K6_PAUSE_WAIT 초 안에 오지 못하면 끝낸다) 샘플 없이 그 회차를 무효로 남기고 계속한다
# 회차 유효: health 전후 ok · k6 exit 0 · ranking_failed.rate ≤ MAX_FAIL_RATE · (mixed) vote_failed.rate ≤ MAX_FAIL_RATE.
#          (mixed) 투표 · 랭킹 시나리오 dropped(vote_dropped_iterations · ranking_dropped_iterations) > 0 · load_out_of_range > 0 ·
#          1561 등식 불일치(votes_1561_consistent=false)는 유효 판정에 넣지 않고 회차마다 경고만 한다
# 종료 후: app-1 · app-2(REDIS_ENABLED · RANKING_SOURCE) · postgres(PG_CONF) 는 측정 상태 그대로 둔다 — 되돌리는 명령을 출력한다
# 산출물:  <결과 폴더>/manifest.json · explain.txt · run1~3/{k6_summary.json, pgss.csv, pg_stat_io.csv, wait_events.csv, docker_stats.csv}
#          (RANKING_SOURCE=mv 일 때만) run1~3/refresh_log.txt — 회차 구간 두 앱 로그의 '[ranking-refresh]' 줄 (줄 앞에 'app-1 ' · 'app-2 ')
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
# EXPLAIN SQL — 앱 RANKING_SOURCE 별 (live = 기존 파일 그대로). 실제로 쓰는 파일은 EXPLAIN_SQL (적용 목록을 푼 뒤 정한다)
EXPLAIN_SQL_LIVE="perf/sql/explain_ranking.sql"
EXPLAIN_SQL_MV="perf/sql/explain_ranking_mv.sql"
EXPLAIN_SQL_AGG="perf/sql/explain_ranking_agg.sql"
# 앱 REFRESH 스케줄러 로그 표지 (server/src/services/voteService.js createRankingRefresher)
REFRESH_LOG_MARK="[ranking-refresh]"
# 측정 중 정지하는 compose 서비스 (자원 제한이 없는 컨테이너를 변수에서 뺀다)
MON_SERVICES=(prometheus grafana)
# 회차 k6 의 REST API 주소 (k6 기본 포트 — 일시정지 · 재개에 쓴다, FIX-MIXED-READRATE) · 일시정지 상태를 기다리는 상한(초)
K6_API_ADDR="127.0.0.1:6565"
K6_PAUSE_WAIT=120
# k6 REST API status 값 — 4 = PausedBeforeRun (VU 초기화가 끝나고 부하 전에 멈춘 상태, k6 v2.3.0 실측)
K6_STATUS_PAUSED_RE='"status":[[:space:]]*4([^0-9]|$)'
K6_RESUME_BODY='{"data":{"type":"status","id":"default","attributes":{"paused":false}}}'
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

# read_k6_args <부하 시간> [요약 경로] — perf/k6/ranking.js 실행 인자(-e … 스크립트)를 K6_ARGS 에. read 의 워밍업 · 회차
read_k6_args() {
  K6_ARGS=(-e "VUS=$P_VUS" -e "DURATION=$1")
  if [ "$SMOKE" = "1" ]; then K6_ARGS+=(-e SMOKE=1); fi
  if [ -n "$P_URL" ]; then K6_ARGS+=(-e "URL=$P_URL"); fi
  if [ -n "${2:-}" ]; then K6_ARGS+=(-e "SUMMARY_PATH=$2"); fi
  K6_ARGS+=("$RANKING_JS")
}

# load_k6_args <요약 경로> — 회차 부하 k6 실행 인자를 K6_ARGS 에. read = ranking.js (P_VUS · P_DURATION),
#   mixed = mixed_1561.js (구성 — 부하 시간 포함 — 은 사전 검사에서 만든 MIXED_E_ARGS)
load_k6_args() {
  if [ "$TEST" = "mixed" ]; then
    K6_ARGS=("${MIXED_E_ARGS[@]}" -e "SUMMARY_PATH=$1" "$MIXED_JS")
  else
    read_k6_args "$P_DURATION" "$1"
  fi
}

# k6_status — 회차 k6 REST API 의 /v1/status 응답 (연결 전이면 빈 출력)
k6_status() { curl -s --max-time 2 "http://$K6_API_ADDR/v1/status" 2>/dev/null | tr -d '\r' || true; }

# k6_resume — 일시정지한 회차 k6 를 재개한다 (PATCH /v1/status paused=false, 3회까지). 응답에 paused=false 가 없으면 1
k6_resume() {
  local i resp
  for i in 1 2 3; do
    resp="$(curl -s --max-time 5 -X PATCH -H 'Content-Type: application/json' --data "$K6_RESUME_BODY" \
      "http://$K6_API_ADDR/v1/status" 2>/dev/null | tr -d '\r' || true)"
    case "$resp" in
      *'"paused":false'*) return 0 ;;
    esac
    sleep 0.2
  done
  echo "run_experiment: 경고 — 회차 k6 재개(PATCH /v1/status) 실패 — 응답 '$(printf '%s' "$resp" | cut -c1-160)'" >&2
  return 1
}

# measure_k6 <k6 run 인자...> — 회차 부하 k6 를 실행하고 회차 집계 구간을 k6 부하 구간에 맞춘다 (FIX-MIXED-READRATE 게이트 1 Q1 · Q2).
#   이전 샘플러 세션 정리 → k6 run --paused --address K6_API_ADDR (백그라운드) → 샘플러를 띄워 두고(시작 신호 대기 — psql 연결은 VU 초기화와 겹친다) →
#   /v1/status 의 status 4(PausedBeforeRun) 대기 → 회차 시작 시각 → 샘플러 시작 신호 → 재개 → k6 종료 →
#   샘플러 정지 플래그 → 회차 끝 시각 → 샘플러 정지.
#   끝 뒤 샘플을 시각으로 거르지 않는다 — 플래그를 회차 끝 시각보다 먼저 만들어 그 뒤 샘플이 생기지 않게 한다 (두 시계를 섞지 않는다).
#   결과: K6RC · R_START · R_END (ISO) · EXCL_START_S · EXCL_END_S (초, 소수 3자리).
#   k6 가 일시정지에 오지 못하고 끝나면 대기를 멈춘다 — K6_PAUSE_WAIT 초가 지나도 오지 못하면 k6 를 끝낸다. 그때는 샘플러에 시작 신호를
#   주지 않아 헤더만 있는 CSV 가 남고 R_START = R_END = k6 종료 시각, K6RC 는 0 이 아니다 (회차 무효)
measure_k6() {
  # start_ms = 회차 시작 시각 — 일시정지 상태에 왔을 때만 정해진다 (비어 있으면 부하 구간이 없다)
  local call_ms start_ms="" end_ms stop_ms deadline
  K6RC=0
  kill_sampler_sessions
  call_ms="$(now_ms)"
  # $! 가 k6 pid 가 되게 서브셸에서 exec 한다 (k6_at_root 를 & 로 부르면 함수를 도는 셸이 하나 더 끼어 $! 가 그 셸이 된다)
  (cd "$ROOT_DIR" && MSYS_NO_PATHCONV=1 exec k6 run -q --paused --address "$K6_API_ADDR" "$@") &
  K6_PID=$!
  start_samplers "$RUN_DIR"
  deadline=$((SECONDS + K6_PAUSE_WAIT))
  while kill -0 "$K6_PID" 2>/dev/null; do
    if [[ "$(k6_status)" =~ $K6_STATUS_PAUSED_RE ]]; then
      start_ms="$(now_ms)"
      break
    fi
    if [ "$SECONDS" -ge "$deadline" ]; then
      echo "run_experiment: 경고 — 회차 k6 가 ${K6_PAUSE_WAIT}초 안에 일시정지 상태(부하 직전)에 오지 않아 끝낸다" >&2
      kill "$K6_PID" 2>/dev/null || true
      break
    fi
    sleep 0.2
  done
  if [ -n "$start_ms" ]; then
    go_samplers
    k6_resume || kill "$K6_PID" 2>/dev/null || true
  fi
  wait "$K6_PID" || K6RC=$?
  K6_PID=""
  signal_samplers
  end_ms="$(now_ms)"
  stop_samplers
  if [ -z "$start_ms" ]; then
    # 부하 구간이 없다 — 시작 신호를 받지 못한 샘플러는 헤더만 남긴다 (락 대기 집계 samples 0). k6 exit 0 이어도 회차를 무효로 둔다
    start_ms="$end_ms"
    [ "$K6RC" != "0" ] || K6RC=1
    echo "run_experiment: 경고 — 회차 k6 가 일시정지 상태(부하 직전)에 오지 못하고 끝났다 (k6 exit $K6RC) — 샘플 없이 회차를 무효로 남긴다" >&2
  fi
  stop_ms="$(now_ms)"
  R_START="$(ms_iso "$start_ms")"
  R_END="$(ms_iso "$end_ms")"
  EXCL_START_S="$(ms_to_s "$(( start_ms - call_ms ))")"
  EXCL_END_S="$(ms_to_s "$(( stop_ms - end_ms ))")"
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
      "${P_VUS:-null}" "$(json_str "$P_DURATION")" "$(json_str "$P_WARMUP")" \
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
    printf '  "app_env": {"RANKING_SOURCE": %s, "RANKING_REFRESH_MS": %s},\n' "$(json_str "$RANKING_SOURCE")" "$(json_str "$RANKING_REFRESH_MS")"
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
      "app-1 · app-2: $([ "$APPS_RECREATED" = "1" ] && echo "REDIS_ENABLED=$REDIS_ENABLED · RANKING_SOURCE=$RANKING_SOURCE${RANKING_REFRESH_MS:+ · RANKING_REFRESH_MS=$RANKING_REFRESH_MS}" || echo "재생성 전에 멈춤")"
    echo "  되돌리는 명령 (base 설정 · .env 의 REDIS_ENABLED · RANKING_SOURCE 기본 live — 셸에 RANKING_SOURCE · RANKING_REFRESH_MS 가 없을 때):"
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
  # VUS · SMOKE_VUS · URL 은 read 만 쓴다 (혼합 워밍업은 mixed_1561.js 랭킹만 모드 — 회차와 같은 랭킹 도착률).
  #   P_VUS 가 비면 manifest params.vus 는 null (VU 고정 시나리오가 없다 — 랭킹도 고정 도착률, FIX-MIXED-READRATE Q7)
  P_VUS=""
  P_URL=""
else
  [[ "$P_VUS" =~ ^[1-9][0-9]*$ ]] || refuse "VU 수 '$P_VUS' 는 양의 정수여야 한다"
fi
# 랭킹만 모드는 혼합 워밍업에만 -e 로 넘긴다 — k6 run 은 시스템 환경변수도 __ENV 로 읽으므로 호출 환경 값을 지운다
unset RANKING_ONLY

# 적용 목록 — 기준 목록 + 이번 ID 의 적용물 (위치 · 존재 · 이중 적용 · conf 수 검사)
APPLIES="$(resolve_applies "$BASE" "$ID")" || refuse "적용 목록을 풀 수 없다 (--base $BASE · ID $ID)"
PG_CONF_SEL="base"
ENV_APPLY=""
APPLIES_JSON=""
SQL_APPLIES=()
while IFS='|' read -r a_path a_kind a_src; do
  [ -n "$a_path" ] || continue
  a_sha="$(sha256sum -- "$ROOT_DIR/perf/$a_path" | cut -d' ' -f1)"
  APPLIES_JSON="$APPLIES_JSON${APPLIES_JSON:+, }{\"path\": $(json_str "$a_path"), \"kind\": \"$a_kind\", \"source\": \"$a_src\", \"sha256\": \"$a_sha\"}"
  case "$a_kind" in
    conf)
      PG_CONF_SEL="${a_path#pg/}"
      PG_CONF_SEL="${PG_CONF_SEL%.conf}"
      ;;
    env) ENV_APPLY="$a_path" ;;
    *) SQL_APPLIES+=("$a_path") ;;
  esac
done <<<"$APPLIES"

# 앱 랭킹 경로 실효값 — 적용 목록의 env 에서만 정한다 (호출 셸의 RANKING_SOURCE · RANKING_REFRESH_MS 는 쓰지 않는다 — PG_CONF 와 같다).
#   env 가 없으면 live · 빈 값 (override 기본값과 같다 — E0 ~ E4 기준선 그대로). 값은 resolve_applies(check_env_apply)가 이미 검사했다
RANKING_SOURCE="live"
RANKING_REFRESH_MS=""
if [ -n "$ENV_APPLY" ]; then
  RANKING_SOURCE="$(env_apply_get "$ENV_APPLY" RANKING_SOURCE)"
  RANKING_SOURCE="${RANKING_SOURCE:-live}"
  RANKING_REFRESH_MS="$(env_apply_get "$ENV_APPLY" RANKING_REFRESH_MS)"
fi
case "$RANKING_SOURCE" in
  mv) EXPLAIN_SQL="$EXPLAIN_SQL_MV" ;;
  agg) EXPLAIN_SQL="$EXPLAIN_SQL_AGG" ;;
  *) EXPLAIN_SQL="$EXPLAIN_SQL_LIVE" ;;
esac

for cmd in docker k6 git sha256sum curl; do
  command -v "$cmd" >/dev/null 2>&1 || refuse "$cmd 가 없다"
done

# mixed 구성 — mixed_1561.js 에 넘기는 -e 인자. MIXED_CONF_ARGS = SMOKE=1 · 호출 환경에 값이 있는 MIXED_ENV
#   (회차와 혼합 워밍업이 같이 쓴다 — 워밍업 랭킹 도착률 = 회차 랭킹 도착률), MIXED_E_ARGS = 회차 부하 시간 + MIXED_CONF_ARGS.
#   없어진 RANKING_VUS 가 호출 환경에 있으면 그대로 넘겨 초기화 거부로 시작을 거부한다 (k6 inspect 는 시스템 환경변수를 읽지 않는다).
#   초기화 검사(유저 구간 · 회차 투표 상한 · 형식)를 시작 전에 k6 inspect 로 확인한다
MIXED_CONF_ARGS=()
MIXED_E_ARGS=()
if [ "$TEST" = "mixed" ]; then
  if [ "$SMOKE" = "1" ]; then MIXED_CONF_ARGS+=(-e SMOKE=1); fi
  for v in "${MIXED_ENV[@]}" RANKING_VUS; do
    if [ -n "${!v:-}" ]; then MIXED_CONF_ARGS+=(-e "$v=${!v}"); fi
  done
  MIXED_E_ARGS=(-e "DURATION=$P_DURATION" ${MIXED_CONF_ARGS[@]+"${MIXED_CONF_ARGS[@]}"})
  if ! INSPECT_OUT="$(k6_at_root inspect "${MIXED_E_ARGS[@]}" "$MIXED_JS" 2>&1)"; then
    refuse "혼합 구성을 쓸 수 없다 ($MIXED_JS 초기화 거부) — $(printf '%s' "$INSPECT_OUT" | tr -d '\r' | grep -oE 'mixed_1561: [^"\\]*' | head -n 1 || true)"
  fi
fi

# 본 측정 거부 사유 — k6 버전 · 커밋 안 된 변경 · kbo-* 외 실행 중 컨테이너 · 카드. 사유를 모두 모아 사유마다 '거부:' 줄 하나로 낸다.
#   smoke 는 앞의 셋을 경고만 하고(manifest k6_version · git.status · running_containers 에 남는다) 카드는 확인하지 않는다
REFUSALS=()
# k6 버전 — `k6 version` 첫 줄이 고정 버전(lib.sh K6_VERSION_PIN)이 아니면 거부 (FIX-MIXED-CALIB). 같은 줄을 manifest k6_version 에 남긴다
K6_VERSION="$(k6 version 2>&1 | head -n 1 | tr -d '\r' || true)"
if ! k6_version_ok "$K6_VERSION"; then
  if [ "$SMOKE" = "1" ]; then
    echo "run_experiment: 경고 — k6 버전 '$K6_VERSION' 이 고정 버전 v$K6_VERSION_PIN (perf/scripts/lib.sh K6_VERSION_PIN) 과 다르다 (--smoke 라 계속한다, manifest k6_version 에 남긴다)" >&2
  else
    REFUSALS+=("k6 버전 '$K6_VERSION' 이 고정 버전 v$K6_VERSION_PIN (perf/scripts/lib.sh K6_VERSION_PIN) 과 다르다 — k6 v$K6_VERSION_PIN 을 설치한 뒤 다시 실행한다")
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

# PG_CONF · REDIS_ENABLED · RANKING_SOURCE · RANKING_REFRESH_MS 는 이 실행이 정한 값으로 모든 compose.sh 호출에 넘긴다
#   (자원 제한은 호출한 셸 그대로)
export PG_CONF="$PG_CONF_SEL"
export REDIS_ENABLED
export RANKING_SOURCE RANKING_REFRESH_MS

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
REDIS_ENV_JSON=""
REDIS_INIT_JSON=""
FLUSH=""
APPS_STARTED_JSON=""
PG_STARTED=""
RUNNING_JSON=""
RUNS_JSON=""
# 회차 k6 (백그라운드 — measure_k6) 의 pid. 도는 중에 끝나면 trap 이 끝낸다 (일시정지한 k6 가 남지 않게)
K6_PID=""

on_exit() {
  local rc=$?
  set +e
  if [ -n "$K6_PID" ]; then
    kill "$K6_PID" 2>/dev/null
    wait "$K6_PID" 2>/dev/null
    K6_PID=""
  fi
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

# container_env_of <컨테이너> <키> — Config.Env 의 값 (키가 없으면 "(없음)")
container_env_of() {
  local v
  v="$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$1" 2>/dev/null | tr -d '\r' \
    | awk -v k="$2=" 'index($0, k) == 1 { print substr($0, length(k) + 1); found = 1; exit } END { if (!found) print "(없음)" }' || true)"
  printf '%s' "$v"
}

# check_app_ranking_env — 두 앱 컨테이너의 RANKING_SOURCE · RANKING_REFRESH_MS(Config.Env)가 이 실행의 실효값과 같고,
#   컨테이너 시작 뒤 기동 로그에 실효값 줄(voteService.init — 'RANKING_SOURCE=<v> RANKING_REFRESH_MS=<v|->')이 있는지 확인한다.
#   어긋나면 die (REDIS_ENABLED 확인과 같은 자리 — mixed 는 회차마다)
check_app_ranking_env() {
  local c app st src ms startn bad="" want_line
  want_line="RANKING_SOURCE=$RANKING_SOURCE RANKING_REFRESH_MS=${RANKING_REFRESH_MS:--}"
  for c in "${APP_CONTAINERS[@]}"; do
    app="${c#kbo-}"
    st="$(started_of "$c")"
    src="$(container_env_of "$c" RANKING_SOURCE)"
    ms="$(container_env_of "$c" RANKING_REFRESH_MS)"
    startn="$(docker logs --since "$st" "$c" 2>&1 | tr -d '\r' | grep -cF -- "$want_line" || true)"
    [ "$src" = "$RANKING_SOURCE" ] || bad="$bad $app env RANKING_SOURCE=$src;"
    [ "$ms" = "$RANKING_REFRESH_MS" ] || bad="$bad $app env RANKING_REFRESH_MS=$ms;"
    [ "${startn:-0}" != "0" ] || bad="$bad $app 기동 로그에 '$want_line' 없음;"
  done
  [ -z "$bad" ] || die "앱 랭킹 경로 확인 실패 (기대 $want_line) —$bad"
  echo "[앱] $want_line (env · 기동 로그 일치)"
}

# save_refresh_log <회차 디렉터리> <회차 시작 ISO> <회차 끝 ISO> — (RANKING_SOURCE=mv 일 때만) 회차 구간 두 앱 로그의
#   '[ranking-refresh]' 줄을 <회차 디렉터리>/refresh_log.txt 로 남긴다 (줄 앞에 'app-1 ' · 'app-2 '). 줄이 없어도 파일은 만든다.
#   로그를 읽지 못하면 경고만 한다 (회차 판정에 넣지 않는다)
save_refresh_log() {
  local f="$ROOT_DIR/$1/refresh_log.txt" c app
  [ "$RANKING_SOURCE" = "mv" ] || return 0
  : >"$f"
  for c in "${APP_CONTAINERS[@]}"; do
    app="${c#kbo-}"
    if ! docker logs --since "$2" --until "$3" "$c" >"$f.$app" 2>&1; then
      echo "run_experiment: 경고 — $c 로그를 읽지 못했다 ($1/refresh_log.txt 가 비어 있을 수 있다)" >&2
    fi
    tr -d '\r' <"$f.$app" | grep -F -- "$REFRESH_LOG_MARK" | sed "s/^/$app /" >>"$f" || true
    rm -f -- "$f.$app"
  done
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
  RESET_SECONDS="$(ms_to_s "$(( $(now_ms) - t_reset ))")"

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
  echo "[앱] app-1 · app-2 를 REDIS_ENABLED=$REDIS_ENABLED · RANKING_SOURCE=$RANKING_SOURCE${RANKING_REFRESH_MS:+ · RANKING_REFRESH_MS=$RANKING_REFRESH_MS} 로 재생성"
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
  check_app_ranking_env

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

# pre_measure — pg_stat_statements 초기화 → 워밍업 (집계 구간 밖 — 일시정지 없이 그대로 돈다).
#   read = ranking.js · P_VUS. mixed = mixed_1561.js 랭킹만 모드(RANKING_ONLY=1 — 회차와 같은 랭킹 도착률 · VU, 투표 없음)
pre_measure() {
  local wrc=0
  STEP="pg_stat_statements 초기화"
  psql_do "$MEASURE_DB" "SELECT pg_stat_statements_reset()" >/dev/null || die "pg_stat_statements_reset 실패"

  STEP="워밍업"
  if [[ "$P_WARMUP" =~ ^0+(ms|s|m|h)?$ ]]; then
    echo "[워밍업] 건너뜀 (WARMUP=$P_WARMUP)"
  else
    if [ "$TEST" = "mixed" ]; then
      K6_ARGS=(-e "DURATION=$P_WARMUP" -e RANKING_ONLY=1 ${MIXED_CONF_ARGS[@]+"${MIXED_CONF_ARGS[@]}"} "$MIXED_JS")
      echo "[워밍업] $P_WARMUP · $MIXED_JS 랭킹만 (RANKING_ONLY=1 — 회차와 같은 랭킹 도착률, 투표 없음)"
    else
      read_k6_args "$P_WARMUP"
      echo "[워밍업] $P_WARMUP · VUS=$P_VUS"
    fi
    k6_at_root run -q "${K6_ARGS[@]}" || wrc=$?
    [ "$wrc" = "0" ] || echo "run_experiment: 경고 — 워밍업 k6 exit $wrc" >&2
  fi
}

# prepare_measure [first] — 준비(prepare_state) → PG 정보 → manifest(running) → pg_stat_statements 초기화 → 워밍업.
#   first 면 실행 환경(images · resources · running_containers)도 모은다 — 실험 시작 때 한 번 (k6_version 은 사전 검사가 읽은 줄)
prepare_measure() {
  prepare_state
  STEP="manifest"
  load_pg_info
  if [ "${1:-}" = "first" ]; then
    IMAGES_JSON="$(images_json)"
    RESOURCES_JSON="$(resources_json)"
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
echo "[시작] 적용: $(printf '%s' "$APPLIES" | cut -d'|' -f1 | paste -sd' ' - | sed 's/^$/(없음)/') · PG_CONF=$PG_CONF_SEL · REDIS_ENABLED=$REDIS_ENABLED · RANKING_SOURCE=$RANKING_SOURCE${RANKING_REFRESH_MS:+ · RANKING_REFRESH_MS=$RANKING_REFRESH_MS}${P_VUS:+ · VUS=$P_VUS} · DURATION=$P_DURATION · WARMUP=$P_WARMUP"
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
  # 이 줄의 형식(`[회차 n] k6 `)은 fixcalib_run.sh 경계 실행이 잠금을 거는 기준이다 — 바꾸지 않는다
  echo "[회차 $n] k6 $P_DURATION · $([ "$TEST" = "mixed" ] && echo "mixed (1561 투표 수 $V_START 에서 시작)" || echo "VUS=$P_VUS")"
  # 회차 집계 구간 = k6 부하 구간 (R_START · R_END · 샘플러 — measure_k6)
  load_k6_args "$RUN_DIR/k6_summary.json"
  measure_k6 "${K6_ARGS[@]}"
  psql_stdin "$MEASURE_DB" --csv <"$ROOT_DIR/$SNAPSHOT_SQL" >"$ROOT_DIR/$RUN_DIR/pgss.csv" || die "회차 $n pg_stat_statements 덤프 실패"
  printf '%s\n' "$PG_STAT_IO_SQL" | psql_stdin "$MEASURE_DB" --csv >"$ROOT_DIR/$RUN_DIR/pg_stat_io.csv" || die "회차 $n pg_stat_io 덤프 실패"
  save_refresh_log "$RUN_DIR" "$R_START" "$R_END"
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
  RUN_JSON="{\"n\": $n, \"started_at\": $(json_str "$R_START"), \"ended_at\": $(json_str "$R_END"), \"excluded_start_s\": $EXCL_START_S, \"excluded_end_s\": $EXCL_END_S"
  RUN_JSON="$RUN_JSON, \"k6_exit\": $K6RC, \"ranking_failed_rate\": ${FAIL_RATE:-null}"

  if [ "$TEST" = "mixed" ]; then
    # 성공 투표 수 = 요약의 부하 투표 201 수 · 측정 투표 201 수 (요약이 있는데 값이 없으면 0, 요약이 없으면 null)
    LOAD_OK="" PROBE_OK="" DROPPED="" VOTE_DROPPED="" RANK_DROPPED="" OUT_OF_RANGE=""
    if [ -f "$SUMMARY_F" ]; then
      LOAD_OK="$(k6_value_of "$SUMMARY_F" vote_status 201)"
      PROBE_OK="$(k6_value_of "$SUMMARY_F" reflect_lag votes_created)"
      DROPPED="$(k6_value_of "$SUMMARY_F" - dropped_iterations)"
      VOTE_DROPPED="$(k6_value_of "$SUMMARY_F" - vote_dropped_iterations)"
      RANK_DROPPED="$(k6_value_of "$SUMMARY_F" - ranking_dropped_iterations)"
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
    # dropped_iterations = k6 합계, vote_ · ranking_dropped_iterations = 시나리오별 (FIX-MIXED-READRATE — 랭킹도 고정 도착률)
    RUN_JSON="$RUN_JSON, \"dropped_iterations\": ${DROPPED:-null}, \"vote_dropped_iterations\": ${VOTE_DROPPED:-null}"
    RUN_JSON="$RUN_JSON, \"ranking_dropped_iterations\": ${RANK_DROPPED:-null}, \"load_out_of_range\": ${OUT_OF_RANGE:-null}"
    if [[ "$VOTE_DROPPED" =~ ^[1-9][0-9]*$ ]]; then
      echo "run_experiment: 경고 — 회차 $n 투표 시나리오가 반복 ${VOTE_DROPPED}개를 시작하지 못했다 (manifest runs[].vote_dropped_iterations — 도착률을 처리하지 못함. 회차 유효 판정에는 넣지 않는다)" >&2
    fi
    if [[ "$RANK_DROPPED" =~ ^[1-9][0-9]*$ ]]; then
      echo "run_experiment: 경고 — 회차 $n 랭킹 시나리오가 반복 ${RANK_DROPPED}개를 시작하지 못했다 (manifest runs[].ranking_dropped_iterations — 도착률을 처리하지 못함. 회차 유효 판정에는 넣지 않는다)" >&2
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
  echo "[회차 $n] k6 exit=$K6RC · 구간 $R_START ~ $R_END (뺀 시간 시작 ${EXCL_START_S}s · 끝 ${EXCL_END_S}s) · ranking_failed_rate=${FAIL_RATE:-null}$([ "$TEST" = "mixed" ] && echo " · vote_failed_rate=${VOTE_FAIL_RATE:-null} · 1561 $V_START → $V_END") · health $H_BEFORE → $H_AFTER · valid=$VALID · lock_wait=$LOCK_WAIT"
done

# ──────────────────────────────────────────────
# EXPLAIN → 완료
# ──────────────────────────────────────────────
STEP="EXPLAIN"
echo "[EXPLAIN] $EXPLAIN_SQL (RANKING_SOURCE=$RANKING_SOURCE)"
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
