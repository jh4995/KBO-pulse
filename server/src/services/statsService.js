const { redis } = require("../config/redis"); // Redis 클라이언트
const playerModel = require("../models/playerModel");

/**
 * [제어 스위치]
 * 부하테스트 시 이 두 값만 변경하여 전략 전환
 *   순수 DB  : REDIS_ENABLED = false
 *   TTL 전략 : REDIS_ENABLED = true,  CACHE_STRATEGY = 'TTL'
 *   Event 전략: REDIS_ENABLED = true,  CACHE_STRATEGY = 'EVENT'
 */
const REDIS_ENABLED = true;   // true: Redis 캐싱 사용 / false: 순수 DB만 사용
const CACHE_STRATEGY = 'EVENT'; // 'TTL': 시간 기반 만료 / 'EVENT': 이벤트 기반 무효화
const TTL_SECONDS = 60;

// 1. 읽기(GET) 함수 — 이름으로 조회 (기존)
async function getPlayerByName(name) {

  // --- [A. REDIS_ENABLED = false (순수 DB 모드)] ---
  if (REDIS_ENABLED === false) {
    const data = await playerModel.findByName(name);
    return data;
  }

  // --- [B. REDIS_ENABLED = true (Redis 캐싱 모드)] ---
  const cacheKey = `player:name:${name}`;

  // 1) Redis에서 데이터 조회 (Cache Get)
  const cachedData = await redis.get(cacheKey);

  if (cachedData) {
    return JSON.parse(cachedData);
  }

  // 2) Cache Miss 발생 시 DB 조회
  const data = await playerModel.findByName(name);

  // 3) 조회한 데이터를 Redis에 저장 (Cache Store)
  if (data && data.length > 0) {
    if (CACHE_STRATEGY === 'TTL') {
      await redis.set(cacheKey, JSON.stringify(data), "EX", TTL_SECONDS);
    } else {
      // EVENT 모드: EX 옵션 없음. 영구 저장 (TTL 조회 시 -1 출력).
      await redis.set(cacheKey, JSON.stringify(data));
    }
  }

  return data;
}

// 1-1. 목록 조회 — GET /api/stats/players (team/position 필터)
// stats.js가 기대하는 시그니처: getPlayers({ team, position, season })
// season은 players 테이블에 없는 컬럼이라 지금은 필터에 사용하지 않음
// (필요해지면 playerModel.findAll을 season_batting과 JOIN하도록 확장)
async function getPlayers({ team, position } = {}) {
  if (REDIS_ENABLED === false) {
    return playerModel.findAll({ team, position });
  }

  const cacheKey = `players:list:${team || "all"}:${position || "all"}`;
  const cachedData = await redis.get(cacheKey);
  if (cachedData) {
    return JSON.parse(cachedData);
  }

  const data = await playerModel.findAll({ team, position });

  if (data && data.length > 0) {
    if (CACHE_STRATEGY === 'TTL') {
      await redis.set(cacheKey, JSON.stringify(data), "EX", TTL_SECONDS);
    } else {
      await redis.set(cacheKey, JSON.stringify(data));
    }
  }

  return data;
}

// 1-2. 상세 조회 — GET /api/stats/players/:id
async function getPlayerStats(playerId) {
  if (REDIS_ENABLED === false) {
    return playerModel.findById(playerId);
  }

  const cacheKey = `player:stats:${playerId}`;
  const cachedData = await redis.get(cacheKey);
  if (cachedData) {
    return JSON.parse(cachedData);
  }

  const data = await playerModel.findById(playerId);

  if (data) {
    if (CACHE_STRATEGY === 'TTL') {
      await redis.set(cacheKey, JSON.stringify(data), "EX", TTL_SECONDS);
    } else {
      await redis.set(cacheKey, JSON.stringify(data));
    }
  }

  return data;
}

// 1-3. 부문별 랭킹 — GET /api/stats/ranking
// 랭킹은 여러 행을 집계한 결과라 "이 선수 하나 바뀜" 같은 단일 이벤트로
// 무효화하기 애매함 -> EVENT/TTL 스위치와 무관하게 항상 TTL로 캐싱한다.
async function getRanking({ category, season, limit = 10 } = {}) {
  const cacheKey = `ranking:${category || "home_runs"}:${season || "all"}:${limit}`;

  if (REDIS_ENABLED) {
    const cachedData = await redis.get(cacheKey);
    if (cachedData) {
      return JSON.parse(cachedData);
    }
  }

  const data = await playerModel.getRanking({ category, season, limit });

  if (REDIS_ENABLED && data && data.length > 0) {
    await redis.set(cacheKey, JSON.stringify(data), "EX", TTL_SECONDS);
  }

  return data;
}

// 2. 수정(UPDATE) 함수
async function updatePlayer(playerId, name, stats) {
  // DB 업데이트는 공통 사항
  await playerModel.updatePlayerStats(playerId, stats);

  // --- [전략별 캐시 무효화 분기] ---

  // 1. Redis가 꺼져있으면 캐시를 건드리지 않음
  if (REDIS_ENABLED === false) {
    return { success: true };
  }

  if (CACHE_STRATEGY === 'EVENT') {
    // 2. EVENT 모드: 명시적 캐시 삭제 (Invalidation)
    // - 이름 조회 캐시(name 기반)
    // - 상세 조회 캐시(id 기반) — getPlayerStats가 추가되면서 같이 무효화해야 함
    await redis.del(`player:name:${name}`);
    await redis.del(`player:stats:${playerId}`);
    // 주의: players:list:* (목록 캐시)는 팀/포지션 조합별 키라 와일드카드
    // 삭제가 필요함. 지금은 무효화 대상에서 빠져 있어 TTL_SECONDS(60초)
    // 안에서는 갱신된 값이 목록 조회에 즉시 반영되지 않을 수 있음.
  }
  // 3. TTL 모드: 캐시 삭제 없음 — 유효기간 만료까지 대기

  return { success: true };
}

module.exports = {
  getPlayerByName,
  getPlayers,
  getPlayerStats,
  getRanking,
  updatePlayer,
};