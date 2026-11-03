// ──────────────────────────────────────────────
// 테스트 종료 시 연결 정리
// - config/db 의 pool, config/redis 의 연결이 열려 있으면 node:test 프로세스가 끝나지 않는다
// - helpers/setup.js(preload)가 top-level after() 에서 한 번 부른다 (테스트 파일은 직접 부르지 않는다)
// ──────────────────────────────────────────────

let closed = false;

/**
 * pool.end() · redis.disconnect() 로 연결을 닫는다. 두 번 불러도 한 번만 닫는다.
 * @returns {Promise<void>}
 */
async function closeConnections() {
  if (closed) return;
  closed = true;

  const { pool } = require("../../src/config/db");
  const { redis } = require("../../src/config/redis");

  await pool.end();
  redis.disconnect();
}

module.exports = { closeConnections };
