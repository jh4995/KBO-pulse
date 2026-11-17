// ──────────────────────────────────────────────
// PREP-5 · FIX-MIXED-READRATE — 혼합 부하: 1561 투표(고정 도착률) + 랭킹 조회(고정 도착률) + 반영 지연 측정 VU 1개
//
// 실행:  k6 run perf/k6/mixed_1561.js                 (기본 구성)
//        k6 run -e SMOKE=1 perf/k6/mixed_1561.js      (smoke 기본 구성)
//        k6 run -e SMOKE=1 -e SUMMARY_PATH=<저장소 기준 상대 경로> perf/k6/mixed_1561.js
//        k6 run -e RANKING_ONLY=1 -e DURATION=30s perf/k6/mixed_1561.js   (랭킹만 — 혼합 워밍업)
//        보통은 perf/scripts/run_experiment.sh <ID> --test mixed 가 회차마다 실행한다.
// 시나리오:
//   vote     constant-arrival-rate — 부하 투표. 유저 = LOAD_USER_START + 시나리오 고유 반복 번호, 선수 = 1561 의 P 를 뺀 21명 순환
//   ranking  constant-arrival-rate — 부하 랭킹 조회 (limit=5, 응답 검사는 perf/k6/ranking.js 와 같다). 고정 읽기량 — 처리량이 아니라
//                                    지연 · 실패율 · dropped 를 본다 (랭킹 처리량은 read 테스트가 맡는다)
//   probe    constant-vus 1        — 반영 지연 측정. PROBE_INTERVAL 마다 P 에 투표하고 limit=22 랭킹을 반복 조회한다
//   RANKING_ONLY=1 이면 ranking 하나뿐이다 (투표 · 측정 없음 — 혼합 워밍업용)
// 환경변수 (기본값 / SMOKE=1 기본값):
//   VOTE_RATE=200 / 20             투표 도착률 (회/초, timeUnit 1s)
//   VOTE_MAX_VUS=VOTE_RATE × 5     투표 시나리오 maxVUs (기본 1000 / 100) — 쓰기가 막혀도 도착률을 지킬 VU 상한
//   VOTE_PRE_VUS=VOTE_MAX_VUS      투표 시나리오 preAllocatedVUs (기본 = 상한 — k6 가 부하 중에 VU 를 즉석 생성하지 않게 미리 확보)
//   RANKING_RATE=R / max(1, ⌈R/10⌉)  랭킹 도착률 (회/초, timeUnit 1s). R = RANKING_RATE_DEFAULT
//   RANKING_MAX_VUS=RANKING_RATE × 5   랭킹 시나리오 maxVUs
//   RANKING_PRE_VUS=RANKING_MAX_VUS    랭킹 시나리오 preAllocatedVUs (상한만 주면 그 값 — 투표와 같은 규칙)
//   RANKING_ONLY (없음)            1 이면 시나리오는 ranking 하나 (혼합 워밍업)
//   DURATION=2m / 10s              세 시나리오 공통 부하 시간
//   PROBE_INTERVAL=1s / 1s         측정 투표 간격
//   POLL_INTERVAL=100ms / 100ms    반영 확인 조회 간격 (첫 조회는 201 직후)
//   PROBE_TIMEOUT=30s / 5s         반영 대기 상한 — 넘으면 실패가 아니라 미반영(unreflected)
//   PROBE_PLAYER=806               측정 전용 선수 P (1561 선수 22명 중 하나 — 부하 투표는 나머지 21명)
//   LOAD_USER_START=200001  LOAD_USER_END=299000     부하 투표 유저 구간
//   PROBE_USER_START=299001 PROBE_USER_END=300000    측정 투표 유저 구간
//   FAULT_VOTE_PLAYER (없음)       검사용 — 부하 투표를 모두 이 선수 id 로 보낸다 (없는 id → 500 23503)
//   FAULT_POLL_URL    (없음)       검사용 — 반영 확인 조회를 이 URL 로 보낸다 (랭킹이 아니면 반영을 볼 수 없다 → 미반영)
//   SUMMARY_PATH      (없음)       요약 JSON 저장 경로 (저장소 기준 상대 경로). 없으면 stdout 에 한 줄 요약만
// 초기화 거부 (k6 run · inspect 가 exit≠0): 부하 · 측정 구간 시작 < 200001 (1~200,000 은 1561 에 이미 투표 — 409) ·
//   구간 끝 > 300000 (시드 유저 끝) · 시작 > 끝 · 부하 · 측정 구간이 겹침 · VOTE_RATE × DURATION > 부하 구간 크기 ·
//   VOTE_PRE_VUS · VOTE_MAX_VUS 가 1 이상의 정수가 아님 · VOTE_PRE_VUS > VOTE_MAX_VUS ·
//   RANKING_RATE · RANKING_PRE_VUS · RANKING_MAX_VUS 가 1 이상의 정수가 아님 · RANKING_PRE_VUS > RANKING_MAX_VUS ·
//   RANKING_VUS 를 줌 (FIX-MIXED-READRATE 에서 없어졌다 — 랭킹은 고정 도착률, RANKING_RATE 를 쓴다) ·
//   측정 투표 상한(DURATION ÷ PROBE_INTERVAL + 1) > 측정 구간 크기 · PROBE_PLAYER 가 1561 선수가 아님 · 숫자 · 시간 형식 오류
//
// 반영 지연 판정 (오케 결정 1): P 의 표 수는 측정 투표로만 바뀐다 → 처음 조회한 P 의 vote_count 에 측정 투표 201 수를 더한 값이
//   목표다. 목표 이상인 첫 조회가 반영 — 지연 = 그 조회의 요청 시작 시각 − 투표 201 응답 시각 (요청 시작 기준),
//   응답 기준 = 그 조회의 응답 시각 − 201 응답 시각, 분해능 = 그 조회 요청 시작 − 직전 조회 요청 시작(첫 조회면 201 응답).
//   타임아웃까지 못 보면 미반영, 부하 시간이 끝나 판정하지 못하면 미완료(표본에서 뺀다). 판정은 순위가 아니라 카운트로 한다.
// 측정 VU 의 투표 · 조회는 vote · ranking 지표(vote · vote_failed · ranking · ranking_failed)에 넣지 않는다 — reflect_lag 에 따로 센다.
// 반복 사이 sleep: vote · ranking 없음, probe 는 측정 간격 · 조회 간격만큼 쉰다.
// ──────────────────────────────────────────────
import http from "k6/http";
import { sleep } from "k6";
import exec from "k6/execution";
import { Counter, Rate, Trend } from "k6/metrics";

const BASE_URL = "http://localhost";
const GAME_ID = 1561;
// 1561 선수 22명 (k6/vote_iter.js 와 같다, perf/sql/seed_perf.sql)
const PLAYER_IDS = [29, 199, 216, 238, 244, 252, 261, 324, 361, 384, 395, 443, 451, 495, 533, 683, 705, 712, 713, 756, 798, 806];
// 투표 유저로 쓸 수 있는 구간 — 1~200,000 은 1561 에 이미 투표했고(409), 시드 유저는 300,000 까지다 (perf/sql/seed_perf.sql)
const USER_MIN = 200001;
const USER_MAX = 300000;
const RANKING_LIMIT = 5;
const RANKING_URL = `${BASE_URL}/api/vote/${GAME_ID}/ranking?limit=${RANKING_LIMIT}`;
const JSON_HEADERS = { "Content-Type": "application/json" };

// ──────────────────────────────────────────────
// 구성 (__ENV) · 초기화 검사
// ──────────────────────────────────────────────
/**
 * 참/거짓 환경변수 — 값이 "1" 또는 "true"(대소문자 무시)면 true.
 * @param {string} name 환경변수 이름
 * @returns {boolean}
 */
function boolEnv(name) {
  return ["1", "true"].includes(String(__ENV[name] || "").toLowerCase());
}

const SMOKE = boolEnv("SMOKE");
// 랭킹만 모드 (혼합 워밍업) — 시나리오는 ranking 하나
const RANKING_ONLY = boolEnv("RANKING_ONLY");
const SUMMARY_PATH = __ENV.SUMMARY_PATH || "";
const ERRORS = [];
// 랭킹 도착률 기본값 R (회/초) — FIX-MIXED-READRATE 보정 실행으로 확정 (30/s 채택 · 35/s 기각, perf/README.md §1-4). SMOKE=1 기본값은 max(1, ⌈R/10⌉)
const RANKING_RATE_DEFAULT = 30;

/**
 * 문자열 환경변수 — 앞뒤 공백을 뺀 값 (없거나 빈 값이면 null).
 * @param {string} name 환경변수 이름
 * @returns {string|null}
 */
function envStr(name) {
  const raw = __ENV[name];
  if (raw === undefined) return null;
  const s = String(raw).trim();
  return s === "" ? null : s;
}

/**
 * 정수 환경변수 (없거나 빈 값이면 기본값). 정수가 아니면 ERRORS 에 사유를 넣고 NaN.
 * @param {string} name 환경변수 이름
 * @param {number|null} def 기본값 (null 이면 없음)
 * @returns {number|null}
 */
function intEnv(name, def) {
  const s = envStr(name);
  if (s === null) return def;
  if (!/^-?\d+$/.test(s)) {
    ERRORS.push(`${name}='${s}' 는 정수가 아니다`);
    return NaN;
  }
  return parseInt(s, 10);
}

/**
 * k6 시간 문자열(예 2m · 10s · 1m30s · 100ms · 1h) → 밀리초. 형식이 틀리면 NaN.
 * @param {string} s 시간 문자열
 * @returns {number}
 */
function durationMs(s) {
  const str = String(s).trim();
  const unit = { ms: 1, s: 1000, m: 60000, h: 3600000 };
  const re = /(\d+(?:\.\d+)?)(ms|s|m|h)/g;
  let total = 0;
  let consumed = "";
  let m;
  while ((m = re.exec(str)) !== null) {
    total += parseFloat(m[1]) * unit[m[2]];
    consumed += m[0];
  }
  return consumed !== "" && consumed === str ? total : NaN;
}

/**
 * 시간 환경변수 (없거나 빈 값이면 기본값) — {text, ms}. 형식이 틀리면 ERRORS 에 사유.
 * @param {string} name 환경변수 이름
 * @param {string} def 기본값
 * @returns {{text: string, ms: number}}
 */
function durEnv(name, def) {
  const s = envStr(name);
  const text = s === null ? def : s;
  const ms = durationMs(text);
  if (!(ms > 0)) ERRORS.push(`${name}='${text}' 는 0 보다 큰 시간(예 2m · 10s · 100ms)이 아니다`);
  return { text, ms };
}

/**
 * 고정 도착률 시나리오 구성 — <prefix>_RATE · <prefix>_MAX_VUS · <prefix>_PRE_VUS 를 이 순서로 읽는다 (검사는 checkArrival).
 * 기본 상한 = 도착률 × 5, 미리 확보 = 상한 (상한만 주면 미리 확보도 그 값). 투표 · 랭킹이 같은 규칙을 쓴다.
 * @param {string} prefix 환경변수 앞부분 (VOTE · RANKING)
 * @param {number} rateDefault 도착률 기본값 (회/초)
 * @returns {{prefix: string, rate: number, preVUs: number, maxVUs: number}}
 */
function arrivalEnv(prefix, rateDefault) {
  const rate = intEnv(`${prefix}_RATE`, rateDefault);
  const maxVUs = intEnv(`${prefix}_MAX_VUS`, rate * 5);
  const preVUs = intEnv(`${prefix}_PRE_VUS`, maxVUs);
  return { prefix, rate, preVUs, maxVUs };
}

/**
 * 고정 도착률 구성 검사 — 도착률 ≥ 1 · 준 VU 값 ≥ 1 · 미리 확보 ≤ 상한. 어긋나면 ERRORS 에 사유.
 * VU 는 준 값만 검사한다 (기본값은 도착률에서 나온다 — 도착률이 틀리면 그 사유로 거부된다)
 * @param {{prefix: string, rate: number, preVUs: number, maxVUs: number}} a arrivalEnv 결과
 */
function checkArrival(a) {
  const p = a.prefix;
  if (!(a.rate >= 1)) ERRORS.push(`${p}_RATE=${a.rate} 는 1 이상이어야 한다`);
  if (envStr(`${p}_MAX_VUS`) !== null && !(a.maxVUs >= 1)) ERRORS.push(`${p}_MAX_VUS=${a.maxVUs} 는 1 이상이어야 한다`);
  if (envStr(`${p}_PRE_VUS`) !== null && !(a.preVUs >= 1)) ERRORS.push(`${p}_PRE_VUS=${a.preVUs} 는 1 이상이어야 한다`);
  if (a.preVUs >= 1 && a.maxVUs >= 1 && a.preVUs > a.maxVUs) {
    ERRORS.push(`${p}_PRE_VUS=${a.preVUs} 가 ${p}_MAX_VUS=${a.maxVUs} 보다 크다 (preAllocatedVUs ≤ maxVUs)`);
  }
}

const VOTE = arrivalEnv("VOTE", SMOKE ? 20 : 200);
const RANKING = arrivalEnv("RANKING", SMOKE ? Math.max(1, Math.ceil(RANKING_RATE_DEFAULT / 10)) : RANKING_RATE_DEFAULT);
const DURATION = durEnv("DURATION", SMOKE ? "10s" : "2m");
const PROBE_INTERVAL = durEnv("PROBE_INTERVAL", "1s");
const POLL_INTERVAL = durEnv("POLL_INTERVAL", "100ms");
const PROBE_TIMEOUT = durEnv("PROBE_TIMEOUT", SMOKE ? "5s" : "30s");
const PROBE_PLAYER = intEnv("PROBE_PLAYER", 806);
const LOAD_USER_START = intEnv("LOAD_USER_START", 200001);
const LOAD_USER_END = intEnv("LOAD_USER_END", 299000);
const PROBE_USER_START = intEnv("PROBE_USER_START", 299001);
const PROBE_USER_END = intEnv("PROBE_USER_END", 300000);
const FAULT_VOTE_PLAYER = intEnv("FAULT_VOTE_PLAYER", null);
const FAULT_POLL_URL = envStr("FAULT_POLL_URL");
const POLL_URL = FAULT_POLL_URL || `${BASE_URL}/api/vote/${GAME_ID}/ranking?limit=${PLAYER_IDS.length}`;
// 부하 투표 선수 = P 를 뺀 1561 선수
const LOAD_PLAYERS = PLAYER_IDS.filter((p) => p !== PROBE_PLAYER);

checkArrival(VOTE);
// 랭킹 고정 VU(RANKING_VUS)는 없어졌다 — 주면 무시하지 않고 거부한다 (옛 구성으로 잘못 측정하지 않게)
if (envStr("RANKING_VUS") !== null) {
  ERRORS.push(`RANKING_VUS 는 없어졌다 (랭킹은 고정 도착률 — FIX-MIXED-READRATE) — RANKING_RATE(회/초) · RANKING_PRE_VUS · RANKING_MAX_VUS 를 쓴다`);
}
checkArrival(RANKING);
if (!PLAYER_IDS.includes(PROBE_PLAYER)) ERRORS.push(`PROBE_PLAYER=${PROBE_PLAYER} 는 1561 선수(${PLAYER_IDS.join(",")})가 아니다`);

/**
 * 유저 구간 검사 — 시작 ≥ 200001 · 끝 ≤ 300000 · 시작 ≤ 끝. 어긋나면 ERRORS 에 사유.
 * @param {string} label 구간 이름
 * @param {number} start 시작 유저
 * @param {number} end 끝 유저
 */
function checkRange(label, start, end) {
  if (!Number.isFinite(start) || !Number.isFinite(end)) return;
  if (start < USER_MIN) ERRORS.push(`${label} 유저 구간 시작 ${start} 이 ${USER_MIN} 보다 작다 (유저 1~200000 은 1561 에 이미 투표했다 — 409)`);
  if (end > USER_MAX) ERRORS.push(`${label} 유저 구간 끝 ${end} 이 ${USER_MAX} 을 넘는다 (시드 유저는 ${USER_MAX} 까지)`);
  if (start > end) ERRORS.push(`${label} 유저 구간 시작 ${start} 이 끝 ${end} 보다 크다`);
}
checkRange("부하", LOAD_USER_START, LOAD_USER_END);
checkRange("측정", PROBE_USER_START, PROBE_USER_END);
if (LOAD_USER_START <= PROBE_USER_END && PROBE_USER_START <= LOAD_USER_END) {
  ERRORS.push(`부하 유저 구간 ${LOAD_USER_START}~${LOAD_USER_END} 와 측정 유저 구간 ${PROBE_USER_START}~${PROBE_USER_END} 가 겹친다`);
}
const LOAD_SIZE = LOAD_USER_END - LOAD_USER_START + 1;
const PROBE_SIZE = PROBE_USER_END - PROBE_USER_START + 1;
const MAX_LOAD_VOTES = Math.ceil((VOTE.rate * DURATION.ms) / 1000);
const MAX_PROBE_VOTES = Math.floor(DURATION.ms / PROBE_INTERVAL.ms) + 1;
if (MAX_LOAD_VOTES > LOAD_SIZE) {
  ERRORS.push(`회차 투표 상한 ${MAX_LOAD_VOTES} (VOTE_RATE ${VOTE.rate} × ${DURATION.ms / 1000}s) 이 부하 유저 구간 크기 ${LOAD_SIZE} (${LOAD_USER_START}~${LOAD_USER_END}) 를 넘는다`);
}
if (MAX_PROBE_VOTES > PROBE_SIZE) {
  ERRORS.push(`측정 투표 상한 ${MAX_PROBE_VOTES} (DURATION ÷ PROBE_INTERVAL + 1) 이 측정 유저 구간 크기 ${PROBE_SIZE} (${PROBE_USER_START}~${PROBE_USER_END}) 를 넘는다`);
}
if (ERRORS.length > 0) {
  throw new Error("mixed_1561: 구성 거부 — " + ERRORS.join(" / "));
}

// ──────────────────────────────────────────────
// 지표 — 부하(vote · ranking)와 측정(reflect_*, probe_*)을 나눈다
// ──────────────────────────────────────────────
const TREND_STATS = ["avg", "min", "med", "max", "p(90)", "p(95)", "p(99)"];

const voteReqs = new Counter("vote_reqs");
const voteDuration = new Trend("vote_duration", true);
const voteFailed = new Rate("vote_failed");
const rankingReqs = new Counter("ranking_reqs");
const rankingDuration = new Trend("ranking_duration", true);
const rankingFailed = new Rate("ranking_failed");
// 부하 구간 밖이라 요청 없이 버린 투표 반복 — constant-arrival-rate 는 rate × duration 보다 1회 더 시작할 수 있어
// 경계 구성(회차 투표 상한 = 구간 크기)에서는 마지막 반복이 구간을 넘을 수 있다 (실측 0 또는 1)
const loadOutOfRange = new Counter("load_out_of_range");

// 부하 투표 응답 status 별 · 실패 code 별 (k6 지표는 초기화 때만 만들 수 있어 키를 미리 정한다 — 목록 밖은 other)
const STATUS_KEYS = ["0", "200", "201", "400", "404", "409", "429", "500", "502", "503", "504"];
const CODE_KEYS = ["DUPLICATE_VOTE", "BAD_REQUEST", "NOT_FOUND", "INTERNAL_ERROR", "23503", "23505", "40001", "40P01", "53300", "57014", "57P01"];
// Counter 키 = 목록 + other (code 는 none 도 — 응답에 JSON error.code 가 없음: status 0 · nginx 502 HTML 등)
const STATUS_COUNTER_KEYS = STATUS_KEYS.concat(["other"]);
const CODE_COUNTER_KEYS = CODE_KEYS.concat(["other", "none"]);
const statusCounters = {};
for (const k of STATUS_COUNTER_KEYS) statusCounters[k] = new Counter(`vote_status_${k}`);
const codeCounters = {};
for (const k of CODE_COUNTER_KEYS) codeCounters[k] = new Counter(`vote_code_${k}`);

const probeVotes = new Counter("probe_votes");
const probeVotesCreated = new Counter("probe_votes_created");
const probePolls = new Counter("probe_polls");
const reflected = new Counter("reflect_reflected");
const unreflected = new Counter("reflect_unreflected");
const incomplete = new Counter("reflect_incomplete");
const firstPoll = new Counter("reflect_first_poll");
const lagRequest = new Trend("reflect_lag_request_ms", true);
const lagResponse = new Trend("reflect_lag_response_ms", true);
const resolution = new Trend("reflect_resolution_ms", true);
const respMinusReq = new Trend("reflect_response_minus_request_ms", true);

/**
 * constant-arrival-rate 시나리오 (timeUnit 1s · 부하 시간 DURATION).
 * @param {string} execName 실행 함수 이름 (vote · ranking)
 * @param {{rate: number, preVUs: number, maxVUs: number}} a arrivalEnv 결과
 * @returns {object} k6 시나리오
 */
function arrivalScenario(execName, a) {
  return {
    executor: "constant-arrival-rate",
    exec: execName,
    rate: a.rate,
    timeUnit: "1s",
    duration: DURATION.text,
    preAllocatedVUs: a.preVUs,
    maxVUs: a.maxVUs,
  };
}

// 랭킹 — 고정 도착률 (FIX-MIXED-READRATE, 오케 결정 1: 고정 읽기 + 고정 쓰기)
const SCENARIOS = RANKING_ONLY
  ? { ranking: arrivalScenario("ranking", RANKING) }
  : {
      vote: arrivalScenario("vote", VOTE),
      ranking: arrivalScenario("ranking", RANKING),
      probe: {
        executor: "constant-vus",
        exec: "probe",
        vus: 1,
        duration: DURATION.text,
      },
    };
// 시나리오별 dropped — 하위 지표는 thresholds 에 선언해야 요약에 생긴다 (count>=0 은 늘 통과 — 판정이 아니라 집계용)
const THRESHOLDS = RANKING_ONLY
  ? { "dropped_iterations{scenario:ranking}": ["count>=0"] }
  : { "dropped_iterations{scenario:vote}": ["count>=0"], "dropped_iterations{scenario:ranking}": ["count>=0"] };

export const options = {
  scenarios: SCENARIOS,
  thresholds: THRESHOLDS,
  summaryTrendStats: TREND_STATS,
};

// ──────────────────────────────────────────────
// 응답 해석
// ──────────────────────────────────────────────

/**
 * JSON 본문 (해석 실패면 null).
 * @param {object} res k6 http 응답
 * @returns {object|null}
 */
function bodyOf(res) {
  try {
    return JSON.parse(res.body);
  } catch (e) {
    return null;
  }
}

/**
 * 랭킹 응답의 행 배열 — 200 · success=true · data 배열일 때만 (아니면 null).
 * @param {object} res k6 http 응답
 * @returns {object[]|null}
 */
function rowsOf(res) {
  if (res.status !== 200) return null;
  const body = bodyOf(res);
  if (!body || body.success !== true || !Array.isArray(body.data)) return null;
  return body.data;
}

/**
 * 랭킹 응답이 올바른지 본다 (perf/k6/ranking.js 의 rankingOk 와 같다 — 상태 · 형태 · vote_count 숫자 내림차순).
 * @param {object} res k6 http 응답
 * @returns {boolean} 올바르면 true
 */
function rankingOk(res) {
  const rows = rowsOf(res);
  if (rows === null) return false;
  if (rows.length === 0 || rows.length > RANKING_LIMIT) return false;
  let prev = Infinity;
  for (const row of rows) {
    if (!row || row.player_id === undefined || row.player_id === null) return false;
    const raw = row.vote_count;
    if (raw === undefined || raw === null || String(raw).trim() === "") return false;
    const n = Number(raw);
    if (!Number.isFinite(n) || n > prev) return false;
    prev = n;
  }
  return true;
}

/**
 * 랭킹 응답에서 선수 하나의 vote_count (응답이 랭킹이 아니거나 그 선수가 없으면 null).
 * @param {object} res k6 http 응답
 * @param {number} player 선수 id
 * @returns {number|null}
 */
function countOf(res, player) {
  const rows = rowsOf(res);
  if (rows === null) return null;
  for (const row of rows) {
    if (row && Number(row.player_id) === player) {
      const n = Number(row.vote_count);
      return Number.isFinite(n) ? n : null;
    }
  }
  return null;
}

// 목록 밖 code 는 VU 마다 한 번만 알린다 (code 별 수는 other 에 센다)
const warnedCodes = {};

/**
 * 실패한 투표 응답의 code 키 (CODE_KEYS · other · none).
 * @param {object} res k6 http 응답
 * @returns {string}
 */
function codeKeyOf(res) {
  const body = bodyOf(res);
  const code = body && body.error && body.error.code !== undefined && body.error.code !== null ? String(body.error.code) : "";
  if (code === "") return "none";
  if (CODE_KEYS.includes(code)) return code;
  if (!warnedCodes[code]) {
    warnedCodes[code] = true;
    console.warn(`[mixed] 목록 밖 투표 실패 code '${code}' (status ${res.status}) — vote_fail_codes.other 에 센다`);
  }
  return "other";
}

// ──────────────────────────────────────────────
// 시나리오
// ──────────────────────────────────────────────

/**
 * 부하 투표 1건 — 유저 = LOAD_USER_START + 시나리오 고유 반복 번호 (회차 안에서 겹치지 않는다).
 */
export function vote() {
  const i = exec.scenario.iterationInTest;
  const user = LOAD_USER_START + i;
  // 초기화 검사는 rate × duration 만 막는다 — 실행기가 1회 더 시작한 반복은 요청 없이 버리고 센다 (요약 load_out_of_range)
  if (user > LOAD_USER_END) {
    loadOutOfRange.add(1);
    return;
  }
  const player = FAULT_VOTE_PLAYER !== null ? FAULT_VOTE_PLAYER : LOAD_PLAYERS[i % LOAD_PLAYERS.length];
  const res = http.post(`${BASE_URL}/api/vote/${GAME_ID}/${player}`, JSON.stringify({ userId: user }), {
    headers: JSON_HEADERS,
    tags: { name: "POST_vote" },
  });
  voteReqs.add(1);
  voteDuration.add(res.timings.duration);
  const ok = res.status === 201;
  voteFailed.add(!ok);
  const sk = String(res.status);
  statusCounters[STATUS_KEYS.includes(sk) ? sk : "other"].add(1);
  if (!ok) codeCounters[codeKeyOf(res)].add(1);
}

/**
 * 부하 랭킹 조회 1건.
 */
export function ranking() {
  const res = http.get(RANKING_URL, { tags: { name: "GET_ranking" } });
  rankingReqs.add(1);
  rankingDuration.add(res.timings.duration);
  rankingFailed.add(!rankingOk(res));
}

// 측정 VU 의 기대 P 표 수 (첫 조회 값 + 측정 투표 201 수). 아직 모르면 null
let expected = null;

/**
 * 반영 확인 조회 1건 — P 의 vote_count (볼 수 없으면 null).
 * @returns {number|null}
 */
function poll() {
  const res = http.get(POLL_URL, { tags: { name: "GET_probe_ranking" } });
  probePolls.add(1);
  return countOf(res, PROBE_PLAYER);
}

/**
 * 측정 1건 — P 에 투표하고 반영될 때까지 조회한 뒤 측정 간격을 맞춘다.
 */
export function probe() {
  const t0 = Date.now();
  const endAt = exec.scenario.startTime + DURATION.ms;
  const pause = () => {
    const wait = Math.min(t0 + PROBE_INTERVAL.ms, endAt) - Date.now();
    if (wait > 0) sleep(wait / 1000);
  };
  if (expected === null) {
    const base = poll();
    if (base !== null) expected = base;
  }
  const user = PROBE_USER_START + exec.scenario.iterationInTest;
  if (user > PROBE_USER_END) {
    pause(); // 초기화 검사(측정 투표 상한)로 일어나지 않는다
    return;
  }
  const res = http.post(`${BASE_URL}/api/vote/${GAME_ID}/${PROBE_PLAYER}`, JSON.stringify({ userId: user }), {
    headers: JSON_HEADERS,
    tags: { name: "POST_probe_vote" },
  });
  const tVote = Date.now();
  probeVotes.add(1);
  if (res.status !== 201) {
    pause();
    return;
  }
  probeVotesCreated.add(1);
  // 목표 = 지금까지의 기대 P 표 수 + 이번 201 (첫 조회를 못 했으면 판정할 수 없다 — 타임아웃까지 미반영)
  if (expected !== null) expected += 1;
  let prevReq = tVote;
  let first = true;
  for (;;) {
    const now = Date.now();
    if (now - tVote >= PROBE_TIMEOUT.ms) {
      unreflected.add(1);
      break;
    }
    if (now >= endAt) {
      incomplete.add(1);
      break;
    }
    const tReq = Date.now();
    const c = poll();
    const tRes = Date.now();
    if (expected !== null && c !== null && c >= expected) {
      reflected.add(1);
      if (first) firstPoll.add(1);
      lagRequest.add(tReq - tVote);
      lagResponse.add(tRes - tVote);
      resolution.add(tReq - prevReq);
      respMinusReq.add(tRes - tReq);
      if (c > expected) expected = c;
      break;
    }
    first = false;
    prevReq = tReq;
    sleep(POLL_INTERVAL.ms / 1000);
  }
  pause();
}

// ──────────────────────────────────────────────
// 요약
// ──────────────────────────────────────────────

/**
 * 지표 값 하나 (없으면 null).
 * @param {object} metrics data.metrics
 * @param {string} name 지표 이름
 * @param {string} key values 의 키
 * @returns {number|null}
 */
function val(metrics, name, key) {
  const m = metrics[name];
  if (!m || !m.values || m.values[key] === undefined) return null;
  return m.values[key];
}

/**
 * 2칸 들여쓴 JSON 텍스트 (JSON.stringify(v, null, 2) 와 같은 형식).
 * k6(goja)의 JSON.stringify 는 빈 객체 {} 뒤에서 들여쓰기 단계를 잃어 이후 블록이 2칸씩 밀린다 —
 * run_experiment.sh 는 요약을 줄 단위(최상위 2칸 · 블록 안 4칸)로 읽으므로 형식을 직접 만든다.
 * @param {*} v 값
 * @param {number} depth 들여쓰기 단계
 * @returns {string}
 */
function pretty(v, depth) {
  const pad = "  ".repeat(depth);
  if (Array.isArray(v)) {
    if (v.length === 0) return "[]";
    return "[\n" + v.map((x) => pad + "  " + pretty(x, depth + 1)).join(",\n") + "\n" + pad + "]";
  }
  if (v !== null && typeof v === "object") {
    const keys = Object.keys(v);
    if (keys.length === 0) return "{}";
    return "{\n" + keys.map((k) => pad + "  " + JSON.stringify(k) + ": " + pretty(v[k], depth + 1)).join(",\n") + "\n" + pad + "}";
  }
  return v === undefined ? "null" : JSON.stringify(v);
}

/**
 * 키 목록의 Counter 수 중 0 이 아닌 것만 {키: 수}.
 * @param {object} metrics data.metrics
 * @param {string} prefix 지표 이름 앞부분
 * @param {string[]} keys 키 목록
 * @returns {object}
 */
function counts(metrics, prefix, keys) {
  const out = {};
  for (const k of keys) {
    const n = val(metrics, prefix + k, "count") || 0;
    if (n > 0) out[k] = n;
  }
  return out;
}

/**
 * 테스트 끝 요약 — SUMMARY_PATH 가 있으면 그 파일에 JSON(pretty — 2칸 들여쓰기, run_experiment.sh 가 줄 단위로 읽는다), stdout 에는 한 줄 요약.
 * JSON: smoke · duration · config(실효 구성) · http_reqs(count, rate — 모든 요청) · http_req_duration · http_req_failed ·
 *       vote · ranking(count, rate, avg, min, med, max, p(90), p(95), p(99) — 부하만) · vote_failed · ranking_failed(rate, passes = 실패 수, fails = 성공 수) ·
 *       vote_status{status: 수} · vote_fail_codes{code: 수} (0 인 키는 없다) ·
 *       dropped_iterations(k6 합계) · vote_dropped_iterations · ranking_dropped_iterations(시나리오별) · load_out_of_range ·
 *       vus_peak(k6 vus 지표 max — 세 시나리오 활성 VU 최댓값. dropped 가 투표 maxVUs 도달 때문인지 가린다) ·
 *       reflect_lag{player, poll_interval_ms, probe_interval_ms, timeout_ms, samples, reflected, unreflected, incomplete, first_poll,
 *                   votes, votes_created, polls, lag_request_ms{avg, max}, lag_response_ms{avg, max}, resolution_ms{avg, max},
 *                   response_minus_request_ms{min}} · iterations · test_run_duration_ms
 * @param {object} data k6 요약 데이터
 * @returns {object} 출력 대상 → 내용
 */
export function handleSummary(data) {
  const m = data.metrics || {};
  const trend = (name) => {
    const o = {};
    for (const k of TREND_STATS) o[k] = val(m, name, k);
    return o;
  };
  const load = (reqs, dur) => Object.assign({ count: val(m, reqs, "count") || 0, rate: val(m, reqs, "rate") || 0 }, trend(dur));
  const rate = (name) => ({ rate: val(m, name, "rate"), passes: val(m, name, "passes"), fails: val(m, name, "fails") });
  const n = (name) => val(m, name, "count") || 0;
  const avgMax = (name) => ({ avg: val(m, name, "avg"), max: val(m, name, "max") });
  const nReflected = n("reflect_reflected");
  const nUnreflected = n("reflect_unreflected");
  const summary = {
    smoke: SMOKE,
    duration: DURATION.text,
    config: {
      vote_rate: VOTE.rate,
      vote_pre_vus: VOTE.preVUs,
      vote_max_vus: VOTE.maxVUs,
      ranking_rate: RANKING.rate,
      ranking_pre_vus: RANKING.preVUs,
      ranking_max_vus: RANKING.maxVUs,
      duration: DURATION.text,
      probe_interval: PROBE_INTERVAL.text,
      poll_interval: POLL_INTERVAL.text,
      probe_timeout: PROBE_TIMEOUT.text,
      probe_player: PROBE_PLAYER,
      load_users: { start: LOAD_USER_START, end: LOAD_USER_END },
      probe_users: { start: PROBE_USER_START, end: PROBE_USER_END },
      fault_vote_player: FAULT_VOTE_PLAYER,
      fault_poll_url: FAULT_POLL_URL,
      ranking_url: RANKING_URL,
      poll_url: POLL_URL,
    },
    http_reqs: { count: n("http_reqs"), rate: val(m, "http_reqs", "rate") || 0 },
    http_req_duration: trend("http_req_duration"),
    http_req_failed: { rate: val(m, "http_req_failed", "rate") },
    vote: load("vote_reqs", "vote_duration"),
    ranking: load("ranking_reqs", "ranking_duration"),
    vote_failed: rate("vote_failed"),
    ranking_failed: rate("ranking_failed"),
    vote_status: counts(m, "vote_status_", STATUS_COUNTER_KEYS),
    vote_fail_codes: counts(m, "vote_code_", CODE_COUNTER_KEYS),
    dropped_iterations: n("dropped_iterations"),
    vote_dropped_iterations: n("dropped_iterations{scenario:vote}"),
    ranking_dropped_iterations: n("dropped_iterations{scenario:ranking}"),
    load_out_of_range: n("load_out_of_range"),
    vus_peak: val(m, "vus", "max"),
    reflect_lag: {
      player: PROBE_PLAYER,
      poll_interval_ms: POLL_INTERVAL.ms,
      probe_interval_ms: PROBE_INTERVAL.ms,
      timeout_ms: PROBE_TIMEOUT.ms,
      samples: nReflected + nUnreflected,
      reflected: nReflected,
      unreflected: nUnreflected,
      incomplete: n("reflect_incomplete"),
      first_poll: n("reflect_first_poll"),
      votes: n("probe_votes"),
      votes_created: n("probe_votes_created"),
      polls: n("probe_polls"),
      lag_request_ms: avgMax("reflect_lag_request_ms"),
      lag_response_ms: avgMax("reflect_lag_response_ms"),
      resolution_ms: avgMax("reflect_resolution_ms"),
      response_minus_request_ms: { min: val(m, "reflect_response_minus_request_ms", "min") },
    },
    iterations: n("iterations"),
    test_run_duration_ms: data.state ? data.state.testRunDurationMs : null,
  };
  const fmt = (x) => (typeof x === "number" ? x.toFixed(2) : String(x));
  const rl = summary.reflect_lag;
  const line =
    `[mixed] duration=${DURATION.text} reqs=${summary.http_reqs.count} · ` +
    `vote rate=${VOTE.rate}/s n=${summary.vote.count} p95=${fmt(summary.vote["p(95)"])}ms failed=${fmt(summary.vote_failed.rate)} dropped=${summary.vote_dropped_iterations} · ` +
    `ranking rate=${RANKING.rate}/s n=${summary.ranking.count} med=${fmt(summary.ranking.med)}ms p95=${fmt(summary.ranking["p(95)"])}ms failed=${fmt(summary.ranking_failed.rate)} dropped=${summary.ranking_dropped_iterations} · ` +
    `reflect samples=${rl.samples} unreflected=${rl.unreflected} incomplete=${rl.incomplete} lag_req max=${fmt(rl.lag_request_ms.max)}ms\n`;
  const out = { stdout: line };
  if (SUMMARY_PATH) out[SUMMARY_PATH] = pretty(summary, 0) + "\n";
  return out;
}
