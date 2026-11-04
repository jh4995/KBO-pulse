#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-3 — 측정 DB kbo_db 를 템플릿 DB 에서 다시 만든다 (수 초)
#
# 사용법:  bash perf/scripts/reset_db.sh
#   예)    TEMPLATE_DB=kbo_perf_template bash perf/scripts/reset_db.sh
# 전제:    override 구성(bash perf/scripts/compose.sh …)으로 postgres · app-1 · app-2 · nginx 가 떠 있다.
#          템플릿 DB 가 있다 (없으면 먼저 bash perf/scripts/build_template.sh).
#          측정 lock 은 검사하지 않는다 — run_experiment 가 lock 상태에서 호출한다.
# 동작:    템플릿 존재 확인(없으면 앱 · 연결 · kbo_db 를 건드리지 않고 exit 1) → 1학기 스냅샷 확보 →
#          app-1 · app-2 정지 → kbo_db 강제 삭제(WITH FORCE, 남은 연결 정리) → CREATE DATABASE kbo_db TEMPLATE <템플릿> →
#          app-1 · app-2 시작 → /check/db 확인. 시드는 실행하지 않고, postgres 를 재생성하지 않는다.
# 환경변수 (기본값):
#   TEMPLATE_DB=kbo_perf_template   kbo_db 의 원본 템플릿 DB
#   SNAPSHOT_DB=kbo_s1_snapshot     1학기 kbo_db 복제본 (없으면 리셋 전 kbo_db 에서 만들고, 있으면 건너뛴다)
# 종료 코드: 0 = 리셋 후 두 앱 /check/db ok, 1 = 실패 (stderr 에 이유)
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

# 실패로 끝날 때 앱을 멈춘 채로 두지 않는다 (kbo_db 가 없으면 /check/db 는 실패하지만 앱 프로세스는 띄운다)
on_exit() {
  local rc=$?
  if [ "$rc" != "0" ]; then
    restart_stopped_apps
  fi
  exit "$rc"
}
trap on_exit EXIT

START_SEC=$SECONDS
if ! reset_from_template; then
  echo "reset_db.sh: 실패 (TEMPLATE_DB=$TEMPLATE_DB, SNAPSHOT_DB=$SNAPSHOT_DB)" >&2
  exit 1
fi
echo "[리셋] 완료 — $MEASURE_DB ← $TEMPLATE_DB ($((SECONDS - START_SEC))s)"
