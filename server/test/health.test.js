// ──────────────────────────────────────────────
// PREP-0 스모크: createApp 으로 가져온 앱의 헬스체크 · 404 · 포트 미개방
// ──────────────────────────────────────────────
require("./helpers/env").prepareTestEnv();

const { test, after } = require("node:test");
const assert = require("node:assert/strict");
const request = require("supertest");
const { createApp } = require("../src/createApp");
const { closeConnections } = require("./helpers/teardown");

after(async () => {
  await closeConnections();
});

/**
 * 현재 열려 있는 TCP 서버 핸들 수
 * @returns {number}
 */
function countTcpServers() {
  return process.getActiveResourcesInfo().filter((r) => r === "TCPServerWrap").length;
}

// 행 1
test("헬스체크가 200 과 status ok 를 돌려준다", async () => {
  const app = createApp();

  const res = await request(app).get("/health");

  assert.equal(res.status, 200);
  assert.equal(res.body.status, "ok");
});

// 행 2
test("없는 경로는 404 NOT_FOUND 다", async () => {
  const app = createApp();

  const res = await request(app).get("/__nope__");

  assert.equal(res.status, 404);
  assert.equal(res.body.success, false);
  assert.equal(res.body.error.code, "NOT_FOUND");
});

// 행 3
test("createApp 은 포트를 열지 않는다", async () => {
  const before = countTcpServers();

  createApp();
  await new Promise((resolve) => setImmediate(resolve));

  assert.equal(countTcpServers(), before);
});
