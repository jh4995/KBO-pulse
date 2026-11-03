#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-2 인수 검사 — 설정 파일 · 자원 제한의 실제 반영 (명세표 행 R1–R14, R8b)
#
# 사용법:  bash perf/checks/prep2_pg_runtime.sh
# 전제:    perf/.experiment.lock 이 없다. docker 데몬이 응답한다. 저장소 루트에 .env 가 있다.
#          셸에 COMPOSE_FILE 이 없다. node · curl 이 있다.
# 환경변수 (기본값):
#   PG_USER=kbo_user           컨테이너 안 psql 사용자 (superuser — pg_settings.sourcefile 조회)
#   APP_URL=http://localhost   nginx 주소 (/check/db)
#   APP_WAIT=60                앱이 /check/db 200 을 낼 때까지 기다리는 최대 시간(초)
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 주의: 컨테이너를 재생성한다 (볼륨은 유지). 순서:
#         R1–R2   기본 구성 (docker compose up)
#         R3–R10  override + base (compose.sh up, PG_CONF · 제한 환경변수 미설정)
#         R11–R12 override + 시험용 conf (fixtures/prep2_probe.conf → perf/pg/_prep2_probe.conf)
#         R13–R14 override + base 복원
#       정상 종료 시 override + base 구성으로 남는다.
#       끝나면 perf/pg/_prep2_probe.conf 가 남지 않고, postgres 가 시험용 설정으로 남지 않는다
#       (중간에 실패해도 trap 이 base 복원을 시도한 뒤 지운다. 복원 실패로 postgres 가 아직 그 파일을
#        마운트하고 있으면 파일을 지우지 않고 경고한다 — 지우면 다음 기동 때 docker 가 그 경로에 디렉터리를 만든다).
#       compose.sh 는 `bash perf/scripts/compose.sh …` 로 호출하고, PG_CONF 와 자원 제한 환경변수 6개를 지운 뒤
#       행이 정한 값만 넣는다. compose.sh 가 실패하면 전제 실패가 아니라 그 행의 실패로 적는다.
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
LOCK_FILE="$ROOT_DIR/perf/.experiment.lock"
COMPOSE_SH="$ROOT_DIR/perf/scripts/compose.sh"
PG_DIR="$ROOT_DIR/perf/pg"
FIXTURE="$SCRIPT_DIR/fixtures/prep2_probe.conf"
PROBE_ID="_prep2_probe"
PROBE_FILE="$PG_DIR/$PROBE_ID.conf"

PG_USER="${PG_USER:-kbo_user}"
APP_URL="${APP_URL:-http://localhost}"
APP_WAIT="${APP_WAIT:-60}"

# base.conf 의 값 = 기본 구성의 -c 값 (요구사항 2)
BASE_SB="128MB"
BASE_PRELOAD="pg_stat_statements"
BASE_TRACK="all"
BASE_LOGSTMT="none"

# 기본값 (계획 §1 · 오케스트레이션 결정) — "컨테이너 NanoCpus Memory"
EXPECTED_LIMITS=(
  "kbo-postgres 2000000000 2147483648"
  "kbo-app-1 1000000000 536870912"
  "kbo-app-2 1000000000 536870912"
  "kbo-redis 1000000000 536870912"
)
CONTAINERS=(kbo-postgres kbo-app-1 kbo-app-2 kbo-redis)
UP_SERVICES=(postgres redis app-1 app-2 nginx)

# compose.sh 호출 전에 지우는 환경변수 (PG_CONF + 자원 제한 6개)
CLEAR_VARS=(PG_CONF PG_CPUS PG_MEM APP_CPUS APP_MEM REDIS_CPUS REDIS_MEM)

# ──────────────────────────────────────────────
# 정리 (trap) — 시험용 conf 로 바꾼 postgres 를 base 로 되돌리고, 이 스크립트가 만든 probe 파일만 지운다
# ──────────────────────────────────────────────
WORK_DIR="$(mktemp -d)"
CREATED_PROBE=0
PROBE_ACTIVE=0

# probe_mounted — kbo-postgres 가 probe 파일을 마운트하고 있으면 0
probe_mounted() {
  docker inspect -f '{{range .Mounts}}{{.Source}}{{"\n"}}{{end}}' kbo-postgres 2>/dev/null | grep -qF "$PROBE_ID.conf"
}

cleanup() {
  local rc=$?
  if [ "$PROBE_ACTIVE" = "1" ]; then
    echo "[정리] postgres 를 PG_CONF=base 로 되돌린다" >&2
    run_compose_sh cleanup PG_CONF=base -- up -d --wait postgres || true
    if [ "$(cat "$WORK_DIR/cleanup.rc" 2>/dev/null || echo 1)" != "0" ]; then
      echo "[정리] 경고: base 복원 실패 — $(err_of cleanup)" >&2
    fi
  fi
  if [ "$CREATED_PROBE" = "1" ] && [ -f "$PROBE_FILE" ]; then
    if probe_mounted; then
      echo "[정리] 경고: kbo-postgres 가 아직 $PROBE_FILE 을 마운트하고 있어 지우지 않는다 — 수동으로 base 로 되돌린 뒤 지운다" >&2
      rc=1
    else
      rm -f "$PROBE_FILE"
    fi
  fi
  rm -rf "$WORK_DIR"
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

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

# run_compose_sh <이름> [env 할당...] -- <compose.sh 인자...>
#   stdout+stderr → $WORK_DIR/<이름>.err, 종료 코드 → <이름>.rc
run_compose_sh() {
  local name="$1"; shift
  local assigns=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do assigns+=("$1"); shift; done
  shift
  local unset_args=()
  local v
  for v in "${CLEAR_VARS[@]}"; do unset_args+=("-u" "$v"); done
  local rc=0
  (cd "$ROOT_DIR" && env "${unset_args[@]}" ${assigns[@]+"${assigns[@]}"} bash "$COMPOSE_SH" "$@") \
    >"$WORK_DIR/$name.err" 2>&1 || rc=$?
  echo "$rc" >"$WORK_DIR/$name.rc"
}
rc_of() { cat "$WORK_DIR/$1.rc"; }
err_of() { tr -d '\r' <"$WORK_DIR/$1.err" | tail -5 | tr '\n' ' ' | cut -c1-240; }

# psql_q <sql> — 컨테이너 안 psql (DB postgres), 결과만 (줄바꿈 → ';'). 실패하면 "ERR:<메시지>"
psql_q() {
  local out
  if out="$(cd "$ROOT_DIR" && docker compose exec -T postgres \
      psql -v ON_ERROR_STOP=1 -U "$PG_USER" -d postgres -tA -F '|' -c "$1" 2>&1)"; then
    printf '%s' "$out" | tr -d '\r' | sed '/^$/d' | paste -sd';' -
  else
    printf 'ERR:%s' "$(printf '%s' "$out" | tr -d '\r' | tr '\n' ' ' | cut -c1-160)"
  fi
}

# setting_row <name> — "setting|source|sourcefile basename"
setting_row() {
  local row
  row="$(psql_q "SELECT setting, source, COALESCE(sourcefile, '') FROM pg_settings WHERE name = '$1'")"
  case "$row" in
    ERR:*) printf '%s' "$row"; return 0 ;;
  esac
  local setting source file
  IFS='|' read -r setting source file <<<"$row"
  printf '%s|%s|%s' "$setting" "$source" "${file##*/}"
}

# show <name> — SHOW 결과
show() { psql_q "SHOW $1"; }

# pg_snapshot <파일> — pg_settings(name, setting) 전체를 파일로
pg_snapshot() {
  (cd "$ROOT_DIR" && docker compose exec -T postgres \
    psql -v ON_ERROR_STOP=1 -U "$PG_USER" -d postgres -tA -F '|' \
    -c "SELECT name, setting FROM pg_settings ORDER BY name") 2>/dev/null | tr -d '\r' | sed '/^$/d' >"$1" || true
}

# limits_of <컨테이너> — "NanoCpus CpuQuota Memory MemorySwap" (없으면 "없음")
limits_of() {
  docker inspect -f '{{.HostConfig.NanoCpus}} {{.HostConfig.CpuQuota}} {{.HostConfig.Memory}} {{.HostConfig.MemorySwap}}' "$1" 2>/dev/null \
    | tr -d '\r' || echo "없음"
}

# wait_apps — /check/db 에서 app-1 · app-2 둘 다 200 을 볼 때까지 (최대 APP_WAIT 초). 판정은 하지 않는다
wait_apps() {
  local deadline=$((SECONDS + APP_WAIT)) seen1=0 seen2=0 resp status inst
  while [ "$SECONDS" -lt "$deadline" ]; do
    resp="$(curl -s -i --max-time 5 "$APP_URL/check/db" 2>/dev/null | tr -d '\r' || true)"
    status="$(printf '%s\n' "$resp" | head -n 1 | awk '{print $2}' || true)"
    inst="$(printf '%s' "$resp" | grep -oE '"instance":"[^"]*"' | head -n 1 | sed 's/.*:"\(.*\)"/\1/' || true)"
    if [ "$status" = "200" ]; then
      [ "$inst" = "app-1" ] && seen1=1
      [ "$inst" = "app-2" ] && seen2=1
      if [ "$seen1" = "1" ] && [ "$seen2" = "1" ]; then return 0; fi
    fi
    sleep 1
  done
  return 0
}

# check_db_6 — GET /check/db 6회. "통과여부<TAB>요약" 을 출력 (통과여부 = ok | ng)
check_db_6() {
  local statuses=() instances=() okcount=0 resp status inst i
  for i in 1 2 3 4 5 6; do
    resp="$(curl -s -i --max-time 10 "$APP_URL/check/db" 2>/dev/null | tr -d '\r' || true)"
    status="$(printf '%s\n' "$resp" | head -n 1 | awk '{print $2}' || true)"
    inst="$(printf '%s' "$resp" | grep -oE '"instance":"[^"]*"' | head -n 1 | sed 's/.*:"\(.*\)"/\1/' || true)"
    statuses+=("${status:-없음}")
    instances+=("${inst:-없음}")
    printf '%s' "$resp" | grep -qF '"status":"ok"' && okcount=$((okcount + 1))
  done
  local all200=1 s
  for s in "${statuses[@]}"; do [ "$s" = "200" ] || all200=0; done
  local has1=0 has2=0
  printf '%s\n' "${instances[@]}" | grep -qx app-1 && has1=1
  printf '%s\n' "${instances[@]}" | grep -qx app-2 && has2=1
  local verdict=ng
  if [ "$all200" = "1" ] && [ "$okcount" = "6" ] && [ "$has1" = "1" ] && [ "$has2" = "1" ]; then verdict=ok; fi
  printf '%s\tstatus=%s · status ok %s/6 · instance=%s' "$verdict" "${statuses[*]}" "$okcount" "${instances[*]}"
}

# ──────────────────────────────────────────────
# 전제
# ──────────────────────────────────────────────
if [ -e "$LOCK_FILE" ]; then
  echo "[전제] 측정 lock 이 있습니다 ($LOCK_FILE) — 측정 중에는 검사하지 않는다" >&2
  exit 2
fi
if ! docker info >/dev/null 2>&1; then
  echo "[전제] docker 데몬이 응답하지 않습니다" >&2
  exit 2
fi
if [ ! -f "$ROOT_DIR/.env" ]; then
  echo "[전제] $ROOT_DIR/.env 가 없습니다" >&2
  exit 2
fi
if [ -n "${COMPOSE_FILE:-}" ]; then
  echo "[전제] 셸에 COMPOSE_FILE=$COMPOSE_FILE 이 있습니다 — 기본 구성(행 R1 · R2)을 판정할 수 없다" >&2
  exit 2
fi
for cmd in node curl; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "[전제] $cmd 가 없습니다" >&2
    exit 2
  fi
done
if [ ! -f "$FIXTURE" ]; then
  echo "[전제] fixture 가 없습니다 ($FIXTURE)" >&2
  exit 2
fi
PROBE_SB="$(sed -nE 's/^[[:space:]]*shared_buffers[[:space:]]*=[[:space:]]*([^[:space:]#]+).*/\1/p' "$FIXTURE" | tr -d "'\"\r" | tail -n 1)"
if [ -z "$PROBE_SB" ] || [ "$PROBE_SB" = "$BASE_SB" ]; then
  echo "[전제] fixture 의 shared_buffers='${PROBE_SB}' 가 비었거나 base 값($BASE_SB)과 같다 — 행 R11 이 빈 통과가 된다" >&2
  exit 2
fi
if [ -e "$PROBE_FILE" ]; then
  echo "[전제] $PROBE_FILE 이 이미 있습니다 — 이 스크립트가 만든 것이 아니므로 지우지 않는다" >&2
  exit 2
fi

# ──────────────────────────────────────────────
# 행 R1: 기본 구성의 postgres 는 커맨드라인 설정으로 뜬다
# ──────────────────────────────────────────────
RC1=0
(cd "$ROOT_DIR" && docker compose up -d --wait "${UP_SERVICES[@]}") >"$WORK_DIR/r1.log" 2>&1 || RC1=$?
SB1="$(setting_row shared_buffers)"
SHOW1="$(show shared_buffers)"
if [ "$RC1" = "0" ] && [ "$SHOW1" = "$BASE_SB" ] && [ "$(printf '%s' "$SB1" | cut -d'|' -f2)" = "command line" ]; then
  pass R1 "docker compose up exit=0 · SHOW shared_buffers=$SHOW1 · source=command line"
else
  fail R1 "기본 구성의 커맨드라인 설정" \
    "docker compose up exit=0 · SHOW shared_buffers=$BASE_SB · source=command line" \
    "up exit=$RC1 · SHOW shared_buffers=$SHOW1 · setting|source|file=$SB1"
  tr -d '\r' <"$WORK_DIR/r1.log" | tail -5 | sed 's/^/        | /'
fi

# 행 R7 기준 — 기본 구성의 pg_settings
SNAP_BASE="$WORK_DIR/settings_default.txt"
pg_snapshot "$SNAP_BASE"

# ──────────────────────────────────────────────
# 행 R2: 기본 구성의 네 컨테이너에는 자원 제한이 없다
# ──────────────────────────────────────────────
PROBLEMS2=()
for c in "${CONTAINERS[@]}"; do
  got="$(limits_of "$c")"
  [ "$got" = "0 0 0 0" ] || PROBLEMS2+=("$c=$got")
done
if [ "${#PROBLEMS2[@]}" = "0" ]; then
  pass R2 "네 컨테이너 NanoCpus · CpuQuota · Memory · MemorySwap 모두 0"
else
  fail R2 "기본 구성 무제한" \
    "네 컨테이너 NanoCpus=0 · CpuQuota=0 · Memory=0 · MemorySwap=0" \
    "(NanoCpus CpuQuota Memory MemorySwap) ${PROBLEMS2[*]}"
fi

# ──────────────────────────────────────────────
# 행 R3: override 에서 PG_CONF 미지정이면 shared_buffers 는 128MB
# ──────────────────────────────────────────────
run_compose_sh r3 -- up -d --wait "${UP_SERVICES[@]}"
RC3="$(rc_of r3)"
SHOW3="$(show shared_buffers)"
if [ "$RC3" = "0" ] && [ "$SHOW3" = "$BASE_SB" ]; then
  pass R3 "compose.sh up exit=0 · SHOW shared_buffers=$SHOW3"
else
  fail R3 "override + PG_CONF 미지정" \
    "compose.sh up exit=0 · SHOW shared_buffers=$BASE_SB" \
    "compose.sh up exit=$RC3 · stderr: $(err_of r3) · SHOW shared_buffers=$SHOW3"
fi
R3_NOTE="R3 의 compose.sh up exit=$RC3"

# ──────────────────────────────────────────────
# 행 R4: override postgres 커맨드라인에 실험 설정 -c 가 없다
# ──────────────────────────────────────────────
CMD4="$(docker inspect -f '{{json .Config.Cmd}}' kbo-postgres 2>/dev/null | tr -d '\r' || echo '[]')"
P4="$(printf '%s' "$CMD4" | node -e '
const cmd = JSON.parse(require("fs").readFileSync(0, "utf8")) || [];
const out = [];
for (const a of cmd) {
  for (const w of ["shared_buffers", "shared_preload_libraries", "pg_stat_statements", "log_statement"]) {
    if (String(a).includes(w)) out.push("인자에 " + w + ": " + a);
  }
}
const opts = [];
cmd.forEach((a, i) => {
  if (a === "-c") opts.push(String(cmd[i + 1]));
  else if (/^-c./.test(a)) opts.push(a.slice(2));
  else if (/^--[A-Za-z_.-]+=/.test(a)) opts.push(a.slice(2));
});
if (opts.length !== 1 || !/^config[_-]file=/.test(opts[0])) out.push("설정 옵션=" + JSON.stringify(opts));
if (out.length) console.log(out.join("; "));
' 2>&1 || echo "판정 스크립트 오류")"
if [ -z "$P4" ]; then
  pass R4 "Cmd=$CMD4 — 설정 옵션은 config_file 하나"
else
  fail R4 "커맨드라인에 실험 설정 없음" \
    "Cmd 에 shared_buffers · shared_preload_libraries · pg_stat_statements · log_statement 0 · -c 뒤 값은 config_file=… 하나" \
    "Cmd=$CMD4 · $P4"
fi

# ──────────────────────────────────────────────
# 행 R5: base 의 나머지 세 설정은 현재 값과 같다
# ──────────────────────────────────────────────
PRELOAD5="$(show shared_preload_libraries)"
TRACK5="$(show pg_stat_statements.track)"
LOG5="$(show log_statement)"
if [ "$RC3" = "0" ] && [ "$PRELOAD5" = "$BASE_PRELOAD" ] && [ "$TRACK5" = "$BASE_TRACK" ] && [ "$LOG5" = "$BASE_LOGSTMT" ]; then
  pass R5 "preload=$PRELOAD5 · track=$TRACK5 · log_statement=$LOG5"
else
  fail R5 "base 의 나머지 세 설정" \
    "R3 의 compose.sh up exit=0 · shared_preload_libraries=$BASE_PRELOAD · pg_stat_statements.track=$BASE_TRACK · log_statement=$BASE_LOGSTMT" \
    "$R3_NOTE · preload=$PRELOAD5 · track=$TRACK5 · log_statement=$LOG5"
fi

# ──────────────────────────────────────────────
# 행 R6: 네 설정이 base.conf 에서 적용된다
# ──────────────────────────────────────────────
PROBLEMS6=()
for name in shared_preload_libraries pg_stat_statements.track shared_buffers log_statement; do
  row="$(setting_row "$name")"
  src="$(printf '%s' "$row" | cut -d'|' -f2)"
  file="$(printf '%s' "$row" | cut -d'|' -f3)"
  if [ "$src" != "configuration file" ] || [ "$file" != "base.conf" ]; then
    PROBLEMS6+=("$name=($row)")
  fi
done
ERR6="$(psql_q "SELECT COUNT(*) FROM pg_file_settings WHERE error IS NOT NULL")"
[ "$ERR6" = "0" ] || PROBLEMS6+=("pg_file_settings error 행=$ERR6")
if [ "${#PROBLEMS6[@]}" = "0" ]; then
  pass R6 "네 설정 source=configuration file · sourcefile=base.conf · pg_file_settings error 0"
else
  fail R6 "네 설정의 출처 base.conf" \
    "네 행 source=configuration file · sourcefile basename=base.conf · pg_file_settings error 행 0" \
    "(setting|source|file) ${PROBLEMS6[*]}"
fi

# ──────────────────────────────────────────────
# 행 R7: base 구성은 기본 구성의 설정을 하나도 바꾸지 않는다
# ──────────────────────────────────────────────
SNAP_OV="$WORK_DIR/settings_override.txt"
pg_snapshot "$SNAP_OV"
N_BASE="$(grep -c '' "$SNAP_BASE" || true)"
N_OV="$(grep -c '' "$SNAP_OV" || true)"
DIFF7="$(awk -F'|' '
  NR == FNR { a[$1] = $0; next }
  { seen[$1] = 1; if (!($1 in a) || a[$1] != $0) d[$1] = 1 }
  END { for (k in a) if (!(k in seen)) d[k] = 1; for (k in d) print k }
' "$SNAP_BASE" "$SNAP_OV" | sort | paste -sd',' -)"
if [ "$N_BASE" -gt 100 ] && [ "$N_OV" -gt 100 ] && [ "$DIFF7" = "config_file" ]; then
  pass R7 "pg_settings ${N_BASE}행 비교 — 값이 다른 name 은 config_file 하나"
else
  fail R7 "기본 구성 대비 설정 불변" \
    "두 조회 모두 pg_settings 100행 초과 · 값이 다른 name = config_file 하나" \
    "기본 ${N_BASE}행 · override ${N_OV}행 · 다른 name=[${DIFF7}]"
  for k in $(printf '%s' "$DIFF7" | tr ',' ' ' | head -c 400); do
    echo "        | $k: 기본=$(grep -m1 "^$k|" "$SNAP_BASE" | cut -d'|' -f2-) override=$(grep -m1 "^$k|" "$SNAP_OV" | cut -d'|' -f2-)"
  done
fi

# ──────────────────────────────────────────────
# 행 R8: 네 컨테이너의 제한이 기본값과 같다
# 행 R8b: 네 컨테이너는 스왑을 쓸 수 없다 (MemorySwap = 기본 메모리 값)
# ──────────────────────────────────────────────
PROBLEMS8=()
PROBLEMS8B=()
for spec in "${EXPECTED_LIMITS[@]}"; do
  read -r c want_cpu want_mem <<<"$spec"
  read -r nano quota mem swap <<<"$(limits_of "$c")"
  if [ "${nano:-}" != "$want_cpu" ] || [ "${mem:-}" != "$want_mem" ]; then
    PROBLEMS8+=("$c NanoCpus=${nano:-없음} Memory=${mem:-없음}")
  fi
  if [ "${swap:-}" != "$want_mem" ] || [ "${mem:-}" != "$want_mem" ]; then
    PROBLEMS8B+=("$c Memory=${mem:-없음} MemorySwap=${swap:-없음}")
  fi
done
if [ "${#PROBLEMS8[@]}" = "0" ]; then
  pass R8 "postgres 2 vCPU · 2GiB / app-1 · app-2 · redis 각 1 vCPU · 512MiB"
else
  fail R8 "네 컨테이너 제한 기본값" \
    "kbo-postgres NanoCpus=2000000000 Memory=2147483648 / kbo-app-1 · kbo-app-2 · kbo-redis NanoCpus=1000000000 Memory=536870912" \
    "${PROBLEMS8[*]}"
fi
if [ "${#PROBLEMS8B[@]}" = "0" ]; then
  pass R8b "네 컨테이너 MemorySwap = Memory (postgres 2147483648 / 나머지 536870912)"
else
  fail R8b "스왑 차단" \
    "네 컨테이너 MemorySwap = Memory = R8 기댓값 (kbo-postgres 2147483648 / kbo-app-1 · kbo-app-2 · kbo-redis 536870912)" \
    "${PROBLEMS8B[*]}"
fi

# ──────────────────────────────────────────────
# 행 R9: override 구성에서 두 앱이 postgres 에 연결된다
# ──────────────────────────────────────────────
wait_apps
IFS=$'\t' read -r V9 S9 <<<"$(check_db_6)"
if [ "$RC3" = "0" ] && [ "$V9" = "ok" ]; then
  pass R9 "GET $APP_URL/check/db 6회 — $S9"
else
  fail R9 "override 구성의 앱 → postgres 연결" \
    "R3 의 compose.sh up exit=0 (override 구성) · 6회 모두 200 · \"status\":\"ok\" · instance 에 app-1 · app-2 둘 다" \
    "$R3_NOTE · $S9"
fi

# ──────────────────────────────────────────────
# 행 R10: override 의 redis 설정은 1학기와 같다
# ──────────────────────────────────────────────
redis_conf() {
  (cd "$ROOT_DIR" && docker compose exec -T redis redis-cli CONFIG GET "$1") 2>/dev/null | tr -d '\r' | sed -n '2p' || true
}
MAXMEM10="$(redis_conf maxmemory)"
POLICY10="$(redis_conf maxmemory-policy)"
AOF10="$(redis_conf appendonly)"
if [ "$RC3" = "0" ] && [ "$MAXMEM10" = "268435456" ] && [ "$POLICY10" = "allkeys-lru" ] && [ "$AOF10" = "no" ]; then
  pass R10 "maxmemory=$MAXMEM10 · maxmemory-policy=$POLICY10 · appendonly=$AOF10"
else
  fail R10 "override 의 redis 설정 불변" \
    "R3 의 compose.sh up exit=0 (override 구성) · maxmemory=268435456 · maxmemory-policy=allkeys-lru · appendonly=no" \
    "$R3_NOTE · maxmemory=${MAXMEM10:-없음} · maxmemory-policy=${POLICY10:-없음} · appendonly=${AOF10:-없음}"
fi

# ──────────────────────────────────────────────
# 행 R11: 시험용 conf 의 값이 base 를 덮는다
# - fixture 를 perf/pg/_prep2_probe.conf 로 복사 (trap 이 지운다)
# ──────────────────────────────────────────────
PREP11=""
if [ -d "$PG_DIR" ]; then
  cp "$FIXTURE" "$PROBE_FILE"
  CREATED_PROBE=1
else
  PREP11="perf/pg 디렉터리 없음 — 시험용 conf 를 복사하지 못함 · "
fi
PROBE_ACTIVE=1
run_compose_sh r11 "PG_CONF=$PROBE_ID" -- up -d --wait postgres
RC11="$(rc_of r11)"
SHOW11="$(show shared_buffers)"
FILE11="$(setting_row shared_buffers | cut -d'|' -f3)"
if [ "$RC11" = "0" ] && [ "$SHOW11" = "$PROBE_SB" ] && [ "$FILE11" = "$PROBE_ID.conf" ]; then
  pass R11 "PG_CONF=$PROBE_ID compose.sh up exit=0 · SHOW shared_buffers=$SHOW11 · sourcefile=$FILE11"
else
  fail R11 "시험용 conf 가 base 를 덮음" \
    "compose.sh up exit=0 · SHOW shared_buffers=$PROBE_SB · sourcefile=$PROBE_ID.conf" \
    "${PREP11}compose.sh up exit=$RC11 · stderr: $(err_of r11) · SHOW shared_buffers=$SHOW11 · sourcefile=${FILE11:-없음}"
fi

# ──────────────────────────────────────────────
# 행 R12: 시험용 conf 에 없는 설정은 base 값이 남는다
# ──────────────────────────────────────────────
PROBLEMS12=()
for pair12 in "shared_preload_libraries=$BASE_PRELOAD" "pg_stat_statements.track=$BASE_TRACK" "log_statement=$BASE_LOGSTMT"; do
  name="${pair12%%=*}"
  want="${pair12#*=}"
  row="$(setting_row "$name")"
  val="$(printf '%s' "$row" | cut -d'|' -f1)"
  file="$(printf '%s' "$row" | cut -d'|' -f3)"
  if [ "$val" != "$want" ] || [ "$file" != "base.conf" ]; then
    PROBLEMS12+=("$name=($row)")
  fi
done
if [ "$RC11" = "0" ] && [ "${#PROBLEMS12[@]}" = "0" ]; then
  pass R12 "preload · track · log_statement 가 base 값 · sourcefile=base.conf"
else
  fail R12 "시험용 conf 밖 설정은 base 값" \
    "R11 의 compose.sh up exit=0 · preload=$BASE_PRELOAD · track=$BASE_TRACK · log_statement=$BASE_LOGSTMT, 셋 다 sourcefile=base.conf" \
    "R11 의 compose.sh up exit=$RC11 · (setting|source|file) ${PROBLEMS12[*]:-문제 없음}"
fi

# ──────────────────────────────────────────────
# 행 R13: 시험용 conf 뒤 base 로 돌아가면 128MB
# ──────────────────────────────────────────────
run_compose_sh r13 PG_CONF=base -- up -d --wait postgres
RC13="$(rc_of r13)"
[ "$RC13" = "0" ] && PROBE_ACTIVE=0
SHOW13="$(show shared_buffers)"
FILE13="$(setting_row shared_buffers | cut -d'|' -f3)"
if [ "$RC13" = "0" ] && [ "$SHOW13" = "$BASE_SB" ] && [ "$FILE13" = "base.conf" ]; then
  pass R13 "PG_CONF=base compose.sh up exit=0 · SHOW shared_buffers=$SHOW13 · sourcefile=$FILE13"
else
  fail R13 "base 복원" \
    "compose.sh up exit=0 · SHOW shared_buffers=$BASE_SB · sourcefile=base.conf" \
    "compose.sh up exit=$RC13 · stderr: $(err_of r13) · SHOW shared_buffers=$SHOW13 · sourcefile=${FILE13:-없음}"
fi

# ──────────────────────────────────────────────
# 행 R14: 검사 끝난 뒤 두 앱이 postgres 에 연결된다
# ──────────────────────────────────────────────
run_compose_sh r14 -- restart app-1 app-2
RC14="$(rc_of r14)"
wait_apps
IFS=$'\t' read -r V14 S14 <<<"$(check_db_6)"
if [ "$RC14" = "0" ] && [ "$V14" = "ok" ]; then
  pass R14 "compose.sh restart exit=0 · GET $APP_URL/check/db 6회 — $S14"
else
  fail R14 "검사 후 앱 → postgres 연결" \
    "compose.sh restart app-1 app-2 exit=0 · 6회 모두 200 · \"status\":\"ok\" · instance 에 app-1 · app-2 둘 다" \
    "compose.sh restart exit=$RC14 · stderr: $(err_of r14) · $S14"
fi

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "PREP-2 pg runtime: 전 행 통과 (R1–R14, R8b)"
  exit 0
fi
echo "PREP-2 pg runtime: 실패 행 ${FAILED_ROWS[*]}"
exit 1
