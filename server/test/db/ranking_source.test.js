// ──────────────────────────────────────────────
// E7-CODE 랭킹 경로 live · mv · agg — 응답 · 동등성 · 반영 시점 · 동시 투표 · DDL 재적용 (명세표 행 #11–#25, 위치 RS)
// - 실제 커밋을 한다. 행마다 prepareRankingFixtures() 로 비우고 시작한다 (resetFixtures + 선수 6 · 유저 40)
// - 경로 선택: process.env.RANKING_SOURCE(· RANKING_REFRESH_MS)를 바꾼 뒤 voteService.cleanup() → init() (계획 §5 —
//   init 이 설정을 해석한다. 모듈 로드 시점에는 읽지 않는다 — 계획 D1). mv 는 주기를 1시간으로 둬 행 안에서 타이머가 돌지 않게 한다
// - 실험 DDL 은 perf/sql/experiments/E7a.sql · E7b.sql 원문 (helpers/rankingFixtures) — 투표를 넣은 뒤 적용해 MV 생성 · 초기 적재를 한다
// - 파일 after: 스케줄러 정리(voteService.cleanup) · env 복구 · 실험 객체 삭제 — 다음 파일(testdb.test.js 행 6)이 깨지지 않게
// ──────────────────────────────────────────────
const { test, after } = require("node:test");
const assert = require("node:assert/strict");
const request = require("supertest");
const { pool } = require("../../src/config/db");
const { createApp } = require("../../src/createApp");
const voteService = require("../../src/services/voteService");
const {
  prepareRankingFixtures,
  seedVotes,
  applyE7a,
  applyE7b,
  dropExperimentObjectsViaPool,
  dropExperimentObjects,
  schemaTableNames,
  experimentObjectState,
  groupByCounts,
  aggCount,
  voteCount,
} = require("../helpers/rankingFixtures");

/** 동시 투표 수 (= config/db.js pool max) */
const CONCURRENT_REQUESTS = 20;

/** mv 로 init 할 때의 주기 — 행 안에서 타이머 REFRESH 가 일어나지 않게 1시간 */
const IDLE_REFRESH_MS = "3600000";

/** mv init 뒤 기다리는 시간 (ms) — 시작 직후 REFRESH 를 하는 구현이어도 그 REFRESH 가 준비 투표 전에 끝나게 */
const MV_INIT_SETTLE_MS = 300;

/** 행 하나의 제한 시간 (ms) */
const ROW_TIMEOUT_MS = 30000;

/** 응답 행의 키 (live 기준 — getRankingByGame 의 SELECT 열) */
const RANKING_KEYS = ["name", "player_id", "team_short", "vote_count"];

/** 비교하는 세 경로 */
const SOURCES = ["live", "mv", "agg"];

/**
 * live 랭킹 SQL 골든 리터럴 — 시작 커밋 e817f58 의 server/src/models/voteModel.js:30-40 원문
 * (템플릿 리터럴은 CRLF 를 LF 로 읽으므로 줄은 \n 으로 잇는다)
 */
const LIVE_RANKING_SQL = [
  "SELECT",
  "       p.player_id,",
  "       p.name,",
  "       p.team_short,",
  "       COUNT(*) AS vote_count",
  "     FROM votes v",
  "     JOIN players p ON v.player_id = p.player_id",
  "     WHERE v.game_id = $1",
  "     GROUP BY p.player_id, p.name, p.team_short",
  "     ORDER BY vote_count DESC",
  "     LIMIT $2",
].join("\n");

// ──────────────────────────────────────────────
// 공용 함수
// ──────────────────────────────────────────────

/**
 * @param {number} ms
 * @returns {Promise<void>}
 */
function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

/**
 * 랭킹 경로를 바꾼다 — 이전 init 을 정리하고 env 를 바꾼 뒤 init 한다.
 * @param {"live" | "mv" | "agg"} source
 * @returns {Promise<void>}
 */
async function useSource(source) {
  await voteService.cleanup();
  process.env.RANKING_SOURCE = source;
  if (source === "mv") process.env.RANKING_REFRESH_MS = IDLE_REFRESH_MS;
  else delete process.env.RANKING_REFRESH_MS;
  await voteService.init();
  if (source === "mv") await sleep(MV_INIT_SETTLE_MS);
}

/**
 * 랭킹 env 를 지우고 init 상태를 정리한다.
 * @returns {Promise<void>}
 */
async function resetSource() {
  await voteService.cleanup();
  delete process.env.RANKING_SOURCE;
  delete process.env.RANKING_REFRESH_MS;
}

/**
 * GET /api/vote/:gameId/ranking?limit=
 * @param {import("express").Express} app
 * @param {number} gameId
 * @param {number} limit
 * @returns {Promise<import("supertest").Response>}
 */
function getRanking(app, gameId, limit) {
  return request(app).get(`/api/vote/${gameId}/ranking?limit=${limit}`);
}

/**
 * source 로 바꾼 뒤 랭킹을 읽는다 (200 이 아니면 실패).
 * @param {"live" | "mv" | "agg"} source
 * @param {import("express").Express} app
 * @param {number} gameId
 * @param {number} limit
 * @returns {Promise<object[]>} 응답 data
 */
async function rankingVia(source, app, gameId, limit) {
  await useSource(source);
  const res = await getRanking(app, gameId, limit);
  assert.equal(res.status, 200, `${source} 응답 ${res.status} ${JSON.stringify(res.body)}`);
  assert.ok(Array.isArray(res.body.data), `${source} data 가 배열이 아니다: ${JSON.stringify(res.body)}`);
  return res.body.data;
}

/**
 * 응답 data 에서 선수의 vote_count (없으면 null)
 * @param {object[]} data
 * @param {number} playerId
 * @returns {string | number | null}
 */
function countOf(data, playerId) {
  const row = data.find((r) => r.player_id === playerId);
  return row ? row.vote_count : null;
}

/**
 * 응답 행 모양이 live 와 같은지 (키 집합 · vote_count 문자열)
 * @param {string} source
 * @param {object[]} data
 */
function assertRankingShape(source, data) {
  assert.ok(data.length > 0, `${source} 응답이 비었다`);
  for (const row of data) {
    assert.deepEqual(Object.keys(row).sort(), RANKING_KEYS, `${source} 행 키: ${JSON.stringify(row)}`);
    assert.equal(typeof row.vote_count, "string", `${source} vote_count 타입 ${typeof row.vote_count}: ${JSON.stringify(row)}`);
    assert.equal(typeof row.player_id, "number", `${source} player_id 타입 ${typeof row.player_id}: ${JSON.stringify(row)}`);
  }
}

/**
 * 투표 요청 하나
 * @param {import("express").Express} app
 * @param {number} gameId
 * @param {number} playerId
 * @param {number} userId
 * @returns {Promise<import("supertest").Response>}
 */
function postVote(app, gameId, playerId, userId) {
  return request(app).post(`/api/vote/${gameId}/${playerId}`).send({ userId });
}

/**
 * pool 에 연결 n 개를 미리 열어 idle 로 둔다 (출처: test/db/vote.test.js warmPool — 동시 요청이 순차로 처리되지 않게)
 * @param {number} n
 * @returns {Promise<void>}
 */
async function warmPool(n) {
  const clients = await Promise.all(Array.from({ length: n }, () => pool.connect()));
  for (const client of clients) client.release();
}

/**
 * pool.query 호출을 기록한다 (출처: test/db/vote.test.js recordPoolQueries — 값까지 남긴다). 반드시 finally 에서 restore()
 * @returns {{ calls: Array<{ text: string, values: unknown[] | undefined }>, restore: () => void }}
 */
function recordPoolQueries() {
  const original = pool.query;
  const calls = [];
  pool.query = function recordedQuery(...args) {
    const [first, second] = args;
    if (typeof first === "string") calls.push({ text: first, values: Array.isArray(second) ? second : undefined });
    else calls.push({ text: first && first.text, values: first && first.values });
    return original.apply(pool, args);
  };
  return {
    calls,
    restore() {
      pool.query = original;
    },
  };
}

/**
 * 응답 목록 status · error.code 요약 (실패 메시지용, 출처: test/db/vote.test.js summarize)
 * @param {import("supertest").Response[]} responses
 * @returns {{ byStatus: Record<string, number>, byCode: Record<string, number> }}
 */
function summarize(responses) {
  const byStatus = {};
  const byCode = {};
  for (const res of responses) {
    byStatus[res.status] = (byStatus[res.status] || 0) + 1;
    const code = res.body && res.body.error ? `${res.status}:${res.body.error.code}` : `${res.status}`;
    byCode[code] = (byCode[code] || 0) + 1;
  }
  return { byStatus, byCode };
}

/**
 * 동점 없는 투표 — g1 선수 5명 5 · 4 · 3 · 2 · 1표, g2 는 다른 분포 (#15 · #16)
 * @param {{ gameIds: number[], playerIds: number[], userIds: number[] }} fx
 * @returns {Promise<number>} g1 에 쓴 유저 수
 */
async function seedNoTieVotes(fx) {
  const [g1, g2] = fx.gameIds;
  const [p1, p2, p3, p4, p5, p6] = fx.playerIds;
  const usedG1 = await seedVotes(g1, [[p1, 5], [p2, 4], [p3, 3], [p4, 2], [p5, 1]], fx.userIds);
  await seedVotes(g2, [[p6, 4], [p1, 2], [p2, 1]], fx.userIds);
  return usedG1;
}

after(async () => {
  await Promise.resolve(voteService.cleanup()).catch(() => {});
  delete process.env.RANKING_SOURCE;
  delete process.env.RANKING_REFRESH_MS;
  await dropExperimentObjects();
});

// ──────────────────────────────────────────────
// live 불변
// ──────────────────────────────────────────────

// 행 #11
test("live 는 getRankingByGame SQL 을 바이트 그대로 1회 보낸다", { timeout: ROW_TIMEOUT_MS }, async () => {
  const fx = await prepareRankingFixtures();
  const [g1] = fx.gameIds;
  await seedVotes(g1, [[fx.playerIds[0], 2], [fx.playerIds[1], 1]], fx.userIds);
  const app = createApp();
  await useSource("live");

  const recorder = recordPoolQueries();
  let res;
  try {
    res = await getRanking(app, g1, 3);
  } finally {
    recorder.restore();
    await resetSource();
  }

  assert.equal(res.status, 200, `응답 ${res.status} ${JSON.stringify(res.body)}`);
  assert.equal(recorder.calls.length, 1, `pool.query 호출: ${JSON.stringify(recorder.calls.map((c) => c.text))}`);
  assert.equal(recorder.calls[0].text, LIVE_RANKING_SQL);
  assert.deepEqual(recorder.calls[0].values, [String(g1), 3]);
});

// 행 #12
test("live 응답 모양이 그대로다", { timeout: ROW_TIMEOUT_MS }, async () => {
  const fx = await prepareRankingFixtures();
  const [g1] = fx.gameIds;
  await seedVotes(g1, [[fx.playerIds[0], 2], [fx.playerIds[1], 1]], fx.userIds);
  const app = createApp();

  let data;
  try {
    data = await rankingVia("live", app, g1, 10);
  } finally {
    await resetSource();
  }

  assertRankingShape("live", data);
});

// ──────────────────────────────────────────────
// mv · agg 응답 모양
// ──────────────────────────────────────────────

// 행 #13
test("mv 응답 모양이 live 와 같다", { timeout: ROW_TIMEOUT_MS }, async () => {
  const fx = await prepareRankingFixtures();
  const [g1] = fx.gameIds;
  await seedVotes(g1, [[fx.playerIds[0], 2], [fx.playerIds[1], 1]], fx.userIds);
  await applyE7a();
  const app = createApp();

  let data;
  try {
    data = await rankingVia("mv", app, g1, 10);
  } finally {
    await resetSource();
  }

  assertRankingShape("mv", data);
});

// 행 #14
test("agg 응답 모양이 live 와 같다", { timeout: ROW_TIMEOUT_MS }, async () => {
  const fx = await prepareRankingFixtures();
  const [g1] = fx.gameIds;
  await seedVotes(g1, [[fx.playerIds[0], 2], [fx.playerIds[1], 1]], fx.userIds);
  await applyE7b();
  const app = createApp();

  let data;
  try {
    data = await rankingVia("agg", app, g1, 10);
  } finally {
    await resetSource();
  }

  assertRankingShape("agg", data);
});

// ──────────────────────────────────────────────
// 동등성
// ──────────────────────────────────────────────

// 행 #15
test("동점 없는 데이터에서 세 경로 결과가 같다 (초기 적재)", { timeout: ROW_TIMEOUT_MS }, async () => {
  const fx = await prepareRankingFixtures();
  const [g1] = fx.gameIds;
  await seedNoTieVotes(fx);
  await applyE7a();
  await applyE7b();
  const app = createApp();

  const results = {};
  try {
    for (const limit of [3, 10]) {
      for (const source of SOURCES) {
        results[`${source}:${limit}`] = await rankingVia(source, app, g1, limit);
      }
    }
  } finally {
    await resetSource();
  }

  for (const limit of [3, 10]) {
    const live = results[`live:${limit}`];
    assert.equal(live.length, limit === 3 ? 3 : 5, `live limit ${limit} 행 수: ${JSON.stringify(live)}`);
    assert.deepEqual(results[`mv:${limit}`], live, `mv limit ${limit} ≠ live`);
    assert.deepEqual(results[`agg:${limit}`], live, `agg limit ${limit} ≠ live`);
  }
});

// 행 #16
test("트리거 · REFRESH 뒤에도 세 경로 결과가 같다", { timeout: ROW_TIMEOUT_MS }, async () => {
  const fx = await prepareRankingFixtures();
  const [g1] = fx.gameIds;
  const [p1, p2, p3] = fx.playerIds;
  const used = await seedNoTieVotes(fx);
  await applyE7a();
  await applyE7b();
  const app = createApp();
  // API 투표 4건 — g1 이 5 · 4 · 3 · 2 · 1 → 7 · 5 · 4 · 2 · 1 (동점 없음)
  const extra = [p1, p1, p2, p3];
  for (let i = 0; i < extra.length; i++) {
    const res = await postVote(app, g1, extra[i], fx.userIds[used + i]);
    assert.equal(res.status, 201, `준비 투표 ${i + 1}: ${res.status} ${JSON.stringify(res.body)}`);
  }
  assert.equal(typeof voteService.createRankingRefresher, "function", "voteService.createRankingRefresher 가 없다");
  const refresher = voteService.createRankingRefresher({ intervalMs: Number(IDLE_REFRESH_MS), instanceId: "rs-16", log: () => {} });
  let tick;
  try {
    tick = await refresher.tick();
  } finally {
    await refresher.stop();
  }
  assert.equal(tick && tick.result, "refreshed", `tick 결과: ${JSON.stringify(tick)}`);

  const results = {};
  try {
    for (const source of SOURCES) results[source] = await rankingVia(source, app, g1, 10);
  } finally {
    await resetSource();
  }

  const expected = await groupByCounts(g1);
  assert.deepEqual(results.mv, results.live, "mv ≠ live");
  assert.deepEqual(results.agg, results.live, "agg ≠ live");
  assert.equal(results.live.length, expected.size, `live 행 수 ${results.live.length} · GROUP BY 선수 수 ${expected.size}`);
  for (const row of results.live) {
    assert.equal(row.vote_count, expected.get(row.player_id), `선수 ${row.player_id} vote_count ≠ votes GROUP BY`);
  }
});

// 행 #17
test("동점 집합 단위로 세 경로 결과가 같다", { timeout: ROW_TIMEOUT_MS }, async () => {
  const fx = await prepareRankingFixtures();
  const [g1] = fx.gameIds;
  const [a, b, c, d] = fx.playerIds;
  await seedVotes(g1, [[a, 3], [b, 3], [c, 3], [d, 1]], fx.userIds);
  await applyE7a();
  await applyE7b();
  const app = createApp();

  const results = {};
  try {
    for (const limit of [2, 10]) {
      for (const source of SOURCES) results[`${source}:${limit}`] = await rankingVia(source, app, g1, limit);
    }
  } finally {
    await resetSource();
  }

  const tied = new Set([a, b, c]);
  const expectedMap = { [a]: "3", [b]: "3", [c]: "3", [d]: "1" };
  for (const source of SOURCES) {
    const top2 = results[`${source}:2`];
    assert.equal(top2.length, 2, `${source} limit 2 행 수: ${JSON.stringify(top2)}`);
    for (const row of top2) {
      assert.equal(row.vote_count, "3", `${source} limit 2 vote_count: ${JSON.stringify(row)}`);
      assert.ok(tied.has(row.player_id), `${source} limit 2 선수 ${row.player_id} 가 동점 집합 {A,B,C} 밖이다`);
    }
    const all = results[`${source}:10`];
    const map = Object.fromEntries(all.map((r) => [r.player_id, r.vote_count]));
    assert.deepEqual(map, expectedMap, `${source} limit 10 선수 → 표 수`);
  }
});

// ──────────────────────────────────────────────
// 반영 시점
// ──────────────────────────────────────────────

// 행 #18
test("mv 는 REFRESH 전에 옛 값을 보인다", { timeout: ROW_TIMEOUT_MS }, async () => {
  const fx = await prepareRankingFixtures();
  const [g1] = fx.gameIds;
  const [p] = fx.playerIds;
  const n = 3;
  const used = await seedVotes(g1, [[p, n]], fx.userIds);
  await applyE7a();
  const app = createApp();

  let posted;
  let data;
  try {
    await useSource("mv");
    posted = await postVote(app, g1, p, fx.userIds[used]);
    const res = await getRanking(app, g1, 10);
    assert.equal(res.status, 200, `응답 ${res.status} ${JSON.stringify(res.body)}`);
    data = res.body.data;
  } finally {
    await resetSource();
  }

  assert.equal(posted.status, 201, `투표 ${posted.status} ${JSON.stringify(posted.body)}`);
  assert.equal(countOf(data, p), String(n), `REFRESH 전 mv 응답: ${JSON.stringify(data)}`);
});

// 행 #19
test("mv 는 REFRESH 뒤 새 값을 보인다", { timeout: ROW_TIMEOUT_MS }, async () => {
  const fx = await prepareRankingFixtures();
  const [g1] = fx.gameIds;
  const [p] = fx.playerIds;
  const n = 3;
  const used = await seedVotes(g1, [[p, n]], fx.userIds);
  await applyE7a();
  const app = createApp();

  let posted;
  let tick;
  let data;
  let refresher = null;
  try {
    await useSource("mv");
    posted = await postVote(app, g1, p, fx.userIds[used]);
    assert.equal(typeof voteService.createRankingRefresher, "function", "voteService.createRankingRefresher 가 없다");
    refresher = voteService.createRankingRefresher({ intervalMs: Number(IDLE_REFRESH_MS), instanceId: "rs-19", log: () => {} });
    tick = await refresher.tick();
    const res = await getRanking(app, g1, 10);
    assert.equal(res.status, 200, `응답 ${res.status} ${JSON.stringify(res.body)}`);
    data = res.body.data;
  } finally {
    if (refresher) await refresher.stop();
    await resetSource();
  }

  assert.equal(posted.status, 201, `투표 ${posted.status} ${JSON.stringify(posted.body)}`);
  assert.equal(tick && tick.result, "refreshed", `tick 결과: ${JSON.stringify(tick)}`);
  assert.equal(countOf(data, p), String(n + 1), `REFRESH 뒤 mv 응답: ${JSON.stringify(data)}`);
});

// 행 #20
test("agg 는 투표 직후 반영된다", { timeout: ROW_TIMEOUT_MS }, async () => {
  const fx = await prepareRankingFixtures();
  const [g1] = fx.gameIds;
  const [p] = fx.playerIds;
  const n = 3;
  const used = await seedVotes(g1, [[p, n]], fx.userIds);
  await applyE7b();
  const app = createApp();

  let posted;
  let data;
  try {
    await useSource("agg");
    posted = await postVote(app, g1, p, fx.userIds[used]);
    const res = await getRanking(app, g1, 10);
    assert.equal(res.status, 200, `응답 ${res.status} ${JSON.stringify(res.body)}`);
    data = res.body.data;
  } finally {
    await resetSource();
  }

  assert.equal(posted.status, 201, `투표 ${posted.status} ${JSON.stringify(posted.body)}`);
  assert.equal(countOf(data, p), String(n + 1), `투표 직후 agg 응답: ${JSON.stringify(data)}`);
});

// ──────────────────────────────────────────────
// agg 동시 투표 · 쿼리 수
// ──────────────────────────────────────────────

// 행 #21
test("agg: 같은 선수 동시 투표 N건이 정확히 N 늘린다", { timeout: ROW_TIMEOUT_MS }, async () => {
  const fx = await prepareRankingFixtures();
  const [g1] = fx.gameIds;
  const [p] = fx.playerIds;
  const used = await seedVotes(g1, [[p, 1]], fx.userIds);
  await applyE7b();
  assert.equal(await aggCount(g1, p), 1, "준비: ranking_agg P = 1 이어야 한다");
  const app = createApp();
  const voters = fx.userIds.slice(used, used + CONCURRENT_REQUESTS);
  assert.equal(voters.length, CONCURRENT_REQUESTS, "준비: 유저가 모자란다");

  let responses;
  try {
    await useSource("agg");
    await warmPool(CONCURRENT_REQUESTS);
    responses = await Promise.all(voters.map((u) => postVote(app, g1, p, u)));
  } finally {
    await resetSource();
  }

  const { byStatus, byCode } = summarize(responses);
  const detail = `상태별 ${JSON.stringify(byStatus)} · status:code 별 ${JSON.stringify(byCode)}`;
  assert.deepEqual(
    { 201: byStatus[201] || 0, 500: byStatus[500] || 0 },
    { 201: CONCURRENT_REQUESTS, 500: 0 },
    detail
  );
  const expected = 1 + CONCURRENT_REQUESTS;
  assert.equal(await voteCount(g1, p), expected, "votes COUNT");
  assert.equal(await aggCount(g1, p), expected, "ranking_agg P");
});

// 행 #22
test("agg: 집계 행이 없는 선수에 첫 투표가 몰려도 정확하다", { timeout: ROW_TIMEOUT_MS }, async () => {
  const fx = await prepareRankingFixtures();
  const [g1] = fx.gameIds;
  const [other, q] = fx.playerIds;
  const used = await seedVotes(g1, [[other, 1]], fx.userIds);
  await applyE7b();
  assert.equal(await aggCount(g1, q), null, "준비: ranking_agg 에 Q 행이 없어야 한다");
  const app = createApp();
  const voters = fx.userIds.slice(used, used + CONCURRENT_REQUESTS);
  assert.equal(voters.length, CONCURRENT_REQUESTS, "준비: 유저가 모자란다");

  let responses;
  try {
    await useSource("agg");
    await warmPool(CONCURRENT_REQUESTS);
    responses = await Promise.all(voters.map((u) => postVote(app, g1, q, u)));
  } finally {
    await resetSource();
  }

  const { byStatus, byCode } = summarize(responses);
  const detail = `상태별 ${JSON.stringify(byStatus)} · status:code 별 ${JSON.stringify(byCode)}`;
  assert.deepEqual(
    { 201: byStatus[201] || 0, 500: byStatus[500] || 0, 23505: byCode["500:23505"] || 0 },
    { 201: CONCURRENT_REQUESTS, 500: 0, 23505: 0 },
    detail
  );
  assert.equal(await voteCount(g1, q), CONCURRENT_REQUESTS, "votes COUNT");
  assert.equal(await aggCount(g1, q), CONCURRENT_REQUESTS, "ranking_agg Q");
});

// 행 #23
test("agg 모드에서도 투표는 앱 쿼리 2개 그대로다", { timeout: ROW_TIMEOUT_MS }, async () => {
  const fx = await prepareRankingFixtures();
  const [g1] = fx.gameIds;
  const [p] = fx.playerIds;
  await applyE7b();
  const app = createApp();

  let res;
  let recorder = null;
  try {
    await useSource("agg");
    recorder = recordPoolQueries();
    res = await postVote(app, g1, p, fx.userIds[0]);
  } finally {
    if (recorder) recorder.restore();
    await resetSource();
  }

  const sqls = recorder.calls.map((c) => String(c.text).trim());
  assert.equal(res.status, 201, `응답 ${res.status} ${JSON.stringify(res.body)}`);
  assert.equal(sqls.length, 2, `pool.query 호출: ${JSON.stringify(sqls)}`);
  assert.ok(sqls[0].startsWith("SELECT EXISTS"), `1번째 쿼리: ${sqls[0]}`);
  assert.ok(sqls[1].startsWith("INSERT INTO votes"), `2번째 쿼리: ${sqls[1]}`);
  for (const sql of sqls) {
    assert.ok(!/ON\s+CONFLICT/i.test(sql), `ON CONFLICT 가 들어간 앱 쿼리: ${sql}`);
  }
});

// ──────────────────────────────────────────────
// DDL 재적용 · 정리
// ──────────────────────────────────────────────

// 행 #24
test("DDL 은 다시 적용해도 성공한다", { timeout: ROW_TIMEOUT_MS }, async () => {
  const fx = await prepareRankingFixtures();
  const [g1] = fx.gameIds;
  await seedNoTieVotes(fx);

  await assert.doesNotReject(applyE7a(), "E7a.sql 1번째 적용");
  await assert.doesNotReject(applyE7b(), "E7b.sql 1번째 적용");
  await dropExperimentObjectsViaPool();
  await assert.doesNotReject(applyE7a(), "E7a.sql 2번째 적용 (DROP 뒤)");
  await assert.doesNotReject(applyE7b(), "E7b.sql 2번째 적용 (DROP 뒤)");

  const state = await experimentObjectState();
  assert.deepEqual(state.matviews, ["ranking_mv"], `matview: ${JSON.stringify(state.matviews)}`);
  assert.equal(state.mvUniqueIndex, true, "ranking_mv 의 유니크 인덱스 uidx_ranking_mv_game_player 가 없다");
  assert.equal(state.aggTable, true, "ranking_agg 가 없다");
  assert.deepEqual(state.votesTriggers, ["trg_votes_ranking_agg"], `votes 트리거: ${JSON.stringify(state.votesTriggers)}`);

  for (const gameId of fx.gameIds) {
    const expected = await groupByCounts(gameId);
    const { rows } = await pool.query(
      "SELECT player_id, vote_count::text AS n FROM ranking_agg WHERE game_id = $1",
      [gameId]
    );
    const actual = new Map(rows.map((r) => [r.player_id, r.n]));
    assert.deepEqual(actual, expected, `경기 ${gameId} ranking_agg ≠ votes GROUP BY (g1=${g1})`);
  }
});

// 행 #25 (RS)
//   파일 after 가 부르는 정리와 같은 삭제를 마지막 행에서 부르고 상태를 본다 (after 는 그 뒤 한 번 더 지운다 — 앞 행이 실패해도 정리되게)
test("테스트 뒤 kbo_test 에 실험 객체가 남지 않는다", { timeout: ROW_TIMEOUT_MS }, async () => {
  await resetSource();
  await dropExperimentObjects();

  const state = await experimentObjectState();
  assert.deepEqual(state.baseTables, schemaTableNames(), "BASE TABLE ≠ 01_tables.sql 10개");
  assert.equal(state.baseTables.length, 10);
  assert.deepEqual(state.matviews, [], `matview: ${JSON.stringify(state.matviews)}`);
  assert.deepEqual(state.votesTriggers, [], `votes 트리거: ${JSON.stringify(state.votesTriggers)}`);
});
