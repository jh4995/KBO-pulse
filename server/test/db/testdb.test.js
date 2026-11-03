// ──────────────────────────────────────────────
// PREP-0 테스트 DB 기반: kbo_test 접속 · 스키마 · 픽스처 · DB 경로 투표
// - 실제 커밋을 한다. 테스트마다 resetFixtures() 로 비우고 시작한다
// ──────────────────────────────────────────────
require("../helpers/env").prepareTestEnv();

const fs = require("fs");
const { test, after } = require("node:test");
const assert = require("node:assert/strict");
const request = require("supertest");
const { pool } = require("../../src/config/db");
const { createApp } = require("../../src/createApp");
const { SCHEMA_PATH } = require("../helpers/testdb");
const { resetFixtures } = require("../helpers/fixtures");
const { closeConnections } = require("../helpers/teardown");

after(async () => {
  await closeConnections();
});

/**
 * 테이블별 행 수
 * @param {string[]} tables
 * @returns {Promise<Record<string, number>>}
 */
async function countRows(tables) {
  const counts = {};
  for (const t of tables) {
    const { rows } = await pool.query(`SELECT COUNT(*)::int AS n FROM ${t}`);
    counts[t] = rows[0].n;
  }
  return counts;
}

/**
 * SQL 파일에서 정규식 첫 캡처 그룹을 모두 뽑는다.
 * @param {string} sql
 * @param {RegExp} re g 플래그 정규식
 * @returns {string[]}
 */
function matchAll(sql, re) {
  return [...sql.matchAll(re)].map((m) => m[1].toLowerCase());
}

// 행 5
test("DB 환경변수가 없으면 테스트 pool 은 kbo_test 에 붙는다", async () => {
  const { rows } = await pool.query("SELECT current_database() AS db");

  assert.equal(rows[0].db, "kbo_test");
});

// 행 6
test("kbo_test 스키마가 01_tables.sql 과 같다", async () => {
  const sql = fs.readFileSync(SCHEMA_PATH, "utf8");
  const expectedTables = matchAll(sql, /CREATE\s+TABLE\s+(\w+)/gi).sort();
  const expectedIndexes = matchAll(sql, /CREATE\s+(?:UNIQUE\s+)?INDEX\s+(\w+)/gi);

  const tables = await pool.query(
    `SELECT table_name FROM information_schema.tables
     WHERE table_schema = 'public' AND table_type = 'BASE TABLE'`
  );
  const indexes = await pool.query(
    `SELECT tablename, indexname FROM pg_indexes WHERE schemaname = 'public'`
  );
  const actualTables = tables.rows.map((r) => r.table_name).sort();
  const actualIndexes = new Set(indexes.rows.map((r) => r.indexname));

  assert.equal(expectedTables.length, 10);
  assert.deepEqual(actualTables, expectedTables);
  for (const name of expectedIndexes) {
    assert.ok(actualIndexes.has(name), `인덱스 ${name} 가 kbo_test 에 없다`);
  }
  assert.ok(
    indexes.rows.some((r) => r.tablename === "votes" && r.indexname === "uidx_user_game"),
    "votes 에 uidx_user_game 이 없다"
  );
});

// 행 7
test("픽스처 헬퍼가 투표에 필요한 최소 행을 넣는다", async () => {
  const fx = await resetFixtures();

  assert.deepEqual(await countRows(["teams", "players", "games", "users", "votes"]), {
    teams: 2,
    players: 2,
    games: 2,
    users: 2,
    votes: 0,
  });

  const exists = async (sql, ids) => (await pool.query(sql, [ids])).rows[0].n;
  assert.equal(await exists("SELECT COUNT(*)::int AS n FROM teams WHERE short_name = ANY($1)", fx.teamShorts), 2);
  assert.equal(await exists("SELECT COUNT(*)::int AS n FROM players WHERE player_id = ANY($1)", fx.playerIds), 2);
  assert.equal(await exists("SELECT COUNT(*)::int AS n FROM games WHERE game_id = ANY($1)", fx.gameIds), 2);
  assert.equal(await exists("SELECT COUNT(*)::int AS n FROM users WHERE user_id = ANY($1)", fx.userIds), 2);
});

// 행 8
test("픽스처 헬퍼는 다시 불러도 같은 상태로 되돌린다", async () => {
  const tables = ["teams", "players", "games", "users"];
  const first = await resetFixtures();
  const firstCounts = await countRows(tables);
  await pool.query(
    "INSERT INTO votes (game_id, player_id, user_id) VALUES ($1, $2, $3)",
    [first.gameIds[0], first.playerIds[0], first.userIds[0]]
  );

  const second = await resetFixtures();

  assert.deepEqual(second, first);
  assert.deepEqual(await countRows(tables), firstCounts);
  assert.equal((await countRows(["votes"])).votes, 0);
});

// 행 4
test("REDIS_ENABLED=false 로 투표가 DB 경로로 kbo_test 에 기록된다", async () => {
  const fx = await resetFixtures();
  const [gameId] = fx.gameIds;
  const [playerId] = fx.playerIds;
  const [userId] = fx.userIds;
  const app = createApp();

  const res = await request(app).post(`/api/vote/${gameId}/${playerId}`).send({ userId });

  assert.equal(res.status, 201);
  assert.equal(res.body.data.method, "db");
  const { rows } = await pool.query(
    "SELECT COUNT(*)::int AS n FROM votes WHERE game_id = $1 AND player_id = $2 AND user_id = $3",
    [gameId, playerId, userId]
  );
  assert.equal(rows[0].n, 1);
  assert.equal((await countRows(["votes"])).votes, 1);
});
