// ──────────────────────────────────────────────
// 테스트 환경변수 기본값 + 실행 가드
// - src/config/db.js · services/voteService.js 는 require 시점에 env 를 읽는다
//   → helpers/setup.js(preload)가 테스트 파일보다 **먼저** prepareTestEnv() 를 부른다
// - 가드는 DB 에 접속하기 전에 실행된다 (측정 DB kbo_db 보호, 측정 중 실행 금지)
// ──────────────────────────────────────────────
const fs = require("fs");
const path = require("path");

/** 테스트가 쓰는 유일한 DB 이름 (DROP/CREATE 대상도 이 상수로 고정) */
const TEST_DB_NAME = "kbo_test";

/** 측정 중 표시 파일 — 있으면 같은 Postgres 를 쓰는 테스트가 측정을 오염시킨다 */
const EXPERIMENT_LOCK_PATH = path.resolve(__dirname, "../../../perf/.experiment.lock");

/** 셸에 값이 없을 때만 채우는 기본값 (compose Postgres 는 호스트 5433 으로 노출) */
const TEST_ENV_DEFAULTS = {
  DB_HOST: "localhost",
  DB_PORT: "5433",
  DB_USER: "kbo_user",
  DB_PASSWORD: "kbo_pass_1234",
  DB_NAME: TEST_DB_NAME,
  REDIS_HOST: "localhost",
  REDIS_PORT: "6379",
};

// ──────────────────────────────────────────────
// 가드
// ──────────────────────────────────────────────

/**
 * 측정 lock(perf/.experiment.lock)이 있으면 중단한다.
 * @throws {Error} lock 파일이 존재할 때
 */
function assertNoExperimentLock() {
  if (fs.existsSync(EXPERIMENT_LOCK_PATH)) {
    throw new Error(
      `[test] 중단: 측정 lock 이 있습니다 (perf/.experiment.lock) — 측정 중에는 테스트를 돌리지 않는다`
    );
  }
}

/**
 * DB_NAME 이 kbo_test 가 아니면 중단한다.
 * @throws {Error} DB_NAME 이 kbo_test 가 아닐 때
 */
function assertTestDbName() {
  if (process.env.DB_NAME !== TEST_DB_NAME) {
    throw new Error(
      `[test] 중단: DB_NAME=${process.env.DB_NAME} — 테스트는 ${TEST_DB_NAME} 에만 접속한다 (DB_NAME 을 비우거나 ${TEST_DB_NAME} 로 둔다)`
    );
  }
}

// ──────────────────────────────────────────────
// 진입점
// ──────────────────────────────────────────────

/**
 * 테스트 env 기본값을 채우고 가드를 실행한다.
 * - REDIS_ENABLED 는 항상 "false" 로 둔다 (DB 경로가 기본 대상).
 *   Redis 경로를 다루는 테스트 파일은 이 함수 뒤, src require 전에 명시적으로 켠다.
 * @throws {Error} 가드에 걸렸을 때 (DB 접속 전)
 */
function prepareTestEnv() {
  for (const [key, value] of Object.entries(TEST_ENV_DEFAULTS)) {
    if (process.env[key] === undefined || process.env[key] === "") {
      process.env[key] = value;
    }
  }
  process.env.REDIS_ENABLED = "false";

  assertNoExperimentLock();
  assertTestDbName();
}

module.exports = {
  TEST_DB_NAME,
  EXPERIMENT_LOCK_PATH,
  prepareTestEnv,
  assertNoExperimentLock,
  assertTestDbName,
};
