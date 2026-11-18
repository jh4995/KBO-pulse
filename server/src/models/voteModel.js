const { Client } = require("pg");
const { pool } = require("../config/db");

// ──────────────────────────────────────────────
// B 담당: votes 테이블 쿼리
// REDIS_ENABLED=false일 때 DB 직접 투표 처리 (대조군)
// ──────────────────────────────────────────────

/**
 * 투표 INSERT
 * - UNIQUE(user_id, game_id) 제약 위반 시 PostgreSQL이 에러 발생
 * - 호출측(voteService)에서 catch해서 409 응답으로 변환
 */
async function insertVote(gameId, playerId, userId) {
  const result = await pool.query(
    `INSERT INTO votes (game_id, player_id, user_id)
     VALUES ($1, $2, $3)
     RETURNING vote_id, voted_at`,
    [gameId, playerId, userId]
  );
  return result.rows[0];
}

/**
 * 경기별 MVP 랭킹 조회 (대조군)
 * - GROUP BY + COUNT + ORDER BY DESC
 * - k6에서 Redis ZREVRANGE와 응답 시간 비교 대상
 */
async function getRankingByGame(gameId, limit = 10) {
  const result = await pool.query(
    `SELECT
       p.player_id,
       p.name,
       p.team_short,
       COUNT(*) AS vote_count
     FROM votes v
     JOIN players p ON v.player_id = p.player_id
     WHERE v.game_id = $1
     GROUP BY p.player_id, p.name, p.team_short
     ORDER BY vote_count DESC
     LIMIT $2`,
    [gameId, limit]
  );
  return result.rows;
}

/**
 * 중복 투표 확인
 * - SELECT EXISTS로 O(1) 인덱스 탐색 (uidx_user_game 활용)
 */
async function checkDuplicate(gameId, userId) {
  const result = await pool.query(
    `SELECT EXISTS(
       SELECT 1 FROM votes
       WHERE game_id = $1 AND user_id = $2
     ) AS already_voted`,
    [gameId, userId]
  );
  return result.rows[0].already_voted;
}

/**
 * 특정 선수의 경기별 투표 수 조회
 */
async function getVoteCount(gameId, playerId) {
  const result = await pool.query(
    `SELECT COUNT(*) AS count
     FROM votes
     WHERE game_id = $1 AND player_id = $2`,
    [gameId, playerId]
  );
  return parseInt(result.rows[0].count, 10);
}

/**
 * player_id 목록으로 선수 정보 일괄 조회
 * - Redis 랭킹에서 player_id만 반환되므로 이름/팀 보강용
 */
async function getPlayersByIds(playerIds) {
  if (playerIds.length === 0) return [];

  const result = await pool.query(
    `SELECT player_id, name, team_short
     FROM players
     WHERE player_id = ANY($1)`,
    [playerIds]
  );
  return result.rows;
}

// ──────────────────────────────────────────────
// E7a · E7b 랭킹 경로 (RANKING_SOURCE=mv | agg)
// - 응답 모양은 getRankingByGame 과 같다: player_id · name · team_short · vote_count(bigint → 문자열)
// - ORDER BY vote_count DESC LIMIT $2 — 동점 정렬 키를 더하지 않는다 (live 와 같다)
// - 실험 객체(ranking_mv · ranking_agg)는 perf/sql/experiments/E7a.sql · E7b.sql 이 만든다
// ──────────────────────────────────────────────

/**
 * 경기별 MVP 랭킹 조회 (E7a — Materialized View)
 * - ranking_mv 는 주기적 REFRESH 시점의 값이다 (REFRESH 전 투표는 보이지 않는다)
 */
async function getRankingFromMv(gameId, limit = 10) {
  const result = await pool.query(
    `SELECT
       p.player_id,
       p.name,
       p.team_short,
       m.vote_count
     FROM ranking_mv m
     JOIN players p ON m.player_id = p.player_id
     WHERE m.game_id = $1
     ORDER BY vote_count DESC
     LIMIT $2`,
    [gameId, limit]
  );
  return result.rows;
}

/**
 * 경기별 MVP 랭킹 조회 (E7b — 집계 테이블)
 * - ranking_agg 는 votes INSERT 트리거가 같은 트랜잭션에서 +1 한다 (투표 직후 반영)
 */
async function getRankingFromAgg(gameId, limit = 10) {
  const result = await pool.query(
    `SELECT
       p.player_id,
       p.name,
       p.team_short,
       a.vote_count
     FROM ranking_agg a
     JOIN players p ON a.player_id = p.player_id
     WHERE a.game_id = $1
     ORDER BY vote_count DESC
     LIMIT $2`,
    [gameId, limit]
  );
  return result.rows;
}

// ──────────────────────────────────────────────
// E7a REFRESH 전용 연결 · advisory lock
// - REFRESH 는 pool 밖 전용 연결에서 한다 — pool max(20)는 측정 대상 경로라 주기마다 줄면 안 된다
// - advisory lock 은 세션 단위 · DB 단위다 (kbo_db 와 kbo_test 는 서로 간섭하지 않는다)
// ──────────────────────────────────────────────

/** 전용 REFRESH 연결의 application_name (pg_stat_activity 에서 구분) */
const RANKING_REFRESH_APP_NAME = "kbo_ranking_refresh";

/**
 * REFRESH 를 한 번에 하나만 돌리는 advisory lock 키 (bigint 한 개 형식)
 * - 저장소에서 다른 advisory lock 을 쓰지 않는다. 7001 = E7a(7) 의 REFRESH 잠금 1번
 */
const RANKING_REFRESH_LOCK_KEY = 7001;

/**
 * 전용 REFRESH 연결을 만든다 (연결 전 상태 — 호출하는 쪽이 error 리스너를 붙인 뒤 connect 한다)
 * - 접속값은 config/db.js 의 pool 과 같다 (pool.options 에서 읽는다 — pool max 와 무관)
 * - error 리스너가 없으면 연결이 끊길 때(pg_terminate_backend · 리셋의 DROP DATABASE … WITH (FORCE)) 프로세스가 죽는다
 * @returns {import("pg").Client}
 */
function createRefreshClient() {
  const { host, port, user, password, database } = pool.options;
  return new Client({
    host,
    port,
    user,
    password,
    database,
    application_name: RANKING_REFRESH_APP_NAME,
  });
}

/**
 * REFRESH 잠금 시도 (기다리지 않는다)
 * @param {import("pg").Client} client 전용 연결
 * @returns {Promise<boolean>} 잠금을 얻었으면 true
 */
async function tryLockRankingRefresh(client) {
  const result = await client.query(
    "SELECT pg_try_advisory_lock($1::bigint) AS locked",
    [RANKING_REFRESH_LOCK_KEY]
  );
  return result.rows[0].locked;
}

/**
 * ranking_mv 를 다시 계산한다 (CONCURRENTLY — REFRESH 중에도 조회가 막히지 않는다. 유니크 인덱스 필요)
 * - 최상위 문장 그대로 보낸다 (함수 · DO 로 감싸지 않는다)
 * @param {import("pg").Client} client 전용 연결
 */
async function refreshRankingMv(client) {
  await client.query("REFRESH MATERIALIZED VIEW CONCURRENTLY ranking_mv");
}

/**
 * REFRESH 잠금 해제
 * @param {import("pg").Client} client 전용 연결 (잠금을 얻은 그 연결)
 */
async function unlockRankingRefresh(client) {
  await client.query("SELECT pg_advisory_unlock($1::bigint)", [RANKING_REFRESH_LOCK_KEY]);
}

module.exports = {
  insertVote,
  getRankingByGame,
  checkDuplicate,
  getVoteCount,
  getPlayersByIds,
  getRankingFromMv,
  getRankingFromAgg,
  RANKING_REFRESH_APP_NAME,
  RANKING_REFRESH_LOCK_KEY,
  createRefreshClient,
  tryLockRankingRefresh,
  refreshRankingMv,
  unlockRankingRefresh,
};
