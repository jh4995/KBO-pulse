#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-2 — 측정용 override 구성 docker compose 래퍼
#
# 사용법:  bash perf/scripts/compose.sh <docker compose 하위 명령과 인자...>
#   예)    bash perf/scripts/compose.sh config
#          PG_CONF=E2 bash perf/scripts/compose.sh up -d --wait --force-recreate postgres
# 동작:    저장소 루트의 docker-compose.yml 위에 perf/docker-compose.perf.yml 을 얹어
#          (--project-directory = 저장소 루트) docker compose 를 실행한다.
#          docker 호출 전에 PG_CONF 가 가리키는 perf/pg/<PG_CONF>.conf 가 있는지 검증한다.
# 환경변수 (기본값):
#   PG_CONF=base                        base 위에 얹을 실험 설정 perf/pg/<ID>.conf
#   PG_CPUS=2      PG_MEM=2g            postgres 자원 제한 (memswap = 메모리)
#   APP_CPUS=1     APP_MEM=512m         app-1 · app-2 각각의 자원 제한
#   REDIS_CPUS=1   REDIS_MEM=512m       redis 자원 제한
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
PG_DIR="$ROOT_DIR/perf/pg"

# ──────────────────────────────────────────────
# PG_CONF 검증 — 하위 명령과 무관하게 docker 호출 전에 한다
# - 이름은 perf/pg/ 바로 아래 파일만 (경로 구분자 금지 → entry/ 의 진입 파일은 고를 수 없다)
# - 파일이 없으면 거부한다. 그대로 두면 docker 가 그 경로에 빈 디렉터리를 만들고 base 만으로 뜬다
# ──────────────────────────────────────────────
PG_CONF="${PG_CONF:-base}"
if ! [[ "$PG_CONF" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]]; then
  echo "compose.sh: PG_CONF='$PG_CONF' 는 쓸 수 없는 이름이다 (영문 · 숫자 · _ . - 만, perf/pg/<ID>.conf 의 <ID>)" >&2
  exit 1
fi
if [ ! -f "$PG_DIR/$PG_CONF.conf" ]; then
  echo "compose.sh: PG_CONF='$PG_CONF' 의 설정 파일 perf/pg/$PG_CONF.conf 가 없다" >&2
  exit 1
fi
export PG_CONF

exec docker compose \
  --project-directory "$ROOT_DIR" \
  -f "$ROOT_DIR/docker-compose.yml" \
  -f "$ROOT_DIR/perf/docker-compose.perf.yml" \
  "$@"
