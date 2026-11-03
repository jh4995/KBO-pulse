#!/usr/bin/env bash
# ──────────────────────────────────────────────
# PREP-0 인수 검사 — 컨테이너로 띄운 앱의 진입점 회귀 (명세표 행 16)
#
# 사용법:  bash perf/checks/prep0_app_entry.sh
# 전제:    docker compose up -d 로 app-1 · app-2 · nginx 가 떠 있다.
#          app.js 를 바꾼 뒤라면 먼저 재기동한다 (docker compose restart app-1 app-2).
#          이 스크립트는 컨테이너를 띄우거나 재기동하지 않는다.
# 환경변수 (기본값):
#   APP_URL=http://localhost   nginx 주소
# 종료 코드: 0 = 통과, 1 = 실패, 2 = 전제 불충족
# ──────────────────────────────────────────────
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
APP_URL="${APP_URL:-http://localhost}"

# ──────────────────────────────────────────────
# 전제
# ──────────────────────────────────────────────
RUNNING="$(cd "$ROOT_DIR" && docker compose ps --status running --services 2>/dev/null || true)"
for svc in app-1 app-2 nginx; do
  if ! printf '%s\n' "$RUNNING" | grep -qx "$svc"; then
    echo "[전제] compose 서비스 '$svc' 가 실행 중이 아닙니다 (docker compose up -d)" >&2
    exit 2
  fi
done

# ──────────────────────────────────────────────
# 행 16: 컨테이너로 띄운 앱이 이전과 같이 응답한다
# ──────────────────────────────────────────────
RESP="$(curl -s -i --max-time 10 "$APP_URL/health" | tr -d '\r' || true)"
STATUS="$(printf '%s\n' "$RESP" | head -n 1 | awk '{print $2}')"
INSTANCE="$(printf '%s\n' "$RESP" | grep -i '^X-Instance-ID:' | head -n 1 | awk '{print $2}')"
HAS_OK="$(printf '%s\n' "$RESP" | grep -qF '"status":"ok"' && echo 있음 || echo 없음)"

if [ "$STATUS" = "200" ] && [ "$HAS_OK" = "있음" ] && { [ "$INSTANCE" = "app-1" ] || [ "$INSTANCE" = "app-2" ]; }; then
  echo "[행 16] 통과 — GET $APP_URL/health 200 · status ok · X-Instance-ID=$INSTANCE"
  exit 0
fi

echo "[행 16] 실패 — 컨테이너 앱 헬스 응답"
echo "        기대: 200 · body 에 \"status\":\"ok\" · X-Instance-ID 가 app-1 또는 app-2"
echo "        실제: status=${STATUS:-없음} · status ok $HAS_OK · X-Instance-ID=${INSTANCE:-없음}"
printf '%s\n' "$RESP" | sed 's/^/        | /' | head -20
exit 1
