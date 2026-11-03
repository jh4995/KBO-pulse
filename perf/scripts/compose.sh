#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-2 — 측정용 override 구성 docker compose 래퍼
#
# 사용법:  bash perf/scripts/compose.sh <docker compose 하위 명령과 인자...>
#   예)    bash perf/scripts/compose.sh config
#          PG_CONF=E2 bash perf/scripts/compose.sh up -d --wait postgres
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

echo "compose.sh 미구현" >&2
exit 1
