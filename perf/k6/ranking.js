// ──────────────────────────────────────────────
// PREP-4 — 읽기 부하: 랭킹 조회 (1학기 k6/ranking_time.js 바탕)
//
// 실행:  k6 run perf/k6/ranking.js                                   (기본 400 VU · 2분)
//        k6 run -e SMOKE=1 perf/k6/ranking.js                         (smoke 기본 10 VU · 10초)
//        k6 run -e VUS=50 -e DURATION=30s -e SUMMARY_PATH=<저장소 기준 상대 경로> perf/k6/ranking.js
//        보통은 perf/scripts/run_experiment.sh 가 워밍업 · 회차마다 실행한다.
// 환경변수 (기본값):
//   VUS=400        (SMOKE=1 이면 10)   constant-vus 의 VU 수
//   DURATION=2m    (SMOKE=1 이면 10s)  부하 시간
//   URL=http://localhost/api/vote/1561/ranking?limit=5
//   SUMMARY_PATH   (없음)              요약 JSON 저장 경로. 없으면 stdout 에 한 줄 요약만 낸다.
//                                      Git Bash 의 경로 변환을 피하도록 저장소 기준 상대 경로를 쓴다.
//   STAGGER_MS=10                      첫 반복 전 VU 별 시차 단위 (ms, 0 이면 시차 없음)
//   CONN_ERROR_SLEEP_MS=100            연결 실패(status 0) 뒤 대기 (ms, 0 이면 쉬지 않음)
//     둘 다 0 이상의 정수만 받는다 — 그 밖(abc · 음수 · 소수)은 초기화에서 거부한다 (k6 inspect / run exit ≠ 0).
//     run_experiment.sh 는 넘기지 않는다 — k6 는 시스템 환경변수도 __ENV 로 읽으므로 호출 환경에서 바꿀 수 있다.
//
// 1학기 스크립트와 다른 점:
// - 응답 검사 — HTTP 200 · success=true · data 가 비어 있지 않은 배열이고 URL 의 limit 이하 ·
//   행마다 player_id 와 숫자 vote_count · vote_count 숫자 내림차순. 하나라도 어긋나면 ranking_failed 에 실패로 센다.
//   vote_count 는 DB 모드에서 문자열(bigint)이라 숫자로 바꿔 비교한다. 1561 은 상위 13명이 동점이고
//   랭킹 SQL 에 동점 정렬 키가 없으므로 선수 구성 · 순서는 보지 않는다.
// - 요약은 handleSummary 로 직접 만든다 (원격 jslib import 없음). p(99) 를 위해 summaryTrendStats 를 지정한다.
// - 반복 사이 sleep 없음 (1학기와 같다). 예외는 둘뿐이다 (FIX-READ-CONNBURST — Windows → Docker Desktop 포트 포워딩이
//   동시 연결 몰림을 받지 못해 연결 거부가 회차 내내 이어지던 것을 막는다):
//   첫 반복 전에만 VU 마다 (__VU − 1) × STAGGER_MS 를 쉬고(400 VU → 약 4초, 회차 집계에서 빼지 않는다),
//   응답 status 0 일 때만 CONN_ERROR_SLEEP_MS 를 쉰다. HTTP 500 등 status ≠ 0 실패 응답에는 쉬지 않는다.
//   연결 실패도 지금처럼 ranking_failed 에 실패로 세고, 따로 conn_failed 에 센다.
// ──────────────────────────────────────────────
import http from "k6/http";
import { sleep } from "k6";
import { Counter, Rate } from "k6/metrics";

const SMOKE = ["1", "true"].includes(String(__ENV.SMOKE || "").toLowerCase());
const VUS = parseInt(__ENV.VUS || (SMOKE ? "10" : "400"), 10);
const DURATION = __ENV.DURATION || (SMOKE ? "10s" : "2m");
const URL = __ENV.URL || "http://localhost/api/vote/1561/ranking?limit=5";
const SUMMARY_PATH = __ENV.SUMMARY_PATH || "";
const STAGGER_MS = msEnv("STAGGER_MS", 10);
const CONN_ERROR_SLEEP_MS = msEnv("CONN_ERROR_SLEEP_MS", 100);

/**
 * 밀리초 환경변수 (없거나 빈 값이면 기본값). 0 이상의 정수가 아니면 초기화를 거부한다.
 * @param {string} name 환경변수 이름
 * @param {number} def 기본값
 * @returns {number}
 */
function msEnv(name, def) {
  const s = (__ENV[name] || "").trim();
  if (s === "") return def;
  if (!/^\d+$/.test(s)) throw new Error(`ranking: 구성 거부 — ${name}='${s}' 는 0 이상의 정수여야 한다`);
  return parseInt(s, 10);
}

// URL 의 limit (없으면 상한 검사를 하지 않는다)
const LIMIT_MATCH = URL.match(/[?&]limit=(\d+)/);
const LIMIT = LIMIT_MATCH ? parseInt(LIMIT_MATCH[1], 10) : Infinity;

// 응답 검사 실패율 — true 를 더하면 실패
const rankingFailed = new Rate("ranking_failed");
// 연결 실패(status 0) 수 — ranking_failed 에도 실패로 들어간다
const connFailed = new Counter("conn_failed");

// 요약에 남기는 응답 시간 통계 (기본값에는 p(99) 가 없다)
const TREND_STATS = ["avg", "min", "med", "max", "p(90)", "p(95)", "p(99)"];

export const options = {
  scenarios: {
    ranking: {
      executor: "constant-vus",
      vus: VUS,
      duration: DURATION,
    },
  },
  summaryTrendStats: TREND_STATS,
};

// ──────────────────────────────────────────────
// 응답 검사
// ──────────────────────────────────────────────

/**
 * 랭킹 응답이 올바른지 본다 (상태 · 형태 · vote_count 숫자 내림차순).
 * @param {object} res k6 http 응답
 * @returns {boolean} 올바르면 true
 */
function rankingOk(res) {
  if (res.status !== 200) return false;
  let body;
  try {
    body = JSON.parse(res.body);
  } catch (e) {
    return false;
  }
  if (!body || body.success !== true || !Array.isArray(body.data)) return false;
  const rows = body.data;
  if (rows.length === 0 || rows.length > LIMIT) return false;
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
 * VU 한 번의 반복 — 랭킹 조회 요청 1건 (쉬는 곳은 머리말 참고).
 */
export default function () {
  if (__ITER === 0 && STAGGER_MS > 0) sleep(((__VU - 1) * STAGGER_MS) / 1000);
  const res = http.get(URL, { tags: { name: "GET_ranking" } });
  rankingFailed.add(!rankingOk(res));
  if (res.status === 0) {
    connFailed.add(1);
    if (CONN_ERROR_SLEEP_MS > 0) sleep(CONN_ERROR_SLEEP_MS / 1000);
  }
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
 * 테스트 끝 요약 — SUMMARY_PATH 가 있으면 그 파일에 JSON, stdout 에는 한 줄 요약.
 * JSON: vus · duration · url (실효값) · http_reqs(count, rate) · http_req_duration(avg, min, med, max, p(90), p(95), p(99)) ·
 *       http_req_failed(rate) · ranking_failed(rate, passes = 실패 수, fails = 성공 수) · iterations · test_run_duration_ms ·
 *       stagger_ms · conn_error_sleep_ms (실효값) · conn_failed(count = status 0 건수, 없으면 0)
 * @param {object} data k6 요약 데이터
 * @returns {object} 출력 대상 → 내용
 */
export function handleSummary(data) {
  const m = data.metrics || {};
  const dur = {};
  for (const k of TREND_STATS) dur[k] = val(m, "http_req_duration", k);
  const summary = {
    vus: VUS,
    duration: DURATION,
    url: URL,
    smoke: SMOKE,
    http_reqs: { count: val(m, "http_reqs", "count") || 0, rate: val(m, "http_reqs", "rate") || 0 },
    http_req_duration: dur,
    http_req_failed: { rate: val(m, "http_req_failed", "rate") },
    ranking_failed: {
      rate: val(m, "ranking_failed", "rate"),
      passes: val(m, "ranking_failed", "passes"),
      fails: val(m, "ranking_failed", "fails"),
    },
    iterations: val(m, "iterations", "count") || 0,
    test_run_duration_ms: data.state ? data.state.testRunDurationMs : null,
    stagger_ms: STAGGER_MS,
    conn_error_sleep_ms: CONN_ERROR_SLEEP_MS,
    conn_failed: { count: val(m, "conn_failed", "count") || 0 },
  };
  const fmt = (x) => (typeof x === "number" ? x.toFixed(2) : String(x));
  const line =
    `[ranking] vus=${VUS} duration=${DURATION} reqs=${summary.http_reqs.count} rps=${fmt(summary.http_reqs.rate)} ` +
    `med=${fmt(dur.med)}ms p95=${fmt(dur["p(95)"])}ms p99=${fmt(dur["p(99)"])}ms ranking_failed=${fmt(summary.ranking_failed.rate)} ` +
    `conn_failed=${summary.conn_failed.count}\n`;
  const out = { stdout: line };
  if (SUMMARY_PATH) out[SUMMARY_PATH] = JSON.stringify(summary, null, 2) + "\n";
  return out;
}
