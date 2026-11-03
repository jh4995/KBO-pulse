#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-3 — 측정 DB kbo_db 를 템플릿 DB 에서 다시 만든다 (수 초)
#
# 사용법:  bash perf/scripts/reset_db.sh
#   예)    TEMPLATE_DB=kbo_perf_template bash perf/scripts/reset_db.sh
# 전제:    override 구성(bash perf/scripts/compose.sh …)으로 postgres · app-1 · app-2 · nginx 가 떠 있다.
#          템플릿 DB 가 있다 (없으면 먼저 bash perf/scripts/build_template.sh).
#          측정 lock 은 검사하지 않는다 — run_experiment 가 lock 상태에서 호출한다.
# 동작:    1학기 스냅샷 확보 → kbo_db 연결 정리 · 삭제 → CREATE DATABASE kbo_db TEMPLATE <템플릿> →
#          app-1 · app-2 재시작 → /check/db 확인. 시드는 실행하지 않고, postgres 를 재생성하지 않는다.
# 환경변수 (기본값):
#   TEMPLATE_DB=kbo_perf_template   kbo_db 의 원본 템플릿 DB
#   SNAPSHOT_DB=kbo_s1_snapshot     1학기 kbo_db 복제본 (없으면 리셋 전 kbo_db 에서 만들고, 있으면 건너뛴다)
# ──────────────────────────────────────────────
set -euo pipefail

echo "reset_db.sh 미구현" >&2
exit 1
