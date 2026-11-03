// ──────────────────────────────────────────────
// 투표 테스트용 최소 픽스처 (kbo_test 전용)
// - teams · players · games · users 각 2행, votes 0행
// - RESTART IDENTITY 로 비우므로 다시 불러도 같은 id 가 나온다
// - prepareTestEnv() 뒤에 require 한다 (config/db 가 env 를 읽음)
// ──────────────────────────────────────────────
const { pool } = require("../../src/config/db");

/** 01_tables.sql 의 모든 테이블 — FK 로 얽혀 있어 한 번에 비운다 */
const ALL_TABLES = [
  "votes",
  "game_innings",
  "game_batters",
  "game_pitchers",
  "season_batting",
  "season_pitching",
  "players",
  "games",
  "users",
  "teams",
];

/**
 * @param {{ rows: object[] }} result
 * @param {string} column
 * @returns {number[]} 오름차순 id 목록
 */
function sortedIds(result, column) {
  return result.rows.map((r) => r[column]).sort((a, b) => a - b);
}

/**
 * 모든 테이블을 비우고 최소 행을 다시 넣는다.
 * @returns {Promise<{ teamShorts: string[], playerIds: number[], gameIds: number[], userIds: number[] }>}
 */
async function resetFixtures() {
  await pool.query(`TRUNCATE ${ALL_TABLES.join(", ")} RESTART IDENTITY CASCADE`);

  const teams = await pool.query(
    `INSERT INTO teams (short_name, full_name)
     VALUES ('LG', 'LG 트윈스'), ('KT', 'KT 위즈')
     RETURNING short_name`
  );

  const players = await pool.query(
    `INSERT INTO players (name, team_short)
     VALUES ('테스트선수A', 'LG'), ('테스트선수B', 'KT')
     RETURNING player_id`
  );

  const games = await pool.query(
    `INSERT INTO games (game_date, home_team, away_team)
     VALUES ('2025-04-01', 'LG', 'KT'), ('2025-04-02', 'KT', 'LG')
     RETURNING game_id`
  );

  const users = await pool.query(
    `INSERT INTO users (username)
     VALUES ('test_user_1'), ('test_user_2')
     RETURNING user_id`
  );

  return {
    teamShorts: teams.rows.map((r) => r.short_name).sort(),
    playerIds: sortedIds(players, "player_id"),
    gameIds: sortedIds(games, "game_id"),
    userIds: sortedIds(users, "user_id"),
  };
}

module.exports = { ALL_TABLES, resetFixtures };
