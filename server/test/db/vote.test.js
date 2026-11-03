// ──────────────────────────────────────────────
// PREP-1 사이클 2: DB 모드 투표 (REDIS_ENABLED=false) — 명세표 행 V1–V13
// - 실제 커밋을 한다. 모든 행은 resetFixtures() 로 비우고 시작한다
// - 경쟁 구간(V3 · V4 · V13)은 앱 pool 이 아닌 별도 pg Client 로 같은 (user, game) 을
//   미커밋 INSERT 해 두고, 앱 세션이 그 트랜잭션에 막혀 Lock 대기하는 것을 pg_stat_activity 로
//   확인한 뒤 COMMIT / ROLLBACK 한다 (타이밍에 기대지 않는 결정적 재현)
// ──────────────────────────────────────────────
const { test } = require("node:test");
const assert = require("node:assert/strict");
const request = require("supertest");
const { pool } = require("../../src/config/db");
const { createApp } = require("../../src/createApp");
const { TEST_DB_NAME } = require("../helpers/env");
const { clientFor } = require("../helpers/testdb");
const { resetFixtures } = require("../helpers/fixtures");

/** V1 · V2 동시 요청 수 (= config/db.js pool max) */
const CONCURRENT_REQUESTS = 20;

/** 앱 세션의 Lock 대기를 기다리는 제한 시간 · 폴링 간격 (ms) */
const LOCK_WAIT_TIMEOUT_MS = 5000;
const LOCK_POLL_INTERVAL_MS = 50;

/** 경쟁 구간 테스트 하나의 제한 시간 (ms) */
const RACE_TEST_TIMEOUT_MS = 20000;

/** 순차 중복과 경쟁 구간 중복이 같이 써야 하는 메시지 (voteService.castVoteDB) */
const DUPLICATE_MESSAGE = "이미 이 경기에 투표하셨습니다";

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
 * votes 행 수 (조건 없으면 전체)
 * @param {{ gameId?: number, userId?: number }} [where]
 * @returns {Promise<number>}
 */
async function countVotes(where = {}) {
  if (where.gameId !== undefined && where.userId !== undefined) {
    const { rows } = await pool.query(
      "SELECT COUNT(*)::int AS n FROM votes WHERE game_id = $1 AND user_id = $2",
      [where.gameId, where.userId]
    );
    return rows[0].n;
  }
  const { rows } = await pool.query("SELECT COUNT(*)::int AS n FROM votes");
  return rows[0].n;
}

/**
 * pool 에 연결 n 개를 미리 열어 idle 로 둔다 (동시성 행의 준비).
 * - 연결이 1개뿐이면 첫 요청이 확인 → INSERT 를 끝낼 때까지 나머지가 새 연결을 맺느라 늦어져
 *   동시 요청이 사실상 순차로 처리된다 — 경쟁 구간이 열리지 않는다
 * @param {number} n
 * @returns {Promise<void>}
 */
async function warmPool(n) {
  const clients = await Promise.all(Array.from({ length: n }, () => pool.connect()));
  for (const client of clients) client.release();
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
 * 응답 목록을 status 별 개수와 error.code 별 개수로 요약한다 (실패 메시지용).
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
 * pool.query 호출을 기록한다. 반드시 finally 에서 restore() 한다.
 * @returns {{ calls: string[], restore: () => void }} calls = 호출된 SQL 텍스트 (순서대로)
 */
function recordPoolQueries() {
  const original = pool.query;
  const calls = [];
  pool.query = function recordedQuery(...args) {
    const [first] = args;
    calls.push(typeof first === "string" ? first : first && first.text);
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
 * blockerPid 트랜잭션에 막혀 Lock 대기 중인 앱의 INSERT 세션을 제한 시간까지 폴링한다.
 * @param {import("pg").Client} observer 자동 커밋 Client (트랜잭션 안의 pg_stat_activity 는 고정 스냅샷이라 따로 둔다)
 * @param {number} blockerPid 미커밋 INSERT 를 쥔 세션
 * @returns {Promise<number[]>} 대기 중인 세션 pid 목록 (제한 시간 안에 못 보면 빈 배열)
 */
async function waitForBlockedInsert(observer, blockerPid) {
  const deadline = Date.now() + LOCK_WAIT_TIMEOUT_MS;
  while (Date.now() < deadline) {
    const { rows } = await observer.query(
      `SELECT pid FROM pg_stat_activity
       WHERE datname = current_database()
         AND pid <> pg_backend_pid()
         AND wait_event_type = 'Lock'
         AND query LIKE 'INSERT INTO votes%'
         AND $1 = ANY(pg_blocking_pids(pid))`,
      [blockerPid]
    );
    if (rows.length > 0) return rows.map((r) => r.pid);
    await sleep(LOCK_POLL_INTERVAL_MS);
  }
  return [];
}

/**
 * 경쟁 구간 재현: 별도 Client 가 (gameId, playerId, userId) 를 미커밋 INSERT 한 상태에서
 * 같은 투표를 POST 하고, 앱 세션의 Lock 대기를 확인한 뒤 Client 를 endTx 로 끝낸다.
 * - 앱의 checkDuplicate 는 미커밋 행을 보지 못하므로 통과하고, insertVote 가 UNIQUE 확인에서 막힌다
 * - Client 두 개(blocker · observer)는 항상 닫는다
 * @param {import("express").Express} app
 * @param {{ gameId: number, playerId: number, userId: number }} vote
 * @param {"COMMIT" | "ROLLBACK"} endTx
 * @param {{ onBeforePost?: () => void }} [hooks] POST 직전에 부른다 (pool.query 기록 시작 등)
 * @returns {Promise<{ res: import("supertest").Response, waiters: number[] }>}
 */
async function postWhileBlocked(app, vote, endTx, hooks = {}) {
  const blocker = clientFor(TEST_DB_NAME);
  const observer = clientFor(TEST_DB_NAME);
  let txOpen = false;
  let pending = null;
  try {
    await blocker.connect();
    await observer.connect();

    const { rows } = await blocker.query("SELECT pg_backend_pid() AS pid");
    const blockerPid = rows[0].pid;
    await blocker.query("BEGIN");
    txOpen = true;
    await blocker.query(
      "INSERT INTO votes (game_id, player_id, user_id) VALUES ($1, $2, $3)",
      [vote.gameId, vote.playerId, vote.userId]
    );

    if (hooks.onBeforePost) hooks.onBeforePost();
    pending = postVote(app, vote.gameId, vote.playerId, vote.userId).then(
      (res) => ({ res }),
      (err) => ({ err })
    );

    const waiters = await waitForBlockedInsert(observer, blockerPid);

    await blocker.query(endTx);
    txOpen = false;

    const outcome = await pending;
    if (outcome.err) throw outcome.err;
    return { res: outcome.res, waiters };
  } finally {
    if (txOpen) await blocker.query("ROLLBACK").catch(() => {});
    if (pending) await pending;
    await blocker.end().catch(() => {});
    await observer.end().catch(() => {});
  }
}

// 행 V1
test("같은 유저의 동시 중복 투표는 201 하나와 409 나머지로 응답한다", async () => {
  const fx = await resetFixtures();
  const [g1] = fx.gameIds;
  const [p1] = fx.playerIds;
  const [u1] = fx.userIds;
  await warmPool(CONCURRENT_REQUESTS);
  const app = createApp();

  const responses = await Promise.all(
    Array.from({ length: CONCURRENT_REQUESTS }, () => postVote(app, g1, p1, u1))
  );

  const { byStatus, byCode } = summarize(responses);
  const detail = `상태별 ${JSON.stringify(byStatus)} · status:code 별 ${JSON.stringify(byCode)}`;
  assert.deepEqual(
    { 201: byStatus[201] || 0, 409: byStatus[409] || 0, 500: byStatus[500] || 0, total: responses.length },
    { 201: 1, 409: CONCURRENT_REQUESTS - 1, 500: 0, total: CONCURRENT_REQUESTS },
    detail
  );
  assert.equal(byCode["409:DUPLICATE_VOTE"] || 0, CONCURRENT_REQUESTS - 1, detail);
});

// 행 V2
test("같은 유저의 동시 중복 투표는 votes 에 1행만 남긴다", async () => {
  const fx = await resetFixtures();
  const [g1] = fx.gameIds;
  const [p1] = fx.playerIds;
  const [u1] = fx.userIds;
  await warmPool(CONCURRENT_REQUESTS);
  const app = createApp();

  await Promise.all(
    Array.from({ length: CONCURRENT_REQUESTS }, () => postVote(app, g1, p1, u1))
  );

  assert.equal(await countVotes({ gameId: g1, userId: u1 }), 1);
  assert.equal(await countVotes(), 1);
});

// 행 V3
test(
  "확인 뒤 다른 트랜잭션이 먼저 커밋하면 409 DUPLICATE_VOTE 다",
  { timeout: RACE_TEST_TIMEOUT_MS },
  async () => {
    const fx = await resetFixtures();
    const vote = { gameId: fx.gameIds[0], playerId: fx.playerIds[0], userId: fx.userIds[0] };
    const app = createApp();

    const { res, waiters } = await postWhileBlocked(app, vote, "COMMIT");

    assert.ok(waiters.length > 0, `${LOCK_WAIT_TIMEOUT_MS}ms 안에 앱 세션의 Lock 대기를 보지 못했다`);
    assert.deepEqual(
      { status: res.status, code: res.body.error && res.body.error.code, message: res.body.error && res.body.error.message },
      { status: 409, code: "DUPLICATE_VOTE", message: DUPLICATE_MESSAGE }
    );
    assert.equal(await countVotes({ gameId: vote.gameId, userId: vote.userId }), 1);
  }
);

// 행 V4
test(
  "먼저 쓴 트랜잭션이 롤백되면 기다리던 투표는 201 이다",
  { timeout: RACE_TEST_TIMEOUT_MS },
  async () => {
    const fx = await resetFixtures();
    const vote = { gameId: fx.gameIds[0], playerId: fx.playerIds[0], userId: fx.userIds[0] };
    const app = createApp();

    const { res, waiters } = await postWhileBlocked(app, vote, "ROLLBACK");

    assert.ok(waiters.length > 0, `${LOCK_WAIT_TIMEOUT_MS}ms 안에 앱 세션의 Lock 대기를 보지 못했다`);
    assert.equal(res.status, 201, `응답 ${res.status} ${JSON.stringify(res.body)}`);
    assert.equal(res.body.data.method, "db");
    assert.equal(await countVotes({ gameId: vote.gameId, userId: vote.userId }), 1);
  }
);

// 행 V5
test("uidx_user_game 이 아닌 UNIQUE 위반은 DUPLICATE_VOTE 로 바뀌지 않는다", async () => {
  const fx = await resetFixtures();
  const [g1, g2] = fx.gameIds;
  const [p1] = fx.playerIds;
  const [u1, u2] = fx.userIds;
  // 시퀀스를 쓰지 않고 vote_id=1 을 넣어 두면, 다음 INSERT 의 nextval(=1) 이 votes_pkey 와 충돌한다
  await pool.query(
    "INSERT INTO votes (vote_id, game_id, player_id, user_id) VALUES (1, $1, $2, $3)",
    [g2, p1, u2]
  );
  const app = createApp();

  const res = await postVote(app, g1, p1, u1);

  assert.equal(res.status, 500, `응답 ${res.status} ${JSON.stringify(res.body)}`);
  assert.equal(res.body.error.code, "23505");
  assert.equal(await countVotes(), 1);
});

// 행 V6
test("다른 DB 에러(FK 위반)는 지금처럼 그대로 나간다", async () => {
  const fx = await resetFixtures();
  const [g1] = fx.gameIds;
  const [u1] = fx.userIds;
  const app = createApp();

  const res = await postVote(app, g1, 999999, u1);

  assert.equal(res.status, 500, `응답 ${res.status} ${JSON.stringify(res.body)}`);
  assert.equal(res.body.error.code, "23503");
  assert.equal(await countVotes(), 0);
});

// 행 V7
test("다른 유저의 같은 경기 투표는 거부되지 않는다", async () => {
  const fx = await resetFixtures();
  const [g1] = fx.gameIds;
  const [p1] = fx.playerIds;
  const [u1, u2] = fx.userIds;
  const app = createApp();
  const first = await postVote(app, g1, p1, u1);
  assert.equal(first.status, 201, "준비: (g1,p1,u1) 투표가 201 이어야 한다");

  const res = await postVote(app, g1, p1, u2);

  assert.equal(res.status, 201, `응답 ${res.status} ${JSON.stringify(res.body)}`);
  assert.equal(await countVotes(), 2);
});

// 행 V8
test("같은 유저의 다른 경기 투표는 거부되지 않는다", async () => {
  const fx = await resetFixtures();
  const [g1, g2] = fx.gameIds;
  const [p1] = fx.playerIds;
  const [u1] = fx.userIds;
  const app = createApp();
  const first = await postVote(app, g1, p1, u1);
  assert.equal(first.status, 201, "준비: (g1,p1,u1) 투표가 201 이어야 한다");

  const res = await postVote(app, g2, p1, u1);

  assert.equal(res.status, 201, `응답 ${res.status} ${JSON.stringify(res.body)}`);
  assert.equal(await countVotes(), 2);
});

// 행 V9
test("서로 다른 (유저, 경기) 쌍의 동시 투표는 모두 201 이다", async () => {
  const fx = await resetFixtures();
  const [g1, g2] = fx.gameIds;
  const [p1] = fx.playerIds;
  const [u1, u2] = fx.userIds;
  const pairs = [
    [u1, g1],
    [u2, g1],
    [u1, g2],
    [u2, g2],
  ];
  await warmPool(pairs.length);
  const app = createApp();

  const responses = await Promise.all(pairs.map(([u, g]) => postVote(app, g, p1, u)));

  const { byStatus, byCode } = summarize(responses);
  assert.deepEqual(
    { 201: byStatus[201] || 0, 409: byStatus[409] || 0, 500: byStatus[500] || 0 },
    { 201: 4, 409: 0, 500: 0 },
    `상태별 ${JSON.stringify(byStatus)} · status:code 별 ${JSON.stringify(byCode)}`
  );
  assert.equal(await countVotes(), 4);
});

// 행 V10
test("순차 중복 투표는 409 DUPLICATE_VOTE 다", async () => {
  const fx = await resetFixtures();
  const [g1] = fx.gameIds;
  const [p1] = fx.playerIds;
  const [u1] = fx.userIds;
  const app = createApp();
  const first = await postVote(app, g1, p1, u1);
  assert.equal(first.status, 201, "준비: (g1,p1,u1) 투표가 201 이어야 한다");

  const res = await postVote(app, g1, p1, u1);

  assert.deepEqual(
    { status: res.status, code: res.body.error && res.body.error.code, message: res.body.error && res.body.error.message },
    { status: 409, code: "DUPLICATE_VOTE", message: DUPLICATE_MESSAGE }
  );
  assert.equal(await countVotes(), 1);
});

// 행 V11
test("201 응답 본문 형태가 그대로다", async () => {
  const fx = await resetFixtures();
  const [g1] = fx.gameIds;
  const [p1] = fx.playerIds;
  const [u1] = fx.userIds;
  const app = createApp();

  const res = await postVote(app, g1, p1, u1);

  assert.equal(res.status, 201, `응답 ${res.status} ${JSON.stringify(res.body)}`);
  const { data } = res.body;
  assert.deepEqual(
    Object.keys(data).sort(),
    ["gameId", "method", "playerId", "userId", "votedAt", "voteId"].sort()
  );
  assert.equal(data.method, "db");
  assert.equal(data.gameId, g1);
  assert.equal(data.playerId, p1);
  assert.equal(data.userId, u1);
  assert.equal(typeof data.voteId, "number");
  assert.equal(typeof data.votedAt, "string");
  assert.ok(!Number.isNaN(Date.parse(data.votedAt)), `votedAt 을 Date 로 파싱할 수 없다: ${data.votedAt}`);
});

// 행 V12
test("DB 모드 새 투표 1건은 쿼리 2개를 checkDuplicate → insertVote 순으로 보낸다", async () => {
  const fx = await resetFixtures();
  const [g1] = fx.gameIds;
  const [p1] = fx.playerIds;
  const [u1] = fx.userIds;
  const app = createApp();

  const recorder = recordPoolQueries();
  let res;
  try {
    res = await postVote(app, g1, p1, u1);
  } finally {
    recorder.restore();
  }

  const sqls = recorder.calls.map((sql) => String(sql).trim());
  assert.equal(res.status, 201, `응답 ${res.status} ${JSON.stringify(res.body)}`);
  assert.equal(sqls.length, 2, `pool.query 호출: ${JSON.stringify(sqls)}`);
  assert.ok(sqls[0].startsWith("SELECT EXISTS"), `1번째 쿼리: ${sqls[0]}`);
  assert.ok(sqls[1].startsWith("INSERT INTO votes"), `2번째 쿼리: ${sqls[1]}`);
  for (const sql of sqls) {
    assert.ok(!/ON\s+CONFLICT/i.test(sql), `ON CONFLICT 가 들어간 쿼리: ${sql}`);
  }
});

// 행 V13
test(
  "경쟁 구간의 409 변환은 쿼리를 더 보내지 않는다",
  { timeout: RACE_TEST_TIMEOUT_MS },
  async () => {
    const fx = await resetFixtures();
    const vote = { gameId: fx.gameIds[0], playerId: fx.playerIds[0], userId: fx.userIds[0] };
    const app = createApp();

    let recorder = null;
    let outcome;
    try {
      // 외부 Client(blocker · observer)는 pool 을 쓰지 않으므로 기록에 들어가지 않는다
      outcome = await postWhileBlocked(app, vote, "COMMIT", {
        onBeforePost: () => {
          recorder = recordPoolQueries();
        },
      });
    } finally {
      if (recorder) recorder.restore();
    }

    const { res, waiters } = outcome;
    const sqls = recorder.calls.map((sql) => String(sql).trim());
    assert.ok(waiters.length > 0, `${LOCK_WAIT_TIMEOUT_MS}ms 안에 앱 세션의 Lock 대기를 보지 못했다`);
    assert.equal(sqls.length, 2, `pool.query 호출: ${JSON.stringify(sqls)}`);
    assert.deepEqual(
      { status: res.status, code: res.body.error && res.body.error.code },
      { status: 409, code: "DUPLICATE_VOTE" }
    );
  }
);
