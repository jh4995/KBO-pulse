#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-2 인수 검사 — override 구성의 정적 확인 (명세표 행 S1–S10, S6b)
#
# 사용법:  bash perf/checks/prep2_compose_static.sh
# 전제:    docker compose CLI · node 가 있다. 저장소 루트에 .env 가 있다. 셸에 COMPOSE_FILE 이 없다.
#          perf/pg/_prep2_nope.conf 가 없다 (행 S6 · S6b 의 "없는 PG_CONF").
# 환경변수 (기본값):
#   README_PATH=<저장소>/perf/README.md   행 S9 · S10 이 읽는 문서
# 종료 코드: 0 = 전 행 통과, 1 = 한 행 이상 실패, 2 = 전제 불충족
#
# 주의: 컨테이너를 띄우거나 재생성하지 않는다 — `docker compose config` 와 파일 읽기만 한다.
#       compose.sh 는 `bash perf/scripts/compose.sh …` 로 호출한다 (Windows 실행 비트 문제).
#       compose.sh 가 실패하면 전제 실패가 아니라 그 행의 실패로 적는다 (exit 코드 · stderr 를 실제 칸에).
#       compose.sh 호출 때는 PG_CONF 와 자원 제한 환경변수 6개를 지우고, 행이 정한 값만 넣는다.
#       S5 허용 차이에 app-1 · app-2 environment 의 RANKING_SOURCE · RANKING_REFRESH_MS 추가를 더했다 (E7-CODE 기존테스트변경 #61 —
#       앱 환경 적용물 perf/env/<ID>.env 를 override 가 앱에 넘긴다. 다른 environment 키 · 기본 구성 쪽 변화는 여전히 차이다).
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
README_PATH="${README_PATH:-$ROOT_DIR/perf/README.md}"
COMPOSE_SH="$ROOT_DIR/perf/scripts/compose.sh"
OVERRIDE_YML="$ROOT_DIR/perf/docker-compose.perf.yml"
NOPE_ID="_prep2_nope"
NOPE_FILE="$ROOT_DIR/perf/pg/$NOPE_ID.conf"

# compose.sh 호출 전에 지우는 환경변수 (PG_CONF + 자원 제한 6개)
CLEAR_VARS=(PG_CONF PG_CPUS PG_MEM APP_CPUS APP_MEM REDIS_CPUS REDIS_MEM)

# ──────────────────────────────────────────────
# 정리 (trap)
# ──────────────────────────────────────────────
WORK_DIR="$(mktemp -d)"
cleanup() { rm -rf "$WORK_DIR"; }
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

# indent <파일> — 실패 상세를 들여 써서 보여준다 (최대 15줄)
indent() { tr -d '\r' <"$1" | sed 's/^/        | /' | head -15; }

# run_compose_sh <이름> [env 할당...] -- <compose.sh 인자...>
#   stdout → $WORK_DIR/<이름>.out, stderr → <이름>.err, 종료 코드 → <이름>.rc
#   cwd 는 COMPOSE_SH_CWD (기본 저장소 루트)
run_compose_sh() {
  local name="$1"; shift
  local assigns=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do assigns+=("$1"); shift; done
  shift
  local unset_args=()
  local v
  for v in "${CLEAR_VARS[@]}"; do unset_args+=("-u" "$v"); done
  local rc=0
  (cd "${COMPOSE_SH_CWD:-$ROOT_DIR}" && env "${unset_args[@]}" ${assigns[@]+"${assigns[@]}"} bash "$COMPOSE_SH" "$@") \
    >"$WORK_DIR/$name.out" 2>"$WORK_DIR/$name.err" || rc=$?
  echo "$rc" >"$WORK_DIR/$name.rc"
}

# rc_of <이름> / err_of <이름> — run_compose_sh 결과
rc_of() { cat "$WORK_DIR/$1.rc"; }
err_of() { tr -d '\r' <"$WORK_DIR/$1.err" | tr '\n' ' ' | cut -c1-200; }

# cfg_node <모드> [인자...] — stdin 의 compose config JSON(들)을 판정한다.
#   두 JSON 을 비교하는 모드는 stdin 에 "기본 JSON \n@@SEP@@\n override JSON" 을 받는다.
#   문제가 없으면 아무것도 출력하지 않고, 있으면 한 줄에 하나씩 출력한다.
CFG_JS="$(cat <<'EOF'
const fs = require("fs");
const [mode, ...args] = process.argv.slice(1);
const raw = fs.readFileSync(0, "utf8");
const parts = raw.split("@@SEP@@").map((s) => JSON.parse(s));
const out = [];

const LIMIT_SERVICES = ["postgres", "app-1", "app-2", "redis"];
// S5 허용 차이 — override 가 app-1 · app-2 environment 에 더하는 키 (E7-CODE 기존테스트변경 #61)
const APP_ENV_SERVICES = ["app-1", "app-2"];
const APP_ENV_KEYS = ["RANKING_SOURCE", "RANKING_REFRESH_MS"];
const ALL_SERVICES = ["app-1", "app-2", "nginx", "redis", "postgres", "prometheus", "grafana"];

// 서비스의 자원 제한 키 (top-level 과 deploy.resources.limits 둘 다 본다)
function limitKeys(svc) {
  const keys = [];
  for (const k of ["cpus", "cpu_quota", "cpu_count", "cpu_percent", "mem_limit", "memswap_limit"]) {
    if (svc[k] !== undefined && svc[k] !== null) keys.push(k);
  }
  const lim = svc.deploy && svc.deploy.resources && svc.deploy.resources.limits;
  if (lim) {
    for (const k of ["cpus", "memory"]) {
      if (lim[k] !== undefined && lim[k] !== null) keys.push("deploy.resources.limits." + k);
    }
  }
  return keys;
}

// 실제로 적용될 제한값 (cpus 는 숫자, 메모리는 바이트 문자열)
function limits(svc) {
  const lim = (svc.deploy && svc.deploy.resources && svc.deploy.resources.limits) || {};
  const cpus = svc.cpus ?? lim.cpus;
  const mem = svc.mem_limit ?? lim.memory;
  const swap = svc.memswap_limit;
  return {
    cpus: cpus === undefined || cpus === null ? "없음" : String(Number(cpus)),
    mem: mem === undefined || mem === null ? "없음" : String(Number(mem)),
    swap: swap === undefined || swap === null ? "없음" : String(Number(swap)),
  };
}

// 범위 안 차이(자원 제한)를 지운 복사본 — S5 비교용
function stripLimits(svc) {
  const s = JSON.parse(JSON.stringify(svc));
  for (const k of ["cpus", "cpu_quota", "cpu_count", "cpu_percent", "mem_limit", "memswap_limit"]) delete s[k];
  if (s.deploy && s.deploy.resources) delete s.deploy.resources.limits;
  return prune(s);
}

// 빈 객체 · null 을 지우고 키를 정렬한다
function prune(v) {
  if (Array.isArray(v)) return v.map(prune);
  if (v && typeof v === "object") {
    const o = {};
    for (const k of Object.keys(v).sort()) {
      const p = prune(v[k]);
      if (p === null || p === undefined) continue;
      if (p && typeof p === "object" && !Array.isArray(p) && Object.keys(p).length === 0) continue;
      o[k] = p;
    }
    return o;
  }
  return v;
}

const same = (a, b) => JSON.stringify(prune(a)) === JSON.stringify(prune(b));

if (mode === "s1") {
  const c = parts[0];
  const names = Object.keys(c.services || {}).sort();
  if (JSON.stringify(names) !== JSON.stringify([...ALL_SERVICES].sort())) out.push("서비스 목록=" + names.join(","));
  const want = ["postgres", "-c", "shared_preload_libraries=pg_stat_statements", "-c", "pg_stat_statements.track=all",
    "-c", "shared_buffers=128MB", "-c", "log_statement=none"];
  const cmd = (c.services.postgres || {}).command;
  if (JSON.stringify(cmd) !== JSON.stringify(want)) out.push("postgres command=" + JSON.stringify(cmd));
  for (const n of names) {
    const keys = limitKeys(c.services[n]);
    if (keys.length) out.push(n + " 제한 키=" + keys.join(","));
    for (const v of c.services[n].volumes || []) {
      if (String(v.target || "").startsWith("/etc/postgresql")) out.push(n + " 마운트 대상=" + v.target);
    }
  }
} else if (mode === "s2") {
  // args: 서비스=cpus=바이트 ...
  const c = parts[0];
  for (const spec of args) {
    const [name, cpus, mem] = spec.split("=");
    const svc = c.services[name];
    if (!svc) { out.push(name + " 없음"); continue; }
    const l = limits(svc);
    if (l.cpus !== String(Number(cpus)) || l.mem !== mem || l.swap !== mem) {
      out.push(name + " cpus=" + l.cpus + " memory=" + l.mem + " memswap=" + l.swap);
    }
  }
} else if (mode === "s3") {
  const c = parts[0];
  for (const n of ["nginx", "prometheus", "grafana"]) {
    if (!c.services[n]) { out.push(n + " 없음"); continue; }
    const keys = limitKeys(c.services[n]);
    if (keys.length) out.push(n + " 제한 키=" + keys.join(","));
  }
} else if (mode === "s4") {
  const [base, ov] = parts;
  const want = ["redis-server", "--maxmemory", "256mb", "--maxmemory-policy", "allkeys-lru", "--appendonly", "no"];
  const b = (base.services.redis || {}).command;
  const o = (ov.services.redis || {}).command;
  if (JSON.stringify(b) !== JSON.stringify(want)) out.push("기본 redis command=" + JSON.stringify(b));
  if (JSON.stringify(o) !== JSON.stringify(b)) out.push("override redis command=" + JSON.stringify(o));
} else if (mode === "s5") {
  const [base, ov] = parts;
  const bn = Object.keys(base.services).sort();
  const on = Object.keys(ov.services).sort();
  if (JSON.stringify(bn) !== JSON.stringify(on)) out.push("서비스 목록 기본=" + bn.join(",") + " override=" + on.join(","));
  for (const n of bn) {
    if (!ov.services[n]) continue;
    let b = JSON.parse(JSON.stringify(base.services[n]));
    let o = JSON.parse(JSON.stringify(ov.services[n]));
    if (LIMIT_SERVICES.includes(n)) { b = stripLimits(b); o = stripLimits(o); }
    // E7-CODE 기존테스트변경 #61 — override 가 app-1 · app-2 environment 에 더하는 앱 환경 적용물 두 키만 허용한다
    //   (RANKING_SOURCE · RANKING_REFRESH_MS). 기본 구성에 같은 키가 생기거나 다른 키가 바뀌면 그대로 차이로 남는다
    if (APP_ENV_SERVICES.includes(n) && o.environment && !Array.isArray(o.environment)) {
      for (const k of APP_ENV_KEYS) {
        if (!(b.environment && Object.prototype.hasOwnProperty.call(b.environment, k))) delete o.environment[k];
      }
    }
    if (n === "postgres") {
      delete b.command; delete o.command;
      // 기본 마운트는 그대로 있어야 하고, 추가분은 bind 마운트만 허용
      const bv = b.volumes || [];
      const ovv = o.volumes || [];
      for (const v of bv) {
        if (!ovv.some((x) => same(x, v))) out.push("postgres 기본 마운트 변경/삭제=" + JSON.stringify(v));
      }
      for (const v of ovv) {
        if (!bv.some((x) => same(x, v)) && v.type !== "bind") out.push("postgres 추가 마운트가 bind 아님=" + JSON.stringify(v));
      }
      delete b.volumes; delete o.volumes;
    }
    const keys = new Set([...Object.keys(prune(b)), ...Object.keys(prune(o))]);
    for (const k of [...keys].sort()) {
      if (!same(b[k], o[k])) out.push(n + "." + k + " 기본=" + JSON.stringify(b[k]) + " override=" + JSON.stringify(o[k]));
    }
  }
  for (const k of ["networks", "volumes"]) {
    if (!same(base[k], ov[k])) out.push("top-level " + k + " 다름");
  }
} else if (mode === "s8") {
  // override 가 postgres 에 추가한 bind 마운트의 source 를 한 줄씩 출력 (없으면 "@@NONE@@")
  const [base, ov] = parts;
  const bv = (base.services.postgres || {}).volumes || [];
  const extra = ((ov.services.postgres || {}).volumes || []).filter((v) => v.type === "bind" && !bv.some((x) => same(x, v)));
  if (!extra.length) out.push("@@NONE@@");
  for (const v of extra) out.push(v.source);
} else {
  out.push("알 수 없는 모드 " + mode);
}
if (out.length) console.log(out.join("\n"));
EOF
)"

cfg_node() { node -e "$CFG_JS" "$@"; }

# pair <기본 JSON 파일> <override JSON 파일> — 두 JSON 을 구분자로 이어 stdout 으로
pair() { cat "$1"; printf '\n@@SEP@@\n'; cat "$2"; }

# ──────────────────────────────────────────────
# 전제
# ──────────────────────────────────────────────
if [ -n "${COMPOSE_FILE:-}" ]; then
  echo "[전제] 셸에 COMPOSE_FILE=$COMPOSE_FILE 이 있습니다 — 기본 구성(행 S1)을 판정할 수 없다" >&2
  exit 2
fi
if [ ! -f "$ROOT_DIR/.env" ]; then
  echo "[전제] $ROOT_DIR/.env 가 없습니다" >&2
  exit 2
fi
if ! command -v node >/dev/null 2>&1; then
  echo "[전제] node 가 없습니다 (compose config JSON 판정에 쓴다)" >&2
  exit 2
fi
if [ -e "$NOPE_FILE" ]; then
  echo "[전제] $NOPE_FILE 이 이미 있습니다 — 행 S6 · S6b 를 판정할 수 없다" >&2
  exit 2
fi

BASE_JSON="$WORK_DIR/base.json"
if ! (cd "$ROOT_DIR" && docker compose config --format json) >"$BASE_JSON" 2>"$WORK_DIR/base.err"; then
  echo "[전제] 기본 구성의 docker compose config 가 실패했습니다" >&2
  indent "$WORK_DIR/base.err" >&2
  exit 2
fi

# override 구성 (PG_CONF · 제한 환경변수 미설정) — S3 · S4 · S5 가 쓴다
run_compose_sh ov -- config --format json
OV_RC="$(rc_of ov)"
OV_JSON="$WORK_DIR/ov.out"
OV_ACTUAL="compose.sh config exit=$OV_RC · stderr: $(err_of ov)"

# ──────────────────────────────────────────────
# 행 S1: override 없는 기본 구성은 이전과 같다
# ──────────────────────────────────────────────
P1="$(cfg_node s1 <"$BASE_JSON" || echo "판정 스크립트 오류")"
if [ -z "$P1" ]; then
  pass S1 "postgres command -c 4개 그대로 · 일곱 서비스 제한 키 0 · /etc/postgresql 마운트 0"
else
  fail S1 "기본 구성 불변" \
    "postgres command=[postgres -c shared_preload_libraries=pg_stat_statements -c pg_stat_statements.track=all -c shared_buffers=128MB -c log_statement=none] · 일곱 서비스 cpus/memory/memswap 제한 키 0 · /etc/postgresql 대상 마운트 0" \
    "$(printf '%s' "$P1" | tr '\n' ';')"
fi

# ──────────────────────────────────────────────
# 행 S2: 환경변수로 네 컨테이너 제한값이 바뀐다
# ──────────────────────────────────────────────
run_compose_sh s2 PG_CPUS=1.5 PG_MEM=1g APP_CPUS=0.5 APP_MEM=256m REDIS_CPUS=0.25 REDIS_MEM=128m -- config --format json
S2_EXPECT="postgres 1.5·1073741824 / app-1·app-2 0.5·268435456 / redis 0.25·134217728, 네 서비스 memswap = 각 메모리 값"
if [ "$(rc_of s2)" != "0" ]; then
  fail S2 "환경변수로 제한값 변경" "$S2_EXPECT" "compose.sh config exit=$(rc_of s2) · stderr: $(err_of s2)"
else
  P2="$(cfg_node s2 postgres=1.5=1073741824 app-1=0.5=268435456 app-2=0.5=268435456 redis=0.25=134217728 \
    <"$WORK_DIR/s2.out" || echo "판정 스크립트 오류")"
  if [ -z "$P2" ]; then
    pass S2 "$S2_EXPECT"
  else
    fail S2 "환경변수로 제한값 변경" "$S2_EXPECT" "$(printf '%s' "$P2" | tr '\n' ';')"
  fi
fi

# ──────────────────────────────────────────────
# 행 S3: nginx · prometheus · grafana 는 제한하지 않는다
# ──────────────────────────────────────────────
S3_EXPECT="compose.sh config exit=0 · nginx · prometheus · grafana 의 cpus/memory/memswap 제한 키 0"
if [ "$OV_RC" != "0" ]; then
  fail S3 "제한 대상 밖 세 서비스" "$S3_EXPECT" "$OV_ACTUAL"
else
  P3="$(cfg_node s3 <"$OV_JSON" || echo "판정 스크립트 오류")"
  if [ -z "$P3" ]; then
    pass S3 "nginx · prometheus · grafana 제한 키 0"
  else
    fail S3 "제한 대상 밖 세 서비스" "$S3_EXPECT" "$(printf '%s' "$P3" | tr '\n' ';')"
  fi
fi

# ──────────────────────────────────────────────
# 행 S4: override 는 redis command 를 바꾸지 않는다
# ──────────────────────────────────────────────
S4_EXPECT="compose.sh config exit=0 · redis command 가 기본 구성과 같음 [redis-server --maxmemory 256mb --maxmemory-policy allkeys-lru --appendonly no]"
if [ "$OV_RC" != "0" ]; then
  fail S4 "redis command 불변" "$S4_EXPECT" "$OV_ACTUAL"
else
  P4="$(pair "$BASE_JSON" "$OV_JSON" | cfg_node s4 || echo "판정 스크립트 오류")"
  if [ -z "$P4" ]; then
    pass S4 "redis command 기본 구성과 동일"
  else
    fail S4 "redis command 불변" "$S4_EXPECT" "$(printf '%s' "$P4" | tr '\n' ';')"
  fi
fi

# ──────────────────────────────────────────────
# 행 S5: override 는 범위 밖 항목을 바꾸지 않는다
# - 허용 차이: postgres command, postgres 추가 bind 마운트, 네 서비스(postgres · app-1 · app-2 · redis) 자원 제한,
#   app-1 · app-2 environment 에 기본 구성에 없는 RANKING_SOURCE · RANKING_REFRESH_MS 두 키 추가
#   (E7-CODE 기존테스트변경 #61 — 앱 환경 적용물. 값 판정은 perf/checks/e7code_static.sh #43)
# ──────────────────────────────────────────────
S5_EXPECT="compose.sh config exit=0 · 허용 차이(postgres command · postgres 추가 bind 마운트 · 네 서비스 자원 제한 · app-1 · app-2 environment 의 RANKING_SOURCE · RANKING_REFRESH_MS 추가) 외 차이 0"
if [ "$OV_RC" != "0" ]; then
  fail S5 "범위 밖 항목 불변" "$S5_EXPECT" "$OV_ACTUAL"
else
  P5="$(pair "$BASE_JSON" "$OV_JSON" | cfg_node s5 || echo "판정 스크립트 오류")"
  if [ -z "$P5" ]; then
    pass S5 "허용 차이 외 차이 0 (image · environment · ports · healthcheck · restart · depends_on 등 동일)"
  else
    fail S5 "범위 밖 항목 불변" "$S5_EXPECT" "$(printf '%s' "$P5" | head -10 | tr '\n' ';')"
  fi
fi

# ──────────────────────────────────────────────
# 행 S6: 없는 PG_CONF 는 조용히 base 로 뜨지 않는다
# ──────────────────────────────────────────────
run_compose_sh s6 "PG_CONF=$NOPE_ID" -- config --format json
RC6="$(rc_of s6)"
ERR6="$(err_of s6)"
if [ -e "$NOPE_FILE" ]; then
  KIND6="$( [ -d "$NOPE_FILE" ] && echo 디렉터리 || echo 파일) 생김"
else
  KIND6="없음"
fi
if [ "$RC6" != "0" ] && grep -qF "$NOPE_ID" "$WORK_DIR/s6.err" && [ "$KIND6" = "없음" ]; then
  pass S6 "PG_CONF=$NOPE_ID 에서 exit=$RC6 · stderr 에 '$NOPE_ID' · perf/pg/$NOPE_ID.conf 없음"
else
  fail S6 "없는 PG_CONF 거부" \
    "exit≠0 · stderr 에 '$NOPE_ID' · 실행 뒤 perf/pg/$NOPE_ID.conf 가 파일로도 디렉터리로도 없음" \
    "exit=$RC6 · stderr: ${ERR6:-(비어 있음)} · perf/pg/$NOPE_ID.conf $KIND6"
fi

# ──────────────────────────────────────────────
# 행 S6b: 없는 PG_CONF 는 config 외 하위 명령에서도 docker 호출 전에 거부된다
# - ps 는 컨테이너를 바꾸지 않는 하위 명령이다
# ──────────────────────────────────────────────
run_compose_sh s6b "PG_CONF=$NOPE_ID" -- ps
RC6B="$(rc_of s6b)"
ERR6B="$(err_of s6b)"
if [ -e "$NOPE_FILE" ]; then
  KIND6B="$( [ -d "$NOPE_FILE" ] && echo 디렉터리 || echo 파일) 생김"
else
  KIND6B="없음"
fi
if [ "$RC6B" != "0" ] && grep -qF "$NOPE_ID" "$WORK_DIR/s6b.err" && [ "$KIND6B" = "없음" ]; then
  pass S6b "PG_CONF=$NOPE_ID compose.sh ps 에서 exit=$RC6B · stderr 에 '$NOPE_ID' · perf/pg/$NOPE_ID.conf 없음"
else
  fail S6b "config 외 하위 명령에서도 없는 PG_CONF 거부" \
    "compose.sh ps exit≠0 · stderr 에 '$NOPE_ID' · 실행 뒤 perf/pg/$NOPE_ID.conf 가 파일로도 디렉터리로도 없음" \
    "exit=$RC6B · stderr: ${ERR6B:-(비어 있음)} · perf/pg/$NOPE_ID.conf $KIND6B"
fi

# ──────────────────────────────────────────────
# 행 S7: override · compose.sh 에 호스트 절대 경로가 없다
# ──────────────────────────────────────────────
HITS7="$WORK_DIR/s7.txt"
: >"$HITS7"
MISSING7=()
for f in "$OVERRIDE_YML" "$COMPOSE_SH"; do
  if [ ! -f "$f" ]; then
    MISSING7+=("${f#"$ROOT_DIR"/} 없음")
    continue
  fi
  rel="${f#"$ROOT_DIR"/}"
  {
    grep -nE '(^|[^A-Za-z])[A-Za-z]:[\\/]' "$f" || true                 # 드라이브 문자 (C:\ · C:/)
    grep -nE '(^|[[:space:]"'"'"'=:(])/[a-z]/' "$f" || true              # Git Bash 드라이브 (/c/ …)
    grep -nE '[A-Za-z0-9_.-]+[\][A-Za-z0-9_.-]+[\]' "$f" || true        # 백슬래시 경로 (a\b\…)
    grep -nF '/Users/' "$f" || true
    grep -nF '/home/' "$f" || true
  } | sed "s#^#$rel:#" >>"$HITS7"
done
if [ "${#MISSING7[@]}" = "0" ] && [ ! -s "$HITS7" ]; then
  pass S7 "두 파일에 호스트 절대 경로 매치 0"
else
  fail S7 "호스트 절대 경로 없음" \
    "perf/docker-compose.perf.yml · perf/scripts/compose.sh 가 있고, 드라이브 문자 · /c/ 형식 · 백슬래시 경로 · /Users/ · /home/ 매치 0" \
    "${MISSING7[*]:-}$( [ -s "$HITS7" ] && echo " · 매치 $(grep -c '' "$HITS7")건")"
  [ -s "$HITS7" ] && indent "$HITS7"
fi

# ──────────────────────────────────────────────
# 행 S8: 루트 밖에서 실행해도 bind source 가 저장소의 실제 파일로 풀린다
# ──────────────────────────────────────────────
OUTSIDE_DIR="$WORK_DIR/outside"
mkdir -p "$OUTSIDE_DIR"
COMPOSE_SH_CWD="$OUTSIDE_DIR" run_compose_sh s8 -- config --format json
S8_EXPECT="cwd=루트 밖에서 compose.sh config exit=0 · postgres 추가 bind source 1개 이상 · 모두 $ROOT_DIR/perf/pg/ 아래 실제 파일"
if [ "$(rc_of s8)" != "0" ]; then
  fail S8 "루트 밖 실행의 bind source" "$S8_EXPECT" "compose.sh config exit=$(rc_of s8) · stderr: $(err_of s8)"
else
  SOURCES8="$(pair "$BASE_JSON" "$WORK_DIR/s8.out" | cfg_node s8 || echo "판정 스크립트 오류")"
  PROBLEMS8=()
  if [ "$SOURCES8" = "@@NONE@@" ]; then
    PROBLEMS8+=("추가 bind 마운트 0개")
  else
    while IFS= read -r src; do
      [ -z "$src" ] && continue
      src="${src%$'\r'}"
      if command -v cygpath >/dev/null 2>&1; then
        upath="$(cygpath -u "$src")"
      else
        upath="$src"
      fi
      case "$upath" in
        "$ROOT_DIR/perf/pg/"*)
          [ -f "$upath" ] || PROBLEMS8+=("$src 가 파일 아님")
          ;;
        *)
          PROBLEMS8+=("$src 가 $ROOT_DIR/perf/pg/ 밖")
          ;;
      esac
    done <<<"$SOURCES8"
  fi
  if [ "${#PROBLEMS8[@]}" = "0" ]; then
    pass S8 "추가 bind source 모두 $ROOT_DIR/perf/pg/ 아래 실제 파일 ($(printf '%s' "$SOURCES8" | grep -c '')개)"
  else
    fail S8 "루트 밖 실행의 bind source" "$S8_EXPECT" "$(printf '%s / ' "${PROBLEMS8[@]}" | sed 's# / $##')"
  fi
fi

# ──────────────────────────────────────────────
# 행 S9: README §1 에 override 실행 방법이 있다
# ──────────────────────────────────────────────
S9_WORDS=(compose.sh PG_CONF PG_CPUS PG_MEM APP_CPUS APP_MEM REDIS_CPUS REDIS_MEM 스왑)
if [ ! -f "$README_PATH" ]; then
  fail S9 "README §1 사용법" "$README_PATH 의 '## 1.' 절에 ${S9_WORDS[*]}" "문서 없음"
else
  SECTION1="$(awk '/^## 1\./ { inside = 1; next } /^## / { inside = 0 } inside' "$README_PATH")"
  MISSING9=()
  for w in "${S9_WORDS[@]}"; do
    printf '%s' "$SECTION1" | grep -qF "$w" || MISSING9+=("$w")
  done
  if [ -z "$SECTION1" ]; then
    fail S9 "README §1 사용법" "'## 1.' 절에 ${S9_WORDS[*]}" "'## 1.' 절 없음"
  elif [ "${#MISSING9[@]}" = "0" ]; then
    pass S9 "§1 에 ${S9_WORDS[*]} 모두 있음"
  else
    fail S9 "README §1 사용법" "'## 1.' 절에 ${S9_WORDS[*]} 모두" "없음: ${MISSING9[*]}"
  fi
fi

# ──────────────────────────────────────────────
# 행 S10: README §2 에 PREP-2 기준선 변경 행이 있다
# - 표 칸: | 변경 | 작업 ID | 영향 경로 | 비교 가능성 영향 | — 작업 ID 칸이 정확히 PREP-2 인 행만 본다
# ──────────────────────────────────────────────
S10_WORDS=("설정 파일" "자원 제한" "스왑")
SECTION2=""
[ -f "$README_PATH" ] && SECTION2="$(awk '/^## 2\./ { inside = 1; next } /^## / { inside = 0 } inside' "$README_PATH")"
ROWS10="$(printf '%s\n' "$SECTION2" | awk -F'|' '
  /^[[:space:]]*\|/ {
    id = $3; gsub(/^[[:space:]]+|[[:space:]]+$/, "", id)
    if (id == "PREP-2") print
  }')"
COUNT10="$(printf '%s' "$ROWS10" | grep -c '' || true)"
PROBLEMS10=()
if [ "$COUNT10" != "1" ]; then
  PROBLEMS10+=("작업 ID 칸이 정확히 PREP-2 인 행 ${COUNT10}개")
else
  for w in "${S10_WORDS[@]}"; do
    printf '%s' "$ROWS10" | grep -qF "$w" || PROBLEMS10+=("'$w' 없음")
  done
fi
if [ "${#PROBLEMS10[@]}" = "0" ]; then
  pass S10 "§2 PREP-2 행 1개 · '설정 파일' · '자원 제한' · '스왑' 포함"
else
  fail S10 "README §2 PREP-2 행" \
    "작업 ID 칸이 정확히 PREP-2 인 행 1개 · 행에 '설정 파일' · '자원 제한' · '스왑'" \
    "$(printf '%s / ' "${PROBLEMS10[@]}" | sed 's# / $##')"
  [ -n "$ROWS10" ] && printf '%s\n' "$ROWS10" | sed 's/^/        | /'
fi

# ──────────────────────────────────────────────
# 결과
# ──────────────────────────────────────────────
if [ "${#FAILED_ROWS[@]}" = "0" ]; then
  echo "PREP-2 compose static: 전 행 통과 (S1–S10, S6b)"
  exit 0
fi
echo "PREP-2 compose static: 실패 행 ${FAILED_ROWS[*]}"
exit 1
