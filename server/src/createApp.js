// ──────────────────────────────────────────────
// express 앱 조립 (listen 없이 가져올 수 있게 app.js 에서 분리)
// ──────────────────────────────────────────────
require("express-async-errors");

const express = require("express");
const cors = require("cors");
const helmet = require("helmet");
const registerRoutes = require("./routes");
const errorHandler = require("./middleware/errorHandler");
const { fail } = require("./utils/response");

/**
 * express 앱을 조립해 반환한다. listen · voteService.init 을 하지 않는다.
 * @returns {import("express").Express} 미들웨어·라우트·404·에러 핸들러가 등록된 앱
 */
function createApp() {
  const app = express();
  const INSTANCE_ID = process.env.APP_INSTANCE_ID || "local";

  // ──────────────────────────────────────────────
  // 공통 미들웨어
  // ──────────────────────────────────────────────
  app.use(helmet());
  app.use(cors());
  app.use(express.json());

  // 모든 응답에 인스턴스 ID 포함 (로드밸런싱 확인용)
  app.use((req, res, next) => {
    res.setHeader("X-Instance-ID", INSTANCE_ID);
    next();
  });

  // ──────────────────────────────────────────────
  // 라우트 자동 등록 (각자 기능 담당자가 app.js를 건드리지 않음)
  // ──────────────────────────────────────────────
  registerRoutes(app);

  // ──────────────────────────────────────────────
  // 404 + 글로벌 에러 핸들러
  // ──────────────────────────────────────────────
  app.use((req, res) => {
    res.status(404).json(fail("NOT_FOUND", "not found"));
  });

  app.use(errorHandler);

  return app;
}

module.exports = { createApp };
