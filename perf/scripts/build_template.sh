#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-3 — 결정적 시드로 템플릿 DB 를 만든다 (오래 걸린다 — 리셋과 분리)
#
# 사용법:  bash perf/scripts/build_template.sh
#   예)    TEMPLATE_DB=kbo_perf_template bash perf/scripts/build_template.sh
# 전제:    override 구성(bash perf/scripts/compose.sh …)으로 postgres · app-1 · app-2 · nginx 가 떠 있다.
# 동작:    대상 템플릿이 이미 있으면 거부 → 1학기 스냅샷 확보 → 스냅샷 복제 →
#          perf/sql/seed_perf.sql 을 단일 psql 세션으로 실행 → VACUUM ANALYZE →
#          IS_TEMPLATE true → 1557~1560 · 1561 · users 지문(md5) 출력 → 앱 상태 복구
#          kbo_db 는 바꾸지 않는다. 스냅샷이 없어 복제할 때는 앱을 멈추고 빌드가 끝날 때 다시 띄운다.
# 환경변수 (기본값):
#   TEMPLATE_DB=kbo_perf_template   만들 템플릿 DB 이름 (이미 있으면 덮어쓰지 않고 실패)
#   SNAPSHOT_DB=kbo_s1_snapshot     1학기 kbo_db 복제본 (없으면 kbo_db 에서 만들고, 있으면 건너뛴다)
# 종료 코드: 0 = 템플릿 완성 · 두 앱 /check/db ok, 1 = 실패 (stderr 에 이유)
#   실패하면 이번 실행이 만든 미완성 템플릿 DB 만 지운다 (이미 있던 DB · 스냅샷은 건드리지 않는다).
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

# 실패로 끝날 때 — 미완성 템플릿 정리, 멈춘 앱 다시 시작
on_exit() {
  local rc=$?
  if [ "$rc" != "0" ]; then
    drop_unfinished_template
    restart_stopped_apps
  fi
  exit "$rc"
}
trap on_exit EXIT

START_SEC=$SECONDS
if ! build_template_db; then
  echo "build_template.sh: 실패 (TEMPLATE_DB=$TEMPLATE_DB, SNAPSHOT_DB=$SNAPSHOT_DB)" >&2
  exit 1
fi
echo "[빌드] 완료 — $TEMPLATE_DB ($((SECONDS - START_SEC))s)"
