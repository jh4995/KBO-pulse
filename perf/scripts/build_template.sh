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
# 환경변수 (기본값):
#   TEMPLATE_DB=kbo_perf_template   만들 템플릿 DB 이름 (이미 있으면 덮어쓰지 않고 실패)
#   SNAPSHOT_DB=kbo_s1_snapshot     1학기 kbo_db 복제본 (없으면 kbo_db 에서 만들고, 있으면 건너뛴다)
# ──────────────────────────────────────────────
set -euo pipefail

echo "build_template.sh 미구현" >&2
exit 1
