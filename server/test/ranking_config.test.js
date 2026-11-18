// ──────────────────────────────────────────────
// E7-CODE 랭킹 경로 설정 — RANKING_SOURCE · RANKING_REFRESH_MS 해석 · 앱 기동 (명세표 행 #1–#10, 위치 RC)
// - #1–#6: voteService.resolveRankingConfig(env) 순수 함수 (DB · 네트워크 0)
// - #7–#10: 자식 프로세스로 `node src/app.js` 를 띄운다 (APP_PORT=0 — 빈 포트).
//   NODE_OPTIONS 에서 setup.js preload 를 뺀다 (helpers/setup.js 머리 주석 — 빼지 않으면 자식도 REDIS_ENABLED=false 로 덮인다)
// - #10 은 kbo_test 의 pg_stat_activity 를 본다 (kbo_db 의 앱 컨테이너 세션은 세지 않는다)
// ──────────────────────────────────────────────
const { test } = require("node:test");
const assert = require("node:assert/strict");
const path = require("path");
const { spawn } = require("child_process");
const voteService = require("../src/services/voteService");
const { refreshSessionCount } = require("./helpers/rankingFixtures");

/** 자식 app.js 의 작업 디렉터리 (server/) */
const SERVER_DIR = path.resolve(__dirname, "..");

/** 자식이 끝나거나 listen 할 때까지 기다리는 상한 (ms) */
const CHILD_MAX_MS = 10000;

/** #10 — listen 뒤 스케줄러가 돌았다면 로그가 남았을 시간 (ms) */
const REDIS_MODE_OBSERVE_MS = 1500;

/** 자식 테스트 하나의 제한 시간 (ms) */
const CHILD_TEST_TIMEOUT_MS = 30000;

/** app.js 가 listen 뒤 찍는 줄 */
const LISTEN_MARK = "Server running";

/** 주기 로그 접두어 (계획 §5 로그 형식) */
const REFRESH_LOG_MARK = "[ranking-refresh]";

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
 * resolveRankingConfig 를 부른다 (없으면 그 사실이 실패 메시지가 되게 먼저 확인한다).
 * @param {Record<string, string | undefined>} env
 * @returns {{ source: string, refreshMs: number | null }}
 */
function resolve(env) {
  assert.equal(typeof voteService.resolveRankingConfig, "function", "voteService.resolveRankingConfig 가 없다");
  return voteService.resolveRankingConfig(env);
}

/**
 * resolve(env) 가 throw 하고, 메시지에 변수 이름과 값이 들어 있는지 본다.
 * @param {Record<string, string | undefined>} env
 * @param {string} name 메시지에 있어야 할 변수 이름
 * @param {string | undefined} value 메시지에 있어야 할 값 (undefined · '' 면 이름만 본다)
 */
function assertRejected(env, name, value) {
  assert.equal(typeof voteService.resolveRankingConfig, "function", "voteService.resolveRankingConfig 가 없다");
  let thrown = null;
  let result;
  try {
    result = voteService.resolveRankingConfig(env);
  } catch (err) {
    thrown = err;
  }
  assert.ok(thrown, `${JSON.stringify(env)} 가 거부되지 않았다 — 결과 ${JSON.stringify(result)}`);
  const message = String(thrown && thrown.message);
  assert.ok(message.includes(name), `${JSON.stringify(env)} 거부 메시지에 ${name} 가 없다: ${message}`);
  if (value !== undefined && value !== "") {
    assert.ok(message.includes(value), `${JSON.stringify(env)} 거부 메시지에 값 '${value}' 가 없다: ${message}`);
  }
}

/**
 * 자식 app.js 의 env — 부모 env 에서 RANKING_* 를 지우고, setup.js preload 를 NODE_OPTIONS 에서 뺀 뒤 overrides 를 얹는다.
 * @param {Record<string, string | undefined>} overrides 값이 undefined 면 그 키를 지운다
 * @returns {NodeJS.ProcessEnv}
 */
function childEnv(overrides) {
  const env = { ...process.env, APP_PORT: "0", APP_INSTANCE_ID: "rc-child" };
  delete env.RANKING_SOURCE;
  delete env.RANKING_REFRESH_MS;
  const nodeOptions = (env.NODE_OPTIONS || "").replace(/--require\s+"[^"]*setup\.js"/g, "").trim();
  if (nodeOptions) env.NODE_OPTIONS = nodeOptions;
  else delete env.NODE_OPTIONS;
  for (const [key, value] of Object.entries(overrides)) {
    if (value === undefined) delete env[key];
    else env[key] = value;
  }
  return env;
}

/**
 * `node src/app.js` 를 띄운다.
 * - onListen 이 있으면 stdout 에 LISTEN_MARK 가 보일 때 부르고(await), 끝나면 자식을 끝낸다
 * - onListen 이 없으면 자식이 스스로 끝나기를 기다린다
 * - CHILD_MAX_MS 안에 둘 다 일어나지 않으면 자식을 끝내고 timedOut=true
 * @param {NodeJS.ProcessEnv} env
 * @param {{ onListen?: () => Promise<void> }} [hooks]
 * @returns {Promise<{ code: number | null, signal: string | null, stdout: string, stderr: string, listened: boolean, timedOut: boolean, killedByTest: boolean }>}
 */
function runApp(env, hooks = {}) {
  return new Promise((resolvePromise, rejectPromise) => {
    const child = spawn(process.execPath, ["src/app.js"], { cwd: SERVER_DIR, env, stdio: ["ignore", "pipe", "pipe"] });
    let stdout = "";
    let stderr = "";
    let listened = false;
    let timedOut = false;
    let killedByTest = false;
    let hookError = null;

    const timer = setTimeout(() => {
      timedOut = true;
      killedByTest = true;
      child.kill();
    }, CHILD_MAX_MS);

    child.stdout.on("data", (chunk) => {
      stdout += chunk.toString("utf8");
      if (!listened && stdout.includes(LISTEN_MARK)) {
        listened = true;
        if (hooks.onListen) {
          clearTimeout(timer);
          Promise.resolve()
            .then(hooks.onListen)
            .catch((err) => {
              hookError = err;
            })
            .finally(() => {
              killedByTest = true;
              child.kill();
            });
        }
      }
    });
    child.stderr.on("data", (chunk) => {
      stderr += chunk.toString("utf8");
    });
    child.on("error", (err) => {
      clearTimeout(timer);
      rejectPromise(err);
    });
    child.on("close", (code, signal) => {
      clearTimeout(timer);
      if (hookError) {
        rejectPromise(hookError);
        return;
      }
      resolvePromise({ code, signal, stdout, stderr, listened, timedOut, killedByTest });
    });
  });
}

/**
 * 출력에서 needles 를 모두 담은 줄
 * @param {string} text
 * @param {string[]} needles
 * @returns {string[]}
 */
function linesWithAll(text, needles) {
  return text.split(/\r?\n/).filter((line) => needles.every((n) => line.includes(n)));
}

/**
 * 실패 메시지용 자식 출력 요약
 * @param {{ code: number | null, signal: string | null, stdout: string, stderr: string, timedOut: boolean }} r
 * @returns {string}
 */
function childNote(r) {
  const tail = (s) => s.split(/\r?\n/).filter(Boolean).slice(-6).join(" | ").slice(0, 600);
  return `exit=${r.code} signal=${r.signal} timedOut=${r.timedOut} · stdout: ${tail(r.stdout)} · stderr: ${tail(r.stderr)}`;
}

// ──────────────────────────────────────────────
// 설정 해석 (unit)
// ──────────────────────────────────────────────

// 행 #1
test("RANKING_SOURCE 가 없으면 live 다", () => {
  const config = resolve({ RANKING_REFRESH_MS: "abc" });

  assert.deepEqual(config, { source: "live", refreshMs: null });
});

// 행 #2
test("허용 값 live · mv · agg 를 그대로 받는다", () => {
  const live = resolve({ RANKING_SOURCE: "live" });
  const mv = resolve({ RANKING_SOURCE: "mv", RANKING_REFRESH_MS: "3000" });
  const agg = resolve({ RANKING_SOURCE: "agg" });

  assert.equal(live.source, "live");
  assert.equal(mv.source, "mv");
  assert.equal(mv.refreshMs, 3000);
  assert.equal(typeof mv.refreshMs, "number");
  assert.equal(agg.source, "agg");
});

// 행 #3
test("허용 밖 RANKING_SOURCE 는 거부한다", () => {
  for (const value of ["MV", "Live", " mv", "live ", "redis", "xyz"]) {
    assertRejected({ RANKING_SOURCE: value, RANKING_REFRESH_MS: "3000" }, "RANKING_SOURCE", value);
  }
});

// 행 #4
test("빈 RANKING_SOURCE 는 live 다", () => {
  const config = resolve({ RANKING_SOURCE: "" });

  assert.equal(config.source, "live");
});

// 행 #5
test("mv 의 주기가 양의 정수가 아니면 거부한다", () => {
  for (const value of [undefined, "", "0", "-1", "1.5", "abc", "3e3", " 3000"]) {
    const env = { RANKING_SOURCE: "mv" };
    if (value !== undefined) env.RANKING_REFRESH_MS = value;
    assertRejected(env, "RANKING_REFRESH_MS", value);
  }
});

// 행 #6
test("mv 가 아니면 주기 값을 보지 않는다", () => {
  for (const source of ["live", "agg"]) {
    const config = resolve({ RANKING_SOURCE: source, RANKING_REFRESH_MS: "abc" });

    assert.equal(config.source, source);
    assert.equal(config.refreshMs, null);
  }
});

// ──────────────────────────────────────────────
// 앱 기동 (자식 프로세스)
// ──────────────────────────────────────────────

// 행 #7
test("잘못된 설정이면 앱이 listen 전에 종료한다", { timeout: CHILD_TEST_TIMEOUT_MS }, async () => {
  const r = await runApp(childEnv({ REDIS_ENABLED: "false", RANKING_SOURCE: "bogus" }));

  assert.equal(r.timedOut, false, `${CHILD_MAX_MS}ms 안에 스스로 끝나지 않았다 — ${childNote(r)}`);
  assert.ok(r.code !== 0 && r.code !== null, `종료 코드가 0 이 아니어야 한다 — ${childNote(r)}`);
  assert.ok(r.stderr.includes("RANKING_SOURCE"), `stderr 에 RANKING_SOURCE 가 없다 — ${childNote(r)}`);
  assert.ok(r.stderr.includes("bogus"), `stderr 에 값 bogus 가 없다 — ${childNote(r)}`);
  assert.ok(!r.stdout.includes(LISTEN_MARK), `listen 했다 — ${childNote(r)}`);
});

// 행 #8
test("mv 로 기동하면 실효값 줄을 남긴다", { timeout: CHILD_TEST_TIMEOUT_MS }, async () => {
  const r = await runApp(
    childEnv({ REDIS_ENABLED: "false", RANKING_SOURCE: "mv", RANKING_REFRESH_MS: "3000" }),
    { onListen: async () => {} }
  );

  assert.ok(r.listened, `listen 하지 않았다 — ${childNote(r)}`);
  const lines = linesWithAll(r.stdout, ["RANKING_SOURCE=mv", "RANKING_REFRESH_MS=3000"]);
  assert.equal(lines.length, 1, `RANKING_SOURCE=mv · RANKING_REFRESH_MS=3000 이 든 줄 ${lines.length}개 — ${childNote(r)}`);
});

// 행 #9
test("env 없이 기동하면 실효값 live 를 남긴다", { timeout: CHILD_TEST_TIMEOUT_MS }, async () => {
  const r = await runApp(
    childEnv({ REDIS_ENABLED: "false", RANKING_SOURCE: undefined, RANKING_REFRESH_MS: undefined }),
    { onListen: async () => {} }
  );

  assert.ok(r.listened, `listen 하지 않았다 — ${childNote(r)}`);
  const lines = linesWithAll(r.stdout, ["RANKING_SOURCE=live"]);
  assert.equal(lines.length, 1, `RANKING_SOURCE=live 가 든 줄 ${lines.length}개 — ${childNote(r)}`);
});

// 행 #10
//   판정 가능 조건: 기동 줄(RANKING_SOURCE=mv)이 있어야 한다 — Redis 모드도 설정 검증과 기동 줄은 남긴다(계획 D1 · §5).
//   기동 줄 없이 "스케줄러 0" 만 보면 mv 를 읽지도 않은 앱에서 구조적으로 통과한다
test("Redis 모드에서는 mv 여도 스케줄러를 만들지 않는다", { timeout: CHILD_TEST_TIMEOUT_MS }, async () => {
  let sessions = null;
  const r = await runApp(
    childEnv({ REDIS_ENABLED: "true", RANKING_SOURCE: "mv", RANKING_REFRESH_MS: "100" }),
    {
      onListen: async () => {
        await sleep(REDIS_MODE_OBSERVE_MS);
        sessions = await refreshSessionCount();
      },
    }
  );

  assert.ok(r.listened, `listen 하지 않았다 — ${childNote(r)}`);
  const startLines = linesWithAll(r.stdout, ["RANKING_SOURCE=mv"]);
  assert.equal(startLines.length, 1, `판정 가능 조건 — 기동 줄(RANKING_SOURCE=mv) ${startLines.length}개 — ${childNote(r)}`);
  const refreshLines = linesWithAll(r.stdout + "\n" + r.stderr, [REFRESH_LOG_MARK]);
  assert.equal(refreshLines.length, 0, `${REFRESH_LOG_MARK} 줄: ${refreshLines.slice(0, 3).join(" | ")}`);
  assert.equal(sessions, 0, `kbo_test 의 kbo_ranking_refresh 세션 ${sessions}개`);
});
