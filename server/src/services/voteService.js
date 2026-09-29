const Redis = require("ioredis");
const { redis } = require("../config/redis");
const voteModel = require("../models/voteModel");
const gameModel = require("../models/gameModel");

const REDIS_ENABLED = process.env.REDIS_ENABLED !== "false";
const INSTANCE_ID = process.env.APP_INSTANCE_ID || "local";
const WRITE_BEHIND_INTERVAL = parseInt(
  process.env.WRITE_BEHIND_INTERVAL || "30000"
);

// ──────────────────────────────────────────────
// Redis 키 네이밍 컨벤션
// - A(stats), C(game)의 키와 prefix가 겹치지 않도록 구분
// ──────────────────────────────────────────────
const KEYS = {
  voteLock: (gameId, userId) => `lock:vote:game:${gameId}:user:${userId}`,
  voteCount: (gameId, playerId) =>
    `vote:count:game:${gameId}:player:${playerId}`,
  ranking: (gameId) => `ranking:game:${gameId}`,
  queue: "vote:queue",
};

const LOCK_TTL = 7200;
const CACHE_CHANNEL = "cache:invalidate";
const BATCH_SIZE = 100;

// ──────────────────────────────────────────────
// 모듈 내부 상태 (init/cleanup으로만 관리)
// ──────────────────────────────────────────────
let subscriber = null;
let writeBehindTimer = null;

// ──────────────────────────────────────────────
// 초기화 / 정리
// ──────────────────────────────────────────────

function init() {
  if (!REDIS_ENABLED) return;

  subscriber = new Redis({
    host: process.env.REDIS_HOST || "localhost",
    port: parseInt(process.env.REDIS_PORT || "6379"),
  });

  subscriber.subscribe(CACHE_CHANNEL, (err) => {
    if (err) {
      console.error(`[${INSTANCE_ID}] Pub/Sub 구독 실패:`, err.message);
    } else {
      console.log(`[${INSTANCE_ID}] Pub/Sub 구독 시작: ${CACHE_CHANNEL}`);
    }
  });

  subscriber.on("message", (channel, message) => {
    if (channel === CACHE_CHANNEL) {
      handleCacheInvalidation(message);
    }
  });

  writeBehindTimer = setInterval(() => {
    flushVoteQueue().catch((err) => {
      console.error(`[${INSTANCE_ID}] Write-Behind 에러:`, err.message);
    });
  }, WRITE_BEHIND_INTERVAL);

  console.log(
    `[${INSTANCE_ID}] Vote 초기화 완료 (Write-Behind: ${WRITE_BEHIND_INTERVAL / 1000}초 간격)`
  );
}

async function cleanup() {
  if (writeBehindTimer) {
    clearInterval(writeBehindTimer);
    writeBehindTimer = null;

    try {
      console.log(`[${INSTANCE_ID}] 종료 전 마지막 Write-Behind flush...`);
      await flushVoteQueue();
    } catch (err) {
      console.error(`[${INSTANCE_ID}] 마지막 flush 실패:`, err.message);
    }
  }

  if (subscriber) {
    subscriber.disconnect();
    subscriber = null;
  }
}

// ──────────────────────────────────────────────
// 투표 처리
// ──────────────────────────────────────────────

/**
 * 투표는 해당 경기가 'live' 상태일 때만 허용한다.
 * - 'final'(이미 끝난 경기), 'scheduled'(아직 시작 안 함), 'canceled'(우천취소)는
 *   전부 거부한다. REDIS_ENABLED 여부와 무관하게 games 테이블(DB)이 상태의
 *   기준(source of truth)이므로 항상 DB로 확인한다.
 */
async function assertGameIsLive(gameId) {
  const game = await gameModel.getGameStatus(gameId);

  if (!game) {
    const err = new Error("존재하지 않는 경기입니다");
    err.status = 404;
    err.code = "GAME_NOT_FOUND";
    throw err;
  }

  if (game.status !== "live") {
    const err = new Error(
      game.status === "final"
        ? "이미 종료된 경기라 투표할 수 없습니다"
        : game.status === "canceled"
        ? "우천취소된 경기라 투표할 수 없습니다"
        : "아직 시작하지 않은 경기라 투표할 수 없습니다"
    );
    err.status = 400;
    err.code = "GAME_NOT_LIVE";
    throw err;
  }
}

async function castVote(gameId, playerId, userId) {
  await assertGameIsLive(gameId);

  if (REDIS_ENABLED) {
    return castVoteRedis(gameId, playerId, userId);
  }
  return castVoteDB(gameId, playerId, userId);
}

/**
 * [대조군] DB만 사용하는 투표 처리
 */
async function castVoteDB(gameId, playerId, userId) {
  const isDuplicate = await voteModel.checkDuplicate(gameId, userId);
  if (isDuplicate) {
    const err = new Error("이미 이 경기에 투표하셨습니다");
    err.status = 409;
    err.code = "DUPLICATE_VOTE";
    throw err;
  }

  const row = await voteModel.insertVote(gameId, playerId, userId);

  return {
    voteId: row.vote_id,
    gameId: Number(gameId),
    playerId: Number(playerId),
    userId: Number(userId),
    votedAt: row.voted_at,
    method: "db",
  };
}

/**
 * [실험군] Redis를 사용하는 투표 처리
 */
async function castVoteRedis(gameId, playerId, userId) {
  const lockKey = KEYS.voteLock(gameId, userId);
  const locked = await redis.set(lockKey, INSTANCE_ID, "EX", LOCK_TTL, "NX");

  if (locked === null) {
    const err = new Error("이미 이 경기에 투표하셨습니다");
    err.status = 409;
    err.code = "DUPLICATE_VOTE";
    throw err;
  }

  const countKey = KEYS.voteCount(gameId, playerId);
  const newCount = await redis.incr(countKey);

  const rankKey = KEYS.ranking(gameId);
  await redis.zincrby(rankKey, 1, String(playerId));

  const voteData = JSON.stringify({
    gameId: Number(gameId),
    playerId: Number(playerId),
    userId: Number(userId),
    timestamp: new Date().toISOString(),
  });
  await redis.lpush(KEYS.queue, voteData);

  await redis.publish(
    CACHE_CHANNEL,
    JSON.stringify({
      type: "vote",
      gameId: Number(gameId),
      playerId: Number(playerId),
      instance: INSTANCE_ID,
    })
  );

  return {
    gameId: Number(gameId),
    playerId: Number(playerId),
    userId: Number(userId),
    voteCount: newCount,
    method: "redis",
  };
}

// ──────────────────────────────────────────────
// 랭킹 조회
// ──────────────────────────────────────────────

async function getRanking(gameId, limit = 10) {
  if (REDIS_ENABLED) {
    return getRankingRedis(gameId, limit);
  }
  return getRankingDB(gameId, limit);
}

async function getRankingDB(gameId, limit) {
  return voteModel.getRankingByGame(gameId, limit);
}

async function getRankingRedis(gameId, limit) {
  const rankKey = KEYS.ranking(gameId);
  const raw = await redis.zrevrange(rankKey, 0, limit - 1, "WITHSCORES");

  if (raw.length === 0) return [];

  const entries = [];
  const playerIds = [];

  for (let i = 0; i < raw.length; i += 2) {
    const playerId = parseInt(raw[i], 10);
    const voteCount = parseInt(raw[i + 1], 10);
    entries.push({ player_id: playerId, vote_count: voteCount });
    playerIds.push(playerId);
  }

  const players = await voteModel.getPlayersByIds(playerIds);
  const playerMap = new Map(players.map((p) => [p.player_id, p]));

  return entries.map((e) => {
    const player = playerMap.get(e.player_id);
    return {
      player_id: e.player_id,
      name: player ? player.name : "Unknown",
      team_short: player ? player.team_short : "???",
      vote_count: e.vote_count,
    };
  });
}

// ──────────────────────────────────────────────
// Write-Behind 배치 동기화
// ──────────────────────────────────────────────

async function flushVoteQueue() {
  let processed = 0;
  let skipped = 0;

  for (let i = 0; i < BATCH_SIZE; i++) {
    const raw = await redis.rpop(KEYS.queue);
    if (raw === null) break;

    try {
      const { gameId, playerId, userId } = JSON.parse(raw);
      await voteModel.insertVote(gameId, playerId, userId);
      processed++;
    } catch (err) {
      if (err.code === "23505") {
        skipped++;
      } else {
        console.error("[Write-Behind] DB INSERT 실패:", err.message);
        await redis.rpush(KEYS.queue, raw);
        break;
      }
    }
  }

  if (processed > 0 || skipped > 0) {
    console.log(
      `[Write-Behind][${INSTANCE_ID}] 처리: ${processed}건, 스킵: ${skipped}건`
    );
  }
}

// ──────────────────────────────────────────────
// Pub/Sub 메시지 핸들러
// ──────────────────────────────────────────────

function handleCacheInvalidation(message) {
  try {
    const data = JSON.parse(message);

    if (data.instance === INSTANCE_ID) return;

    console.log(
      `[Pub/Sub][${INSTANCE_ID}] 캐시 무효화 수신: game=${data.gameId}, from=${data.instance}`
    );
  } catch (err) {
    console.error("[Pub/Sub] 메시지 파싱 실패:", err.message);
  }
}

module.exports = {
  init,
  cleanup,
  castVote,
  getRanking,
};