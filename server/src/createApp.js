// ──────────────────────────────────────────────
// express 앱 조립 (listen 없이 가져올 수 있게 app.js 에서 분리)
// ──────────────────────────────────────────────

/**
 * express 앱을 조립해 반환한다. listen · voteService.init 을 하지 않는다.
 * @returns {import("express").Express} 미들웨어·라우트·404·에러 핸들러가 등록된 앱
 */
function createApp() {
  throw new Error("createApp 미구현");
}

module.exports = { createApp };
