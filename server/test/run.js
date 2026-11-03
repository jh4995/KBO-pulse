// ──────────────────────────────────────────────
// 테스트 러너 — `npm test` (= node test/run.js)
//
// Node 20 의 `node --test` 는 glob 을 펼치지 않고, 디렉터리를 주면 test/helpers/*.js 까지
// 테스트로 로드하며, 전역 setup 이 없다. 그래서 이 파일 하나로:
//   1. env 기본값 + 가드 (측정 lock · DB_NAME) — DB 접속 전
//   2. 관리 DB `postgres` 로 접속해 kbo_test 를 DROP → CREATE → db/schema/01_tables.sql 적용
//   3. test/ 아래 *.test.js 만 수집 (helpers 제외)
//   4. NODE_OPTIONS 에 `--require "<helpers/setup.js 절대경로>"` 를 덧붙인다 (기존 값 보존)
//      → 테스트 파일마다 뜨는 자식 프로세스가 setup.js 를 먼저 로드한다
//        (env 기본값 · 가드 · top-level after(closeConnections)). 테스트 파일은 이를 직접 부르지 않는다
//   5. node:test run({ files, concurrency: 1 }) 결과를 spec 리포터로 출력, 실패 시 exit ≠ 0
//
// 단일 파일 직접 실행 (server/ 에서, kbo_test 재생성 없음):
//   node --require ./test/helpers/setup.js --test <file>
// ──────────────────────────────────────────────
const fs = require("fs");
const path = require("path");
const { run } = require("node:test");
const { spec } = require("node:test/reporters");
const { prepareTestEnv } = require("./helpers/env");

const TEST_DIR = __dirname;
const HELPERS_DIR_NAME = "helpers";

/** 자식 프로세스 preload — 테스트 공통 준비 */
const SETUP_PATH = path.join(TEST_DIR, HELPERS_DIR_NAME, "setup.js");

/**
 * test/ 아래의 *.test.js 를 모두 찾는다 (하위 디렉터리 포함, helpers 제외).
 * @returns {string[]} 절대 경로, 정렬됨
 */
function collectTestFiles() {
  return fs
    .readdirSync(TEST_DIR, { recursive: true })
    .map(String)
    .filter((rel) => rel.endsWith(".test.js"))
    .filter((rel) => !rel.split(/[\\/]/).includes(HELPERS_DIR_NAME))
    .sort()
    .map((rel) => path.join(TEST_DIR, rel));
}

/**
 * 자식 프로세스가 setup.js 를 preload 하도록 NODE_OPTIONS 에 --require 를 덧붙인다 (기존 값 보존).
 * - 경로는 `/` 구분자로 넣는다 — NODE_OPTIONS 의 따옴표 안 백슬래시는 이스케이프로 해석되어
 *   Windows 경로가 `C:Users...` 처럼 깨진다
 */
function appendSetupPreload() {
  const setupPath = SETUP_PATH.split(path.sep).join("/");
  const preload = `--require "${setupPath}"`;
  const current = process.env.NODE_OPTIONS || "";
  process.env.NODE_OPTIONS = current ? `${current} ${preload}` : preload;
}

async function main() {
  // 1) 가드 — 걸리면 DB 에 접속하지 않고 끝낸다
  try {
    prepareTestEnv();
  } catch (err) {
    console.error(err.message);
    process.exit(1);
  }

  // 2) kbo_test 재생성 (가드 통과 후에만 require — pg 접속 코드를 늦게 로드)
  const { recreateTestDb } = require("./helpers/testdb");
  await recreateTestDb();

  // 3) 테스트 파일 수집
  const files = collectTestFiles();
  if (files.length === 0) {
    console.error("[test] 실행할 *.test.js 가 없습니다");
    process.exit(1);
  }

  // 4) 자식 preload 등록 — 이 프로세스(러너 부모)에는 적용되지 않는다
  appendSetupPreload();

  // 5) 직렬 실행 (모든 파일이 kbo_test 하나를 공유)
  run({ files, concurrency: 1 })
    .on("test:fail", () => {
      process.exitCode = 1;
    })
    .compose(new spec())
    .pipe(process.stdout);
}

main().catch((err) => {
  console.error("[test] 러너 오류:", err);
  process.exit(1);
});
