const Redis = require("ioredis");
const { redis } = require("../config/redis");
const voteModel = require("../models/voteModel");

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
// - subscriber, timer를 이 파일 안에서만 생성/정리
// - config/redis.js와 app.js를 건드리지 않음
// ──────────────────────────────────────────────
let subscriber = null;
let writeBehindTimer = null;

// ──────────────────────────────────────────────
// DB 모드 랭킹 경로 (E7a · E7b) — RANKING_SOURCE · RANKING_REFRESH_MS
// - init() 이 그때의 process.env 를 해석한다 (모듈 로드 시점에는 읽지 않는다)
// - live(기본) = getRankingByGame 그대로, mv = ranking_mv + 주기 REFRESH, agg = ranking_agg (트리거)
// - 분기 · 스케줄러는 REDIS_ENABLED=false 일 때만 쓴다 (Redis 경로 불변). 검증 · 기동 줄은 두 모드 모두
// ──────────────────────────────────────────────
const RANKING_SOURCES = ["live", "mv", "agg"];
const DEFAULT_RANKING_CONFIG = Object.freeze({ source: "live", refreshMs: null });
/** setInterval 이 받는 최대 지연 (넘으면 Node 가 1ms 로 바꾼다) */
const MAX_REFRESH_MS = 2147483647;
/** REFRESH advisory lock 키 (voteModel 의 상수 — 테스트 · 외부 세션이 같은 키를 쓴다) */
const RANKING_REFRESH_LOCK_KEY = voteModel.RANKING_REFRESH_LOCK_KEY;
/** 주기 로그 접두어 (perf/scripts/run_experiment.sh 가 이 표지로 refresh_log.txt 를 모은다) */
const REFRESH_LOG_MARK = "[ranking-refresh]";

let rankingConfig = DEFAULT_RANKING_CONFIG;
let rankingRefresher = null;

/**
 * RANKING_SOURCE · RANKING_REFRESH_MS 해석
 * - RANKING_SOURCE 가 없거나 빈 값이면 live. live · mv · agg 밖(대소문자 · 앞뒤 공백 포함)은 거부
 * - mv 일 때만 RANKING_REFRESH_MS 를 본다 — 양의 정수(10진 숫자만, MAX_REFRESH_MS 이하)가 아니면 거부
 * @param {Record<string, string | undefined>} env 보통 process.env
 * @returns {{ source: "live" | "mv" | "agg", refreshMs: number | null }}
 * @throws {Error} 잘못된 값 — 메시지에 변수 이름과 값
 */
function resolveRankingConfig(env) {
  const rawSource = env.RANKING_SOURCE;
  const source = rawSource === undefined || rawSource === "" ? "live" : rawSource;
  if (!RANKING_SOURCES.includes(source)) {
    throw new Error(
      `RANKING_SOURCE='${rawSource}' 는 쓸 수 없다 (live | mv | agg, 비우면 live)`
    );
  }
  if (source !== "mv") {
    return { source, refreshMs: null };
  }

  const rawMs = env.RANKING_REFRESH_MS;
  const refreshMs = /^[1-9][0-9]*$/.test(rawMs || "") ? Number(rawMs) : NaN;
  if (!(refreshMs <= MAX_REFRESH_MS)) {
    throw new Error(
      `RANKING_SOURCE=mv 에는 RANKING_REFRESH_MS 가 양의 정수(ms, ${MAX_REFRESH_MS} 이하)여야 한다 — 받은 값 '${rawMs === undefined ? "(없음)" : rawMs}'`
    );
  }
  return { source, refreshMs };
}

// ──────────────────────────────────────────────
// 초기화 / 정리
// ──────────────────────────────────────────────

/**
 * 앱 기동 시 한 번 호출 (app.js 에서 init() 한 줄)
 * - 랭킹 경로 설정을 해석하고 실효값을 기동 로그 한 줄로 남긴다 — 잘못된 값이면 throw (app.js 는 listen 전에 종료)
 * - REDIS_ENABLED=false: 랭킹 경로를 정하고, mv 면 REFRESH 스케줄러를 시작한다
 * - REDIS_ENABLED=true: Pub/Sub 구독용 별도 Redis 연결 생성 + Write-Behind 주기적 flush 타이머 등록
 *   (랭킹 경로 · 스케줄러는 쓰지 않는다)
 */
function init() {
  const config = resolveRankingConfig(process.env);
  console.log(
    `[${INSTANCE_ID}] RANKING_SOURCE=${config.source} RANKING_REFRESH_MS=${config.refreshMs === null ? "-" : config.refreshMs}`
  );

  if (!REDIS_ENABLED) {
    rankingConfig = config;
    if (config.source === "mv") {
      rankingRefresher = createRankingRefresher({
        intervalMs: config.refreshMs,
        instanceId: INSTANCE_ID,
        log: (line) => console.log(line),
      });
      rankingRefresher.start();
    }
    return;
  }

  // Pub/Sub 전용 Redis 연결 (subscribe 모드 전용)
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

  // Write-Behind 배치 타이머
  writeBehindTimer = setInterval(() => {
    flushVoteQueue().catch((err) => {
      console.error(`[${INSTANCE_ID}] Write-Behind 에러:`, err.message);
    });
  }, WRITE_BEHIND_INTERVAL);

  console.log(
    `[${INSTANCE_ID}] Vote 초기화 완료 (Write-Behind: ${WRITE_BEHIND_INTERVAL / 1000}초 간격)`
  );
}

/**
 * Graceful Shutdown 시 호출
 * - REFRESH 스케줄러 정지 (진행 중인 REFRESH 를 기다린 뒤 타이머 · 전용 연결을 닫는다) · 랭킹 경로를 기본값으로
 * - Write-Behind 타이머 정리 + 마지막 flush
 * - Pub/Sub 구독 해제
 */
async function cleanup() {
  if (rankingRefresher) {
    const refresher = rankingRefresher;
    rankingRefresher = null;
    await refresher.stop();
  }
  rankingConfig = DEFAULT_RANKING_CONFIG;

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

async function castVote(gameId, playerId, userId) {
  if (REDIS_ENABLED) {
    return castVoteRedis(gameId, playerId, userId);
  }
  return castVoteDB(gameId, playerId, userId);
}

/**
 * DB 모드 중복 투표 에러 (순차 중복 · 경쟁 구간 중복이 같은 응답을 내도록 한 곳에서 만든다)
 */
function duplicateVoteError() {
  const err = new Error("이미 이 경기에 투표하셨습니다");
  err.status = 409;
  err.code = "DUPLICATE_VOTE";
  return err;
}

/**
 * [대조군] DB만 사용하는 투표 처리
 *
 * checkDuplicate → insertVote 사이의 경쟁 구간에서 다른 요청이 먼저 커밋하면
 * insertVote 가 UNIQUE(uidx_user_game) 위반(23505)을 낸다 — 이때만 순차 중복과 같은 409 로 바꾼다.
 * 그 밖의 에러는 그대로 던진다. 추가 쿼리는 보내지 않는다 (투표 1건당 쿼리 2개 유지).
 */
async function castVoteDB(gameId, playerId, userId) {
  const isDuplicate = await voteModel.checkDuplicate(gameId, userId);
  if (isDuplicate) {
    throw duplicateVoteError();
  }

  const row = await voteModel.insertVote(gameId, playerId, userId).catch((insertErr) => {
    // 경쟁 구간의 중복 투표 (user_id, game_id UNIQUE 위반)
    if (insertErr.code === "23505" && insertErr.constraint === "uidx_user_game") {
      throw duplicateVoteError();
    }
    throw insertErr;
  });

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
 *
 * 1) SET NX EX  → 분산 락 (중복 투표 방지)
 * 2) INCR       → 투표 카운터 atomic 증가
 * 3) ZINCRBY    → Sorted Set 랭킹 갱신
 * 4) LPUSH      → Write-Behind 큐에 추가
 * 5) PUBLISH    → Pub/Sub 캐시 무효화 알림
 */
async function castVoteRedis(gameId, playerId, userId) {
  // 1) 분산 락
  const lockKey = KEYS.voteLock(gameId, userId);
  const locked = await redis.set(lockKey, INSTANCE_ID, "EX", LOCK_TTL, "NX");

  if (locked === null) {
    const err = new Error("이미 이 경기에 투표하셨습니다");
    err.status = 409;
    err.code = "DUPLICATE_VOTE";
    throw err;
  }

  // 2) 투표 카운터 증가
  const countKey = KEYS.voteCount(gameId, playerId);
  const newCount = await redis.incr(countKey);

  // 3) Sorted Set 랭킹 갱신
  const rankKey = KEYS.ranking(gameId);
  await redis.zincrby(rankKey, 1, String(playerId));

  // 4) Write-Behind 큐에 추가
  const voteData = JSON.stringify({
    gameId: Number(gameId),
    playerId: Number(playerId),
    userId: Number(userId),
    timestamp: new Date().toISOString(),
  });
  await redis.lpush(KEYS.queue, voteData);

  // 5) Pub/Sub 캐시 무효화 알림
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

/**
 * [대조군] DB에서 랭킹 조회 — init() 이 정한 RANKING_SOURCE 로 읽는 곳을 고른다
 * - live(기본): GROUP BY + ORDER BY (getRankingByGame 그대로)
 * - mv: ranking_mv (E7a) · agg: ranking_agg (E7b)
 */
async function getRankingDB(gameId, limit) {
  switch (rankingConfig.source) {
    case "mv":
      return voteModel.getRankingFromMv(gameId, limit);
    case "agg":
      return voteModel.getRankingFromAgg(gameId, limit);
    default:
      return voteModel.getRankingByGame(gameId, limit);
  }
}

/**
 * [실험군] Redis Sorted Set에서 ZREVRANGE로 랭킹 조회
 * - O(log N + M) → DB GROUP BY 대비 압도적으로 빠름
 */
async function getRankingRedis(gameId, limit) {
  const rankKey = KEYS.ranking(gameId);
  const raw = await redis.zrevrange(rankKey, 0, limit - 1, "WITHSCORES");

  if (raw.length === 0) return [];

  // raw: ["playerId1", "score1", "playerId2", "score2", ...]
  const entries = [];
  const playerIds = [];

  for (let i = 0; i < raw.length; i += 2) {
    const playerId = parseInt(raw[i], 10);
    const voteCount = parseInt(raw[i + 1], 10);
    entries.push({ player_id: playerId, vote_count: voteCount });
    playerIds.push(playerId);
  }

  // DB에서 선수명/팀 보강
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
// E7a REFRESH 스케줄러 (RANKING_SOURCE=mv · REDIS_ENABLED=false)
// - 앱마다 intervalMs 주기로 tick: advisory lock 을 얻은 쪽만 REFRESH … CONCURRENTLY → 잠금 해제
//   (두 앱이 같은 주기에 돌아도 REFRESH 는 한 번에 하나. 겹침만 막는다 — 앱마다 주기를 센다)
// - 같은 앱의 이전 tick 이 안 끝났으면 그 주기는 건너뛴다 (skipped_running)
// - pool 밖 전용 연결 하나를 쓴다 (첫 tick 에 연결, 끊기거나 실패하면 버리고 다음 tick 에 다시 연결)
// - tick 마다 정확히 한 줄 로그:
//   [ranking-refresh][<instanceId>] start=<UTC ISO ms Z> ms=<정수> result=<refreshed|skipped_locked|skipped_running|error>[ error=<메시지>]
// ──────────────────────────────────────────────

/**
 * REFRESH 스케줄러를 만든다 (시작은 start())
 * @param {{ intervalMs: number, instanceId: string, log: (line: string) => void }} options
 *   log 는 tick 마다 한 번, 한 줄 문자열로 부른다
 * @returns {{
 *   start: () => void,
 *   tick: () => Promise<{ result: "refreshed" | "skipped_locked" | "skipped_running" | "error", startedAt: string, ms: number }>,
 *   stop: () => Promise<void>
 * }}
 */
function createRankingRefresher({ intervalMs, instanceId, log }) {
  let client = null;
  let timer = null;
  let inFlight = null;

  /**
   * 전용 연결을 버린다 (끝내기를 기다리지 않는다 — 이미 끊긴 연결의 end 는 끝나지 않을 수 있다).
   * 세션이 끝나면 그 세션의 advisory lock 도 풀린다
   * @param {import("pg").Client} c
   */
  function discard(c) {
    if (client === c) client = null;
    c.end().catch(() => {});
  }

  /**
   * 전용 연결 (없으면 만든다 — error 리스너를 connect 전에 붙인다)
   * @returns {Promise<import("pg").Client>}
   */
  async function ensureClient() {
    if (client) return client;
    const c = voteModel.createRefreshClient();
    c.on("error", () => discard(c));
    try {
      await c.connect();
    } catch (err) {
      discard(c);
      throw err;
    }
    client = c;
    return c;
  }

  /**
   * 잠금 → REFRESH → 해제 한 번 (throw 하지 않는다)
   * @returns {Promise<{ result: string, error: string | null }>}
   */
  async function refreshOnce() {
    let c = null;
    try {
      c = await ensureClient();
      const locked = await voteModel.tryLockRankingRefresh(c);
      if (!locked) {
        return { result: "skipped_locked", error: null };
      }
      // REFRESH 가 실패해도 잠금은 푼다 — 먼저 난 에러를 알린다
      let failure = null;
      try {
        await voteModel.refreshRankingMv(c);
      } catch (err) {
        failure = err;
      }
      try {
        await voteModel.unlockRankingRefresh(c);
      } catch (err) {
        failure = failure || err;
      }
      if (failure) throw failure;
      return { result: "refreshed", error: null };
    } catch (err) {
      // 실패한 연결은 버린다 — 해제가 실패했어도 세션이 끝나며 잠금이 풀린다
      if (c) discard(c);
      return { result: "error", error: String((err && err.message) || err) };
    }
  }

  /**
   * tick 한 번의 결과를 로그 한 줄로 남기고 돌려준다
   * @param {Date} startedAt
   * @param {string} result
   * @param {string | null} error
   */
  function finish(startedAt, result, error) {
    const ms = Date.now() - startedAt.getTime();
    const start = startedAt.toISOString();
    const errorPart = error ? ` error=${error.replace(/\s+/g, " ")}` : "";
    log(`${REFRESH_LOG_MARK}[${instanceId}] start=${start} ms=${ms} result=${result}${errorPart}`);
    return { result, startedAt: start, ms };
  }

  /**
   * 주기 한 번 — 이전 tick 이 진행 중이면 건너뛴다
   */
  function tick() {
    const startedAt = new Date();
    if (inFlight) {
      return Promise.resolve(finish(startedAt, "skipped_running", null));
    }
    const current = refreshOnce()
      .then(({ result, error }) => finish(startedAt, result, error))
      .finally(() => {
        if (inFlight === current) inFlight = null;
      });
    inFlight = current;
    return current;
  }

  /** 타이머 시작 (이미 시작했으면 아무것도 하지 않는다) */
  function start() {
    if (timer) return;
    timer = setInterval(() => {
      tick().catch((err) => {
        console.error(`${REFRESH_LOG_MARK}[${instanceId}] 로그 실패:`, err.message);
      });
    }, intervalMs);
  }

  /**
   * 타이머를 멈추고, 진행 중인 tick 을 기다린 뒤 전용 연결을 닫는다 (여러 번 불러도 된다)
   */
  async function stop() {
    if (timer) {
      clearInterval(timer);
      timer = null;
    }
    if (inFlight) {
      await inFlight.catch(() => {});
    }
    if (client) {
      const c = client;
      client = null;
      await c.end().catch(() => {});
    }
  }

  return { start, tick, stop };
}

// ──────────────────────────────────────────────
// Write-Behind 배치 동기화
// ──────────────────────────────────────────────

/**
 * Redis vote:queue에서 투표 데이터를 꺼내 DB에 INSERT
 * - RPOP으로 FIFO 순서 (LPUSH → RPOP)
 * - 한 번에 최대 BATCH_SIZE건
 * - UNIQUE 위반(이미 동기화된 건)은 무시
 */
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
        // PostgreSQL UNIQUE 위반 → 이미 동기화된 건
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

/**
 * cache:invalidate 메시지 수신 시 호출
 * - 자기가 보낸 메시지는 무시
 * - 향후 인메모리 캐시 도입 시 여기서 무효화 로직 추가
 */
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
  resolveRankingConfig,
  createRankingRefresher,
  RANKING_REFRESH_LOCK_KEY,
};
