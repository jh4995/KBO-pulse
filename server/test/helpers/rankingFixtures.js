// ──────────────────────────────────────────────
// E7-CODE 랭킹 경로(live · mv · agg) 테스트용 픽스처 · 실험 DDL 적용 · 상태 조회 (kbo_test 전용)
// - resetFixtures()(teams · players · games · users 각 2행) 위에 선수 6명 · 유저 40명을 더한다.
//   resetFixtures 는 고치지 않는다 — testdb.test.js 가 그 행 수(2 · 2 · 2 · 2)에 기댄다
// - 실험 DDL 은 측정과 같은 파일(perf/sql/experiments/E7a.sql · E7b.sql) 원문을 그대로 적용한다 (계획 R8).
//   적용 전에 이 파일이 그 실험의 객체를 DROP … IF EXISTS 로 지운다 — 리셋 직후처럼 빈 상태에서 적용한다
// - 실험 객체 이름은 계획 D3: MV ranking_mv · 유니크 인덱스 uidx_ranking_mv_game_player ·
//   집계 테이블 ranking_agg · 함수 ranking_agg_on_vote_insert() · 트리거 trg_votes_ranking_agg
// - resetFixtures 의 TRUNCATE 는 ranking_agg 를 비우지 않고 MV 를 갱신하지 않는다 —
//   테스트는 투표를 넣은 뒤 DDL 을 (다시) 적용해 초기 적재 · MV 생성을 한다
// - prepareTestEnv() 뒤에 require 한다 (config/db 가 env 를 읽음)
// ──────────────────────────────────────────────
const fs = require("fs");
const path = require("path");
const { pool } = require("../../src/config/db");
const { resetFixtures } = require("./fixtures");
const { TEST_DB_NAME } = require("./env");
const { SCHEMA_PATH, clientFor } = require("./testdb");

/** 측정과 테스트가 같이 쓰는 실험 DDL (계획 R8) */
const EXPERIMENTS_DIR = path.resolve(__dirname, "../../../perf/sql/experiments");
const E7A_SQL_PATH = path.join(EXPERIMENTS_DIR, "E7a.sql");
const E7B_SQL_PATH = path.join(EXPERIMENTS_DIR, "E7b.sql");

/** resetFixtures 위에 더하는 선수 · 유저 수 (계획 §6 RS · RR 공통 준비) */
const RANKING_PLAYER_COUNT = 6;
const RANKING_USER_COUNT = 40;

/** 전용 REFRESH 연결의 application_name (계획 R4) */
const REFRESH_APP_NAME = "kbo_ranking_refresh";

/** E7a 객체 삭제 */
const DROP_E7A_SQL = "DROP MATERIALIZED VIEW IF EXISTS ranking_mv";

/** E7b 객체 삭제 — 트리거 → 함수 → 집계 테이블 순 (트리거가 함수에 기댄다) */
const DROP_E7B_SQL = `DROP TRIGGER IF EXISTS trg_votes_ranking_agg ON votes;
DROP FUNCTION IF EXISTS ranking_agg_on_vote_insert();
DROP TABLE IF EXISTS ranking_agg`;

// ──────────────────────────────────────────────
// 픽스처
// ──────────────────────────────────────────────

/**
 * resetFixtures() 뒤에 선수 6명 · 유저 40명을 더한다.
 * @returns {Promise<{ gameIds: number[], playerIds: number[], userIds: number[] }>}
 *   gameIds = resetFixtures 의 경기 2개, playerIds = 새 선수 6명, userIds = 새 유저 40명 (모두 오름차순)
 */
async function prepareRankingFixtures() {
  const fx = await resetFixtures();

  const players = await pool.query(
    `INSERT INTO players (name, team_short)
     SELECT '랭킹선수' || i, CASE WHEN i % 2 = 0 THEN 'KT' ELSE 'LG' END
     FROM generate_series(1, $1::int) AS i
     RETURNING player_id`,
    [RANKING_PLAYER_COUNT]
  );

  const users = await pool.query(
    `INSERT INTO users (username)
     SELECT 'ranking_user_' || i
     FROM generate_series(1, $1::int) AS i
     RETURNING user_id`,
    [RANKING_USER_COUNT]
  );

  return {
    gameIds: fx.gameIds,
    playerIds: players.rows.map((r) => r.player_id).sort((a, b) => a - b),
    userIds: users.rows.map((r) => r.user_id).sort((a, b) => a - b),
  };
}

/**
 * votes 에 직접 넣는다 (앱 경로 아님 — 준비용). counts 순서대로 userIds 를 앞에서부터 하나씩 쓴다.
 * @param {number} gameId
 * @param {Array<[number, number]>} counts [playerId, 표 수] 목록
 * @param {number[]} userIds 쓸 유저 (같은 경기에 한 번씩만 쓴다)
 * @returns {Promise<number>} 쓴 유저 수 (다음 투표는 userIds[반환값] 부터)
 */
async function seedVotes(gameId, counts, userIds) {
  let used = 0;
  for (const [playerId, n] of counts) {
    if (n <= 0) continue;
    const slice = userIds.slice(used, used + n);
    if (slice.length !== n) {
      throw new Error(`seedVotes: 유저가 모자란다 (필요 ${used + n}, 있음 ${userIds.length})`);
    }
    await pool.query(
      `INSERT INTO votes (game_id, player_id, user_id)
       SELECT $1, $2, u FROM unnest($3::int[]) AS u`,
      [gameId, playerId, slice]
    );
    used += n;
  }
  return used;
}

// ──────────────────────────────────────────────
// 실험 DDL
// ──────────────────────────────────────────────

/**
 * E7a 객체를 지우고 perf/sql/experiments/E7a.sql 원문을 적용한다.
 * @returns {Promise<void>}
 */
async function applyE7a() {
  const sql = fs.readFileSync(E7A_SQL_PATH, "utf8");
  await pool.query(DROP_E7A_SQL);
  await pool.query(sql);
}

/**
 * E7b 객체를 지우고 perf/sql/experiments/E7b.sql 원문을 적용한다.
 * @returns {Promise<void>}
 */
async function applyE7b() {
  const sql = fs.readFileSync(E7B_SQL_PATH, "utf8");
  await pool.query(DROP_E7B_SQL);
  await pool.query(sql);
}

/**
 * E7a · E7b 객체를 pool 로 지운다 (테스트 안에서).
 * @returns {Promise<void>}
 */
async function dropExperimentObjectsViaPool() {
  await pool.query(DROP_E7A_SQL);
  await pool.query(DROP_E7B_SQL);
}

/**
 * E7a · E7b 객체를 새 Client 로 지운다 — 파일 after 에서 쓴다
 * (setup.js 의 after(closeConnections) 가 먼저 돌아 pool 이 닫혀 있어도 동작한다).
 * @returns {Promise<void>}
 */
async function dropExperimentObjects() {
  const client = clientFor(TEST_DB_NAME);
  await client.connect();
  try {
    await client.query(DROP_E7A_SQL);
    await client.query(DROP_E7B_SQL);
  } finally {
    await client.end();
  }
}

// ──────────────────────────────────────────────
// 상태 조회
// ──────────────────────────────────────────────

/**
 * 01_tables.sql 의 CREATE TABLE 이름 (오름차순, 소문자) — testdb.test.js 행 6 과 같은 식
 * @returns {string[]}
 */
function schemaTableNames() {
  const sql = fs.readFileSync(SCHEMA_PATH, "utf8");
  return [...sql.matchAll(/CREATE\s+TABLE\s+(\w+)/gi)].map((m) => m[1].toLowerCase()).sort();
}

/**
 * kbo_test 의 실험 객체 상태 (계획 #24 · #25)
 * @returns {Promise<{ baseTables: string[], matviews: string[], mvUniqueIndex: boolean, aggTable: boolean, votesTriggers: string[], aggFunction: boolean }>}
 */
async function experimentObjectState() {
  const tables = await pool.query(
    `SELECT table_name FROM information_schema.tables
     WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
     ORDER BY table_name`
  );
  const matviews = await pool.query(
    "SELECT matviewname FROM pg_matviews WHERE schemaname = 'public' ORDER BY matviewname"
  );
  const mvIndex = await pool.query(
    `SELECT COUNT(*)::int AS n
     FROM pg_index i
     JOIN pg_class c ON c.oid = i.indexrelid
     JOIN pg_class t ON t.oid = i.indrelid
     WHERE c.relname = 'uidx_ranking_mv_game_player' AND t.relname = 'ranking_mv' AND i.indisunique`
  );
  const triggers = await pool.query(
    `SELECT tgname FROM pg_trigger
     WHERE tgrelid = 'public.votes'::regclass AND NOT tgisinternal
     ORDER BY tgname`
  );
  const fn = await pool.query(
    "SELECT COUNT(*)::int AS n FROM pg_proc WHERE proname = 'ranking_agg_on_vote_insert'"
  );
  const baseTables = tables.rows.map((r) => r.table_name);
  return {
    baseTables,
    matviews: matviews.rows.map((r) => r.matviewname),
    mvUniqueIndex: mvIndex.rows[0].n === 1,
    aggTable: baseTables.includes("ranking_agg"),
    votesTriggers: triggers.rows.map((r) => r.tgname),
    aggFunction: fn.rows[0].n > 0,
  };
}

/**
 * votes GROUP BY 기준값 — (선수 → 표 수 문자열). live 응답처럼 bigint 를 문자열로 둔다
 * @param {number} gameId
 * @returns {Promise<Map<number, string>>}
 */
async function groupByCounts(gameId) {
  const { rows } = await pool.query(
    "SELECT player_id, COUNT(*)::text AS n FROM votes WHERE game_id = $1 GROUP BY player_id",
    [gameId]
  );
  return new Map(rows.map((r) => [r.player_id, r.n]));
}

/**
 * ranking_agg 의 (경기, 선수) 표 수. 행이 없으면 null
 * @param {number} gameId
 * @param {number} playerId
 * @returns {Promise<number | null>}
 */
async function aggCount(gameId, playerId) {
  const { rows } = await pool.query(
    "SELECT vote_count::int AS n FROM ranking_agg WHERE game_id = $1 AND player_id = $2",
    [gameId, playerId]
  );
  return rows.length ? rows[0].n : null;
}

/**
 * votes 의 (경기, 선수) 표 수
 * @param {number} gameId
 * @param {number} playerId
 * @returns {Promise<number>}
 */
async function voteCount(gameId, playerId) {
  const { rows } = await pool.query(
    "SELECT COUNT(*)::int AS n FROM votes WHERE game_id = $1 AND player_id = $2",
    [gameId, playerId]
  );
  return rows[0].n;
}

/**
 * kbo_test 에 붙은 전용 REFRESH 연결(application_name = kbo_ranking_refresh) 수.
 * kbo_db 의 앱 컨테이너 세션은 세지 않는다 (advisory lock · 세션은 DB 단위 — 계획 §9)
 * @param {{ query: Function }} [queryable] 기본 pool
 * @returns {Promise<number>}
 */
async function refreshSessionCount(queryable = pool) {
  const { rows } = await queryable.query(
    `SELECT COUNT(*)::int AS n FROM pg_stat_activity
     WHERE datname = current_database() AND application_name = $1`,
    [REFRESH_APP_NAME]
  );
  return rows[0].n;
}

module.exports = {
  E7A_SQL_PATH,
  E7B_SQL_PATH,
  RANKING_PLAYER_COUNT,
  RANKING_USER_COUNT,
  REFRESH_APP_NAME,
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
  refreshSessionCount,
};
