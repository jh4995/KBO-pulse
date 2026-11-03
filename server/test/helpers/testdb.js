// ──────────────────────────────────────────────
// 테스트 DB(kbo_test) 재생성
// - 관리 DB `postgres` 로 접속해 DROP → CREATE (kbo_db 경유 금지)
// - 스키마는 1학기 원본 db/schema/01_tables.sql 그대로 적용
// ──────────────────────────────────────────────
const fs = require("fs");
const path = require("path");
const { Client } = require("pg");
const { TEST_DB_NAME } = require("./env");

/** kbo_test 스키마 원본 (1학기 자산, 수정 금지) */
const SCHEMA_PATH = path.resolve(__dirname, "../../../db/schema/01_tables.sql");

/**
 * env(DB_HOST 등)로 지정한 DB 에 붙는 pg Client 를 만든다.
 * @param {string} database 접속할 DB 이름
 * @returns {import("pg").Client}
 */
function clientFor(database) {
  return new Client({
    host: process.env.DB_HOST,
    port: parseInt(process.env.DB_PORT, 10),
    user: process.env.DB_USER,
    password: process.env.DB_PASSWORD,
    database,
  });
}

/**
 * kbo_test 를 지우고 다시 만든 뒤 01_tables.sql 을 적용한다.
 * - 대상 이름은 상수 TEST_DB_NAME — env 의 DB_NAME 으로 정하지 않는다
 * - 01_tables.sql 은 IF NOT EXISTS 가 없으므로 매번 빈 DB 에 적용한다
 * @returns {Promise<void>}
 */
async function recreateTestDb() {
  const admin = clientFor("postgres");
  await admin.connect();
  try {
    await admin.query(`DROP DATABASE IF EXISTS ${TEST_DB_NAME} WITH (FORCE)`);
    await admin.query(`CREATE DATABASE ${TEST_DB_NAME}`);
  } finally {
    await admin.end();
  }

  const schemaSql = fs.readFileSync(SCHEMA_PATH, "utf8");
  const testClient = clientFor(TEST_DB_NAME);
  await testClient.connect();
  try {
    await testClient.query(schemaSql);
  } finally {
    await testClient.end();
  }
}

module.exports = { SCHEMA_PATH, clientFor, recreateTestDb };
