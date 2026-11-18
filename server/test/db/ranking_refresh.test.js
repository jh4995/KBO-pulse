// ──────────────────────────────────────────────
// E7-CODE mv REFRESH 스케줄러 — advisory lock · 겹침 건너뜀 · 로그 · 전용 연결 · 정리 (명세표 행 #25–#35, 위치 RR)
// - 실제 커밋을 한다. 행마다 prepareRankingFixtures() 로 비우고 시작한다 (resetFixtures + 선수 6 · 유저 40)
// - 스케줄러: voteService.createRankingRefresher({ intervalMs, instanceId, log }) → { start(), tick(), stop() } (계획 §5)
//   log 는 주기마다 한 번, 한 줄 문자열로 부른다고 본다 (인자가 여럿이면 공백으로 이어 한 줄로 센다)
// - 진행 중인 REFRESH 재현(#26 · #29 · #31): 별도 Client(블로커)가 `LOCK TABLE votes IN ACCESS EXCLUSIVE MODE` 트랜잭션을 쥔 채
//   tick() 을 부르고, REFRESH 세션이 그 블로커에 막혀 Lock 대기하는 것을 pg_stat_activity 로 확인한 뒤 ROLLBACK 한다
//   (타이밍에 기대지 않는 결정적 재현 — 출처: test/db/vote.test.js postWhileBlocked)
// - 세션 · advisory lock 조회는 kbo_test(current_database()) 로 거른다 — kbo_db 의 앱 컨테이너(E7a smoke 뒤 mv 일 수 있다)를 세지 않는다
// - 파일 after: 만든 스케줄러 stop · voteService.cleanup · env 복구 · 실험 객체 삭제
// ──────────────────────────────────────────────
const { test, after } = require("node:test");
const assert = require("node:assert/strict");
const { pool } = require("../../src/config/db");
const voteService = require("../../src/services/voteService");
const voteModel = require("../../src/models/voteModel");
const { TEST_DB_NAME } = require("../helpers/env");
const { clientFor } = require("../helpers/testdb");
const {
  REFRESH_APP_NAME,
  prepareRankingFixtures,
  seedVotes,
  applyE7a,
  dropExperimentObjectsViaPool,
  dropExperimentObjects,
  schemaTableNames,
  experimentObjectState,
  refreshSessionCount,
} = require("../helpers/rankingFixtures");

/** tick 만 부르는 행의 주기 — 타이머가 행 안에서 돌지 않게 1시간 */
const IDLE_INTERVAL_MS = 3600000;

/** 타이머 행(#33 · #34 · #35)의 주기 */
const FAST_INTERVAL_MS = 100;

/** REFRESH 세션의 Lock 대기 · 전용 세션 등장을 기다리는 상한 · 폴링 간격 (ms) */
const WAIT_TIMEOUT_MS = 5000;
const POLL_INTERVAL_MS = 50;

/** 막힌 REFRESH 가 있는 동안 두 번째 tick 이 끝나야 하는 상한 (ms) — 넘으면 "끝나지 않음" */
const SECOND_TICK_LIMIT_MS = 3000;

/** #33 — 연결을 끊은 뒤 지켜보는 시간 (ms) */
const AFTER_TERMINATE_MS = 1000;

/** #34 — 타이머 REFRESH 반영을 기다리는 상한 (ms) */
const TIMER_REFLECT_MS = 3000;

/** #35 — cleanup 뒤 지켜보는 시간 (ms) */
const AFTER_CLEANUP_MS = 500;

/** 행 하나의 제한 시간 (ms) */
const ROW_TIMEOUT_MS = 30000;

/** 주기 로그 형식 (계획 §5 · 명세표 #30) */
const LOG_LINE_RE = (id) =>
  new RegExp(
    `^\\[ranking-refresh\\]\\[${id}\\] start=\\d{4}-\\d\\d-\\d\\dT\\d\\d:\\d\\d:\\d\\d\\.\\d{3}Z ms=\\d+ result=(refreshed|skipped_locked|skipped_running|error)`
  );

/** 파일 after 가 멈출 스케줄러 */
const createdRefreshers = [];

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
 * 스케줄러를 만든다 (없으면 그 사실이 실패 메시지가 되게 먼저 확인한다). 로그 줄은 lines 에 모인다.
 * @param {string} instanceId
 * @param {number} [intervalMs]
 * @returns {{ refresher: { start: Function, tick: Function, stop: Function }, lines: string[] }}
 */
function makeRefresher(instanceId, intervalMs = IDLE_INTERVAL_MS) {
  assert.equal(typeof voteService.createRankingRefresher, "function", "voteService.createRankingRefresher 가 없다");
  const lines = [];
  const refresher = voteService.createRankingRefresher({
    intervalMs,
    instanceId,
    log: (...args) => lines.push(args.map(String).join(" ")),
  });
  createdRefreshers.push(refresher);
  return { refresher, lines };
}

/**
 * 스케줄러를 멈춘다 (여러 번 불러도 된다)
 * @param {{ stop: Function } | null | undefined} refresher
 * @returns {Promise<void>}
 */
async function stopQuietly(refresher) {
  if (refresher) await Promise.resolve(refresher.stop()).catch(() => {});
}

/**
 * advisory lock 키 (정수 상수 — 계획 §5)
 * @returns {number}
 */
function lockKey() {
  const key = voteService.RANKING_REFRESH_LOCK_KEY;
  assert.ok(Number.isInteger(key), `voteService.RANKING_REFRESH_LOCK_KEY 가 정수가 아니다: ${key}`);
  return key;
}

/**
 * mv 의 선수 표 수 (voteModel.getRankingFromMv — 행이 없으면 null)
 * @param {number} gameId
 * @param {number} playerId
 * @returns {Promise<string | number | null>}
 */
async function mvCountOf(gameId, playerId) {
  assert.equal(typeof voteModel.getRankingFromMv, "function", "voteModel.getRankingFromMv 가 없다");
  const rows = await voteModel.getRankingFromMv(gameId, 100);
  const row = rows.find((r) => r.player_id === playerId);
  return row ? row.vote_count : null;
}

/**
 * 연결된 Client 를 연다
 * @returns {Promise<import("pg").Client>}
 */
async function openClient() {
  const client = clientFor(TEST_DB_NAME);
  await client.connect();
  return client;
}

/**
 * 블로커 — votes 에 ACCESS EXCLUSIVE 를 쥔 트랜잭션 (REFRESH 가 votes 를 읽으려다 막힌다)
 * @returns {Promise<{ client: import("pg").Client, pid: number, release: () => Promise<void> }>}
 */
async function openBlocker() {
  const client = await openClient();
  const { rows } = await client.query("SELECT pg_backend_pid() AS pid");
  await client.query("BEGIN");
  await client.query("LOCK TABLE votes IN ACCESS EXCLUSIVE MODE");
  let open = true;
  return {
    client,
    pid: rows[0].pid,
    async release() {
      if (open) {
        open = false;
        await client.query("ROLLBACK").catch(() => {});
      }
      await client.end().catch(() => {});
    },
  };
}

/**
 * 블로커에 막혀 Lock 대기 중인 REFRESH 세션을 제한 시간까지 폴링한다.
 * @param {import("pg").Client} observer 자동 커밋 Client
 * @param {number} blockerPid
 * @returns {Promise<Array<{ pid: number, application_name: string, datname: string }>>} 못 보면 빈 배열
 */
async function waitForBlockedRefresh(observer, blockerPid) {
  const deadline = Date.now() + WAIT_TIMEOUT_MS;
  while (Date.now() < deadline) {
    const { rows } = await observer.query(
      `SELECT pid, application_name, datname FROM pg_stat_activity
       WHERE datname = current_database()
         AND pid <> pg_backend_pid()
         AND wait_event_type = 'Lock'
         AND query ILIKE 'REFRESH MATERIALIZED VIEW%'
         AND $1 = ANY(pg_blocking_pids(pid))`,
      [blockerPid]
    );
    if (rows.length > 0) return rows;
    await sleep(POLL_INTERVAL_MS);
  }
  return [];
}

/**
 * 지금 실행 중인 REFRESH 세션 수 (kbo_test)
 * @param {import("pg").Client} observer
 * @returns {Promise<number>}
 */
async function activeRefreshCount(observer) {
  const { rows } = await observer.query(
    `SELECT COUNT(*)::int AS n FROM pg_stat_activity
     WHERE datname = current_database()
       AND pid <> pg_backend_pid()
       AND state = 'active'
       AND query ILIKE 'REFRESH MATERIALIZED VIEW%'`
  );
  return rows[0].n;
}

/**
 * promise 가 ms 안에 끝나는지 본다 (끝나지 않아도 promise 는 그대로 둔다)
 * @param {Promise<unknown>} promise
 * @param {number} ms
 * @returns {Promise<{ settled: boolean, value?: unknown, error?: unknown }>}
 */
function settleWithin(promise, ms) {
  return new Promise((resolve) => {
    const timer = setTimeout(() => resolve({ settled: false }), ms);
    promise.then(
      (value) => {
        clearTimeout(timer);
        resolve({ settled: true, value });
      },
      (error) => {
        clearTimeout(timer);
        resolve({ settled: true, error });
      }
    );
  });
}

/**
 * pred() 가 참이 될 때까지 폴링한다
 * @param {() => Promise<boolean>} pred
 * @param {number} ms
 * @returns {Promise<boolean>}
 */
async function waitUntil(pred, ms) {
  const deadline = Date.now() + ms;
  while (Date.now() < deadline) {
    if (await pred()) return true;
    await sleep(POLL_INTERVAL_MS);
  }
  return pred();
}

/**
 * kbo_test 의 advisory lock 수
 * @returns {Promise<number>}
 */
async function advisoryLockCount() {
  const { rows } = await pool.query(
    `SELECT COUNT(*)::int AS n FROM pg_locks
     WHERE locktype = 'advisory'
       AND database = (SELECT oid FROM pg_database WHERE datname = current_database())`
  );
  return rows[0].n;
}

/**
 * E7a 를 적용한 준비 상태 — 선수 P 에 n 표를 넣고 MV 를 만든다
 * @param {number} n
 * @returns {Promise<{ g1: number, p: number, nextUser: number, userIds: number[] }>}
 */
async function prepareMv(n) {
  const fx = await prepareRankingFixtures();
  const [g1] = fx.gameIds;
  const [p] = fx.playerIds;
  const used = await seedVotes(g1, [[p, n]], fx.userIds);
  await applyE7a();
  return { g1, p, nextUser: used, userIds: fx.userIds };
}

/**
 * votes 에 한 표를 직접 넣는다 (MV 는 REFRESH 전까지 모른다)
 * @param {number} gameId
 * @param {number} playerId
 * @param {number} userId
 * @returns {Promise<void>}
 */
async function insertVote(gameId, playerId, userId) {
  await pool.query("INSERT INTO votes (game_id, player_id, user_id) VALUES ($1, $2, $3)", [gameId, playerId, userId]);
}

after(async () => {
  for (const r of createdRefreshers) await stopQuietly(r);
  await Promise.resolve(voteService.cleanup()).catch(() => {});
  delete process.env.RANKING_SOURCE;
  delete process.env.RANKING_REFRESH_MS;
  await dropExperimentObjects();
});

// ──────────────────────────────────────────────
// 한 번에 하나 (advisory lock · 겹침)
// ──────────────────────────────────────────────

// 행 #26
test("두 스케줄러가 동시에 돌아도 REFRESH 는 한 번에 하나다", { timeout: ROW_TIMEOUT_MS }, async () => {
  await prepareMv(1);
  const a = makeRefresher("rr-26a").refresher;
  const b = makeRefresher("rr-26b").refresher;
  const observer = await openClient();
  const blocker = await openBlocker();

  let aTick = null;
  let bTick = null;
  let waiters = [];
  let bOutcome = { settled: false };
  let sessionsWhileBlocked = null;
  let aResult;
  try {
    aTick = Promise.resolve(a.tick());
    waiters = await waitForBlockedRefresh(observer, blocker.pid);
    bTick = Promise.resolve(b.tick());
    bOutcome = await settleWithin(bTick, SECOND_TICK_LIMIT_MS);
    sessionsWhileBlocked = await activeRefreshCount(observer);
  } finally {
    await blocker.release();
    if (aTick) aResult = await aTick.catch((err) => ({ thrown: String(err) }));
    if (bTick) await bTick.catch(() => {});
    await observer.end().catch(() => {});
    await stopQuietly(a);
    await stopQuietly(b);
  }

  assert.equal(waiters.length, 1, `${WAIT_TIMEOUT_MS}ms 안에 A 의 REFRESH Lock 대기를 보지 못했다 (판정 가능 조건)`);
  assert.ok(bOutcome.settled, `블로커 해제 전 ${SECOND_TICK_LIMIT_MS}ms 안에 B.tick() 이 끝나지 않았다`);
  assert.equal(bOutcome.value && bOutcome.value.result, "skipped_locked", `B.tick(): ${JSON.stringify(bOutcome)}`);
  assert.ok(sessionsWhileBlocked <= 1, `블로커 해제 전 실행 중 REFRESH 세션 ${sessionsWhileBlocked}개`);
  assert.equal(aResult && aResult.result, "refreshed", `A.tick(): ${JSON.stringify(aResult)}`);
});

// 행 #27
test("다른 세션이 잠금을 쥐면 REFRESH 하지 않는다", { timeout: ROW_TIMEOUT_MS }, async () => {
  const { g1, p, nextUser, userIds } = await prepareMv(1);
  await insertVote(g1, p, userIds[nextUser]);
  const key = lockKey();
  const { refresher } = makeRefresher("rr-27");
  const holder = await openClient();

  let got;
  let tick;
  try {
    got = (await holder.query("SELECT pg_try_advisory_lock($1::bigint) AS ok", [String(key)])).rows[0].ok;
    tick = await refresher.tick();
  } finally {
    await holder.end().catch(() => {});
    await stopQuietly(refresher);
  }

  assert.equal(got, true, "준비: 외부 세션이 advisory lock 을 얻어야 한다");
  assert.equal(tick && tick.result, "skipped_locked", `tick(): ${JSON.stringify(tick)}`);
  assert.equal(await mvCountOf(g1, p), "1", "MV 는 옛 값(1)이어야 한다");
});

// 행 #28
test("잠금이 풀리면 다음 주기는 REFRESH 한다", { timeout: ROW_TIMEOUT_MS }, async () => {
  const { g1, p, nextUser, userIds } = await prepareMv(1);
  await insertVote(g1, p, userIds[nextUser]);
  const key = lockKey();
  const { refresher } = makeRefresher("rr-28");
  const holder = await openClient();

  let first;
  let second;
  try {
    const got = (await holder.query("SELECT pg_try_advisory_lock($1::bigint) AS ok", [String(key)])).rows[0].ok;
    assert.equal(got, true, "준비: 외부 세션이 advisory lock 을 얻어야 한다");
    first = await refresher.tick();
    await holder.query("SELECT pg_advisory_unlock($1::bigint)", [String(key)]);
    second = await refresher.tick();
  } finally {
    await holder.end().catch(() => {});
    await stopQuietly(refresher);
  }

  assert.equal(first && first.result, "skipped_locked", `준비 tick(): ${JSON.stringify(first)}`);
  assert.equal(second && second.result, "refreshed", `해제 뒤 tick(): ${JSON.stringify(second)}`);
  assert.equal(await mvCountOf(g1, p), "2", "MV 는 새 값(2)이어야 한다");
});

// 행 #29
test("같은 앱의 이전 REFRESH 가 안 끝났으면 건너뛴다", { timeout: ROW_TIMEOUT_MS }, async () => {
  await prepareMv(1);
  const { refresher } = makeRefresher("rr-29");
  const observer = await openClient();
  const blocker = await openBlocker();

  let firstTick = null;
  let secondTick = null;
  let waiters = [];
  let secondOutcome = { settled: false };
  let sessionsWhileBlocked = null;
  let firstResult;
  try {
    firstTick = Promise.resolve(refresher.tick());
    waiters = await waitForBlockedRefresh(observer, blocker.pid);
    secondTick = Promise.resolve(refresher.tick());
    secondOutcome = await settleWithin(secondTick, SECOND_TICK_LIMIT_MS);
    sessionsWhileBlocked = await activeRefreshCount(observer);
  } finally {
    await blocker.release();
    if (firstTick) firstResult = await firstTick.catch((err) => ({ thrown: String(err) }));
    if (secondTick) await secondTick.catch(() => {});
    await observer.end().catch(() => {});
    await stopQuietly(refresher);
  }

  assert.equal(waiters.length, 1, `${WAIT_TIMEOUT_MS}ms 안에 첫 REFRESH 의 Lock 대기를 보지 못했다 (판정 가능 조건)`);
  assert.ok(secondOutcome.settled, `블로커 해제 전 ${SECOND_TICK_LIMIT_MS}ms 안에 두 번째 tick() 이 끝나지 않았다`);
  assert.equal(secondOutcome.value && secondOutcome.value.result, "skipped_running", `두 번째 tick(): ${JSON.stringify(secondOutcome)}`);
  assert.ok(sessionsWhileBlocked <= 1, `블로커 해제 전 실행 중 REFRESH 세션 ${sessionsWhileBlocked}개`);
  assert.equal(firstResult && firstResult.result, "refreshed", `첫 tick(): ${JSON.stringify(firstResult)}`);
});

// ──────────────────────────────────────────────
// 로그 · 전용 연결
// ──────────────────────────────────────────────

// 행 #30
test("주기마다 로그 한 줄을 남긴다", { timeout: ROW_TIMEOUT_MS }, async () => {
  await prepareMv(1);
  const key = lockKey();
  const { refresher, lines } = makeRefresher("rr-30");
  const holder = await openClient();

  let first;
  let afterFirst;
  let second;
  let afterSecond;
  try {
    first = await refresher.tick();
    afterFirst = [...lines];
    const got = (await holder.query("SELECT pg_try_advisory_lock($1::bigint) AS ok", [String(key)])).rows[0].ok;
    assert.equal(got, true, "준비: 외부 세션이 advisory lock 을 얻어야 한다");
    second = await refresher.tick();
    afterSecond = [...lines];
  } finally {
    await holder.end().catch(() => {});
    await stopQuietly(refresher);
  }

  const re = LOG_LINE_RE("rr-30");
  assert.equal(first && first.result, "refreshed", `1번째 tick(): ${JSON.stringify(first)}`);
  assert.equal(second && second.result, "skipped_locked", `2번째 tick(): ${JSON.stringify(second)}`);
  assert.equal(afterFirst.length, 1, `1번째 주기 뒤 로그 ${afterFirst.length}줄: ${JSON.stringify(afterFirst)}`);
  assert.equal(afterSecond.length, 2, `2번째 주기 뒤 로그 ${afterSecond.length}줄: ${JSON.stringify(afterSecond)}`);
  assert.match(afterSecond[0], re);
  assert.match(afterSecond[1], re);
  assert.ok(afterSecond[0].includes("result=refreshed"), `1번째 줄: ${afterSecond[0]}`);
  assert.ok(afterSecond[1].includes("result=skipped_locked"), `2번째 줄: ${afterSecond[1]}`);
});

// 행 #31
test("REFRESH 는 pool 연결을 쓰지 않는다", { timeout: ROW_TIMEOUT_MS }, async () => {
  await prepareMv(1);
  const { rows } = await pool.query("SELECT current_database() AS db");
  const poolDb = rows[0].db;
  const { refresher } = makeRefresher("rr-31");
  const observer = await openClient();
  const blocker = await openBlocker();
  // idle 연결의 시간 초과 정리로 totalCount 가 줄지 않게, 기록 직전에 pool 을 한 번 깨운다
  const warm = await pool.connect();
  warm.release();

  const originalQuery = pool.query;
  const originalConnect = pool.connect;
  const poolCalls = [];
  const totalBefore = pool.totalCount;
  let totalDuring = null;
  let tick = null;
  let waiters = [];
  let result;
  try {
    pool.query = function recordedQuery(...args) {
      poolCalls.push(`query ${typeof args[0] === "string" ? args[0] : args[0] && args[0].text}`);
      return originalQuery.apply(pool, args);
    };
    pool.connect = function recordedConnect(...args) {
      poolCalls.push("connect");
      return originalConnect.apply(pool, args);
    };
    tick = Promise.resolve(refresher.tick());
    waiters = await waitForBlockedRefresh(observer, blocker.pid);
    totalDuring = pool.totalCount;
  } finally {
    await blocker.release();
    if (tick) result = await tick.catch((err) => ({ thrown: String(err) }));
    pool.query = originalQuery;
    pool.connect = originalConnect;
    await observer.end().catch(() => {});
    await stopQuietly(refresher);
  }

  assert.equal(waiters.length, 1, `${WAIT_TIMEOUT_MS}ms 안에 REFRESH 의 Lock 대기를 보지 못했다 (판정 가능 조건)`);
  assert.deepEqual(poolCalls, [], `tick 동안 pool 호출: ${JSON.stringify(poolCalls)}`);
  assert.equal(totalDuring, totalBefore, `pool.totalCount ${totalBefore} → ${totalDuring}`);
  assert.equal(waiters[0].application_name, REFRESH_APP_NAME, `REFRESH 세션 application_name: ${waiters[0].application_name}`);
  assert.equal(waiters[0].datname, poolDb, `REFRESH 세션 datname ${waiters[0].datname} ≠ pool ${poolDb}`);
  assert.equal(result && result.result, "refreshed", `tick(): ${JSON.stringify(result)}`);
});

// ──────────────────────────────────────────────
// 실패 · 연결 끊김
// ──────────────────────────────────────────────

// 행 #32
test("MV 가 없을 때 REFRESH 실패는 잠금을 남기지 않는다", { timeout: ROW_TIMEOUT_MS }, async () => {
  await prepareRankingFixtures();
  await dropExperimentObjectsViaPool();
  const { refresher, lines } = makeRefresher("rr-32");

  let tick;
  let locks;
  try {
    tick = await refresher.tick();
    locks = await advisoryLockCount();
  } finally {
    await stopQuietly(refresher);
  }

  assert.equal(tick && tick.result, "error", `tick(): ${JSON.stringify(tick)}`);
  const errorLines = lines.filter((l) => LOG_LINE_RE("rr-32").test(l) && l.includes("result=error"));
  assert.equal(errorLines.length, 1, `result=error 줄 ${errorLines.length}개: ${JSON.stringify(lines)}`);
  assert.equal(locks, 0, `tick 뒤 kbo_test advisory lock ${locks}개`);
});

// 행 #33
test("전용 연결이 끊겨도 프로세스가 죽지 않는다", { timeout: ROW_TIMEOUT_MS }, async () => {
  await prepareMv(1);
  const { refresher, lines } = makeRefresher("rr-33", FAST_INTERVAL_MS);
  const uncaught = [];
  const onUncaught = (err) => uncaught.push(String(err && err.message ? err.message : err));
  process.on("uncaughtException", onUncaught);

  let seen = false;
  let terminated = 0;
  let linesAtTerminate = 0;
  let linesAfter = 0;
  try {
    refresher.start();
    seen = await waitUntil(async () => (await refreshSessionCount()) > 0, WAIT_TIMEOUT_MS);
    if (seen) {
      const { rows } = await pool.query(
        `SELECT COUNT(pg_terminate_backend(pid))::int AS n FROM pg_stat_activity
         WHERE datname = current_database() AND application_name = $1`,
        [REFRESH_APP_NAME]
      );
      terminated = rows[0].n;
      linesAtTerminate = lines.length;
      await sleep(AFTER_TERMINATE_MS);
      linesAfter = lines.length;
    }
  } finally {
    await stopQuietly(refresher);
    process.off("uncaughtException", onUncaught);
  }

  assert.ok(seen, `${WAIT_TIMEOUT_MS}ms 안에 전용 연결(${REFRESH_APP_NAME})을 보지 못했다 (판정 가능 조건)`);
  assert.ok(terminated >= 1, `끊은 전용 연결 ${terminated}개`);
  assert.deepEqual(uncaught, [], "처리되지 않은 예외 (프로세스가 죽는 경로)");
  assert.ok(linesAfter > linesAtTerminate, `끊은 뒤 ${AFTER_TERMINATE_MS}ms 동안 새 로그 줄 ${linesAfter - linesAtTerminate}개`);
});

// ──────────────────────────────────────────────
// 타이머 · 정리
// ──────────────────────────────────────────────

// 행 #34
test("타이머가 주기마다 REFRESH 한다", { timeout: ROW_TIMEOUT_MS }, async () => {
  const { g1, p, nextUser, userIds } = await prepareMv(1);
  const { refresher, lines } = makeRefresher("rr-34", FAST_INTERVAL_MS);

  let reflected = false;
  try {
    refresher.start();
    await insertVote(g1, p, userIds[nextUser]);
    reflected = await waitUntil(async () => (await mvCountOf(g1, p)) === "2", TIMER_REFLECT_MS);
  } finally {
    await stopQuietly(refresher);
  }

  assert.ok(reflected, `${TIMER_REFLECT_MS}ms 안에 MV 에 새 표(2)가 반영되지 않았다 — 로그 ${JSON.stringify(lines.slice(-3))}`);
  const refreshed = lines.filter((l) => l.includes("result=refreshed"));
  assert.ok(refreshed.length >= 1, `result=refreshed 줄 ${refreshed.length}개`);
});

// 행 #35
//   판정 가능 조건: init 뒤 [ranking-refresh] 줄이 한 번은 나와야 한다 (스케줄러가 돌았음) — 아니면 "정리 뒤 0" 이 구조적으로 통과한다
test("cleanup 이 타이머와 전용 연결을 닫는다", { timeout: ROW_TIMEOUT_MS }, async () => {
  await prepareMv(1);
  const captured = [];
  const originals = { log: console.log, error: console.error, warn: console.warn };
  for (const name of Object.keys(originals)) {
    console[name] = (...args) => {
      captured.push(args.map(String).join(" "));
      originals[name].apply(console, args);
    };
  }
  const refreshLines = () => captured.filter((l) => l.includes("[ranking-refresh]")).length;

  let ran = false;
  let linesAtCleanup = 0;
  let linesAfter = 0;
  let sessionsAfter = null;
  try {
    process.env.RANKING_SOURCE = "mv";
    process.env.RANKING_REFRESH_MS = String(FAST_INTERVAL_MS);
    await voteService.init();
    ran = await waitUntil(async () => refreshLines() > 0, WAIT_TIMEOUT_MS);
    await voteService.cleanup();
    linesAtCleanup = refreshLines();
    await sleep(AFTER_CLEANUP_MS);
    linesAfter = refreshLines();
    sessionsAfter = await refreshSessionCount();
  } finally {
    Object.assign(console, originals);
    await Promise.resolve(voteService.cleanup()).catch(() => {});
    delete process.env.RANKING_SOURCE;
    delete process.env.RANKING_REFRESH_MS;
  }

  assert.ok(ran, `${WAIT_TIMEOUT_MS}ms 안에 init 한 스케줄러의 [ranking-refresh] 줄이 없다 (판정 가능 조건)`);
  assert.equal(linesAfter - linesAtCleanup, 0, `cleanup 뒤 ${AFTER_CLEANUP_MS}ms 동안 새 로그 줄 ${linesAfter - linesAtCleanup}개`);
  assert.equal(sessionsAfter, 0, `cleanup 뒤 kbo_test 의 ${REFRESH_APP_NAME} 세션 ${sessionsAfter}개`);
});

// 행 #25 (RR)
//   파일 after 가 부르는 정리와 같은 삭제를 마지막 행에서 부르고 상태를 본다 (after 는 그 뒤 한 번 더 지운다)
test("테스트 뒤 kbo_test 에 실험 객체가 남지 않는다", { timeout: ROW_TIMEOUT_MS }, async () => {
  for (const r of createdRefreshers) await stopQuietly(r);
  await dropExperimentObjects();

  const state = await experimentObjectState();
  assert.deepEqual(state.baseTables, schemaTableNames(), "BASE TABLE ≠ 01_tables.sql 10개");
  assert.equal(state.baseTables.length, 10);
  assert.deepEqual(state.matviews, [], `matview: ${JSON.stringify(state.matviews)}`);
  assert.deepEqual(state.votesTriggers, [], `votes 트리거: ${JSON.stringify(state.votesTriggers)}`);
});
