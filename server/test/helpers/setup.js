// ──────────────────────────────────────────────
// 테스트 공통 준비 (preload) — 테스트 파일보다 먼저 로드된다
//
// 로드 방법:
//   - npm test: run.js 가 NODE_OPTIONS 에 `--require "<이 파일 절대경로>"` 를 덧붙여
//     테스트 파일마다 뜨는 자식 프로세스가 이 파일을 먼저 로드한다
//   - 단일 파일 직접 실행 (server/ 에서):
//       node --require ./test/helpers/setup.js --test <file>
//     이 형식은 kbo_test 를 재생성하지 않는다 — kbo_test 가 없으면 npm test 를 먼저 한 번 돌린다
//
// 하는 일 (테스트 파일은 아래를 직접 부르지 않는다):
//   1. prepareTestEnv() — env 기본값 + 가드(측정 lock · DB_NAME). src require 전, DB 접속 전이다
//   2. top-level after(closeConnections) — 파일의 테스트가 끝나면 pool · redis 연결을 닫아
//      프로세스가 스스로 끝나게 한다
//
// 직접 실행 형식에서는 `node --test` 부모(파일을 자식으로 띄우는 쪽)도 이 파일을 로드한다.
// 부모에서는 가드만 돌리고 after 는 걸지 않는다 — 걸면 부모에 빈 root 테스트가 생겨
// 요약(tests 0)이 한 번 더 출력되고, 부모가 쓰지 않는 pool · redis 를 열었다 닫는다.
//
// 제약: NODE_OPTIONS 는 테스트가 띄우는 모든 node 하위 프로세스로 퍼진다 — 그 프로세스도
// REDIS_ENABLED=false 로 덮어써지고 가드가 돌며 stdout 에 빈 TAP 요약이 붙는다.
// 테스트에서 node 하위 프로세스를 띄울 때는 env 의 NODE_OPTIONS 에서 이 preload 를 뺀다.
// ──────────────────────────────────────────────
const { after } = require("node:test");
const { prepareTestEnv } = require("./env");
const { closeConnections } = require("./teardown");

prepareTestEnv();

/** `node --test` 부모 프로세스인가 (자식에게는 Node 가 --test 를 빼고 넘긴다) */
const isTestRunnerParent = process.execArgv.includes("--test");

if (!isTestRunnerParent) {
  after(async () => {
    await closeConnections();
  });
}
