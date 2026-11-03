require("dotenv").config();

const { pool } = require("./config/db");
const { redis } = require("./config/redis");
const { createApp } = require("./createApp");
const voteService = require("./services/voteService"); // ← 추가

// ──────────────────────────────────────────────
// 앱 조립 (미들웨어·라우트·404·에러 핸들러 — createApp.js)
// ──────────────────────────────────────────────
const app = createApp();
const PORT = process.env.APP_PORT || 3000;
const INSTANCE_ID = process.env.APP_INSTANCE_ID || "local";

// ──────────────────────────────────────────────
// B: Vote Write-Behind + Pub/Sub 초기화 ← 추가
// ──────────────────────────────────────────────
voteService.init();

// ──────────────────────────────────────────────
// 서버 시작 + Graceful Shutdown
// ──────────────────────────────────────────────
const server = app.listen(PORT, () => {
  console.log(`[${INSTANCE_ID}] Server running on port ${PORT}`);
  console.log(`[${INSTANCE_ID}] REDIS_ENABLED=${process.env.REDIS_ENABLED || "true"}`);
});

async function shutdown(signal) {
  console.log(`[${INSTANCE_ID}] ${signal} received. Shutting down...`);
  server.close(async () => {
    await voteService.cleanup(); // ← 추가
    await pool.end();
    redis.disconnect();
    console.log(`[${INSTANCE_ID}] Shutdown complete.`);
    process.exit(0);
  });
}

process.on("SIGTERM", () => shutdown("SIGTERM"));
process.on("SIGINT", () => shutdown("SIGINT"));
