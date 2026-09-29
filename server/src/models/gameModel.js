const { pool } = require("../config/db");

async function getLiveGames() {
  const query = `
    SELECT game_id, home_team, away_team, status, home_score, away_score
    FROM games 
    WHERE status = 'live' -- 시뮬레이션 중인 경기는 'live' 상태임
  `;
  try {
    const result = await pool.query(query);
    return result.rows;
  } catch (err) {
    console.error("DB getLiveGames Error:", err);
    return [];
  }
} 

// 특정 경기 상세 조회
async function getGameStatus(gameId) {
  const query = `
    SELECT game_id, home_team, away_team, status, home_score, away_score
    FROM games 
    WHERE game_id = $1
  `;
  try {
    const result = await pool.query(query, [parseInt(gameId)]);
    return result.rows[0] || null;
  } catch (err) {
    console.error("DB getGameStatus Error:", err);
    return null;
  }
}

// ──────────────────────────────────────────────
// 특정 날짜의 경기 전체 조회 (상태 무관)
// KBO는 하루 5경기(10구단)가 기본이라, live만 보여주는 getLiveGames와
// 달리 scheduled/live/final/canceled를 다 보여줄 때 사용한다.
// ──────────────────────────────────────────────
async function getGamesByDate(date) {
  const query = `
    SELECT game_id, game_date, home_team, away_team, status, home_score, away_score
    FROM games
    WHERE game_date = $1
    ORDER BY game_id
  `;
  try {
    const result = await pool.query(query, [date]);
    return result.rows;
  } catch (err) {
    console.error("DB getGamesByDate Error:", err);
    return [];
  }
}

async function updateLiveScore(statusData) {
  const { gameId, homeScore, awayScore, status } = statusData;

  const query = `
    UPDATE games 
    SET home_score = $1, away_score = $2, status = $3
    WHERE game_id = $4
  `;

  try {
    const result = await pool.query(query, [
      parseInt(homeScore), 
      parseInt(awayScore), 
      status, 
      parseInt(gameId)
    ]);
    
    return result.rowCount > 0;
  } catch (err) {
    console.error("DB 점수 업데이트 오류:", err.message);
    return false;
  }
}

module.exports = {
  getLiveGames,
  getGameStatus,
  getGamesByDate,
  updateLiveScore,
};