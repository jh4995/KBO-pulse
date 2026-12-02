// src/api/gameApi.js
// server/routes/{game,vote,stats}.js 를 기준으로 작성.
// 응답 포맷: utils/response.js의 success(data) -> { success: true, data }
//           errorHandler.js -> 실패 시 { success: false, error: { code, message } }
// 이 파일에서는 .data만 꺼내서 화면에 넘긴다.
//
// [4차] 에러 분류: 모든 실패는 ApiError로 던지고, kind 필드로 종류를 구분한다.
//   network : 서버에 도달하지 못함 (서버 다운, 네트워크 끊김, 타임아웃)
//   client  : 4xx — 요청 자체가 거절됨 (GAME_NOT_LIVE, DUPLICATE_VOTE 등). 재시도해도 결과가 같다.
//   server  : 5xx — 서버 내부 문제. 잠시 후 재시도하면 될 수 있다.
// 사용자에게 해야 할 안내가 종류마다 다르기 때문에 화면은 status 대신 kind를 본다.
//
// [4차] 목 모드: VITE_USE_MOCK=true 이면 실제 fetch 대신 mockApi.js가 가짜 Response를 돌려준다.
// 가짜 응답도 아래 request()의 분류 로직을 그대로 거치므로, 에러 처리 경로까지 함께 검증된다.

const BASE_URL = import.meta.env?.VITE_API_BASE_URL || '/api';
const USE_MOCK = import.meta.env?.VITE_USE_MOCK === 'true';
const TIMEOUT_MS = 10000;

class ApiError extends Error {
  constructor(message, status = 0, code = null, kind = 'unknown') {
    super(message);
    this.name = 'ApiError';
    this.status = status;
    this.code = code;
    this.kind = kind; // 'network' | 'client' | 'server' | 'unknown'
  }
}

// 우리 서버(errorHandler)는 성공이든 실패든 항상 JSON으로 응답한다.
// 따라서 JSON이 아닌 응답은 상태 코드와 상관없이 "우리 서버에 도달하지 못함"으로 본다.
//   예) 백엔드가 꺼져 Vite 프록시/nginx가 대신 준 5xx,
//       80번 포트를 XAMPP Apache가 가로채서 준 404 HTML 페이지 (실제로 겪은 사례)
// 502/504는 게이트웨이가 서버에 닿지 못했다는 뜻이라 JSON이어도 network로 본다.
function classifyStatus(status, isJson) {
  if (!isJson) return 'network';
  if (status === 502 || status === 504) return 'network';
  if (status >= 500) return 'server';
  if (status >= 400) return 'client';
  return 'unknown';
}

async function doFetch(path, options) {
  if (USE_MOCK) {
    // 동적 import라서 목 모드가 아니면 프로덕션 빌드에 mockApi.js가 포함되지 않는다.
    const { mockFetch } = await import('./mockApi');
    return mockFetch(path, options);
  }

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), TIMEOUT_MS);
  try {
    return await fetch(`${BASE_URL}${path}`, {
      headers: { 'Content-Type': 'application/json' },
      ...options,
      signal: controller.signal,
    });
  } finally {
    clearTimeout(timer);
  }
}

async function request(path, options = {}) {
  let res;
  try {
    res = await doFetch(path, options);
  } catch (err) {
    // fetch 자체가 실패 = 응답을 하나도 못 받음 (서버 다운, CORS, 네트워크 끊김, 타임아웃)
    const timedOut = err?.name === 'AbortError';
    throw new ApiError(
      timedOut ? '서버 응답이 너무 늦어요.' : '서버에 연결할 수 없어요.',
      0,
      timedOut ? 'TIMEOUT' : 'NETWORK_ERROR',
      'network'
    );
  }

  const isJson = (res.headers.get('content-type') || '').includes('application/json');

  let body = null;
  if (isJson) {
    try {
      body = await res.json();
    } catch {
      // content-type만 JSON이고 바디가 깨진 경우
    }
  }

  // 200인데 JSON이 아님 = 프록시가 /api를 서버로 넘기지 못하고 SPA의 index.html을 돌려준 경우 등.
  // 그대로 두면 data가 null이 되어 화면이 "경기가 없어요"처럼 잘못 보이므로 에러로 처리한다.
  if (res.ok && !isJson && res.status !== 204) {
    throw new ApiError('서버에 연결할 수 없어요.', res.status, 'NOT_API_RESPONSE', 'network');
  }

  if (!res.ok) {
    const kind = classifyStatus(res.status, isJson);
    const message =
      body?.error?.message || body?.message || `요청 실패 (${res.status})`;
    const code = body?.error?.code ?? null;
    throw new ApiError(message, res.status, code, kind);
  }

  // success(data) 포맷이면 data만, 아니면 body 그대로
  return body && Object.prototype.hasOwnProperty.call(body, 'data') ? body.data : body;
}

// 화면 한 줄 안내용 문구 (투표 실패처럼 전체 화면을 바꾸지 않는 곳에서 사용).
// 전체 화면 에러는 components/ErrorState를 쓴다.
export function userMessage(err, fallback = '요청을 처리하지 못했어요.') {
  if (!(err instanceof ApiError)) return fallback;
  if (err.kind === 'network') return '서버에 연결할 수 없어요. 잠시 후 다시 시도해 주세요.';
  if (err.kind === 'server') return '서버에 일시적인 문제가 생겼어요. 잠시 후 다시 시도해 주세요.';
  return err.message || fallback;
}

// ── 익명 사용자 ID ──────────────────────────────
// 로그인 시스템이 없고 votes.user_id는 users 테이블(1~200000 seed됨)을
// FK로 참조하므로, 브라우저마다 그 범위 안의 id를 하나 발급해 재사용한다.
// 실제 로그인이 붙으면 이 함수만 로그인된 userId를 반환하도록 바꾸면 됨.
const USER_ID_KEY = 'kbo-pulse:userId';
const SEEDED_USER_ID_MAX = 200000;

export function getUserId() {
  let id = localStorage.getItem(USER_ID_KEY);
  if (!id) {
    id = String(1 + Math.floor(Math.random() * SEEDED_USER_ID_MAX));
    localStorage.setItem(USER_ID_KEY, id);
  }
  return id;
}

// ── 경기 상태 정규화 ────────────────────────────
// REDIS_ENABLED=false(DB 모드): snake_case (home_team, home_score ...)
// REDIS_ENABLED=true(시뮬레이션/Redis Hash): camelCase (homeTeam, homeScore ...)
// 두 모드를 오갈 수 있으므로 화면에서는 항상 이 정규화된 형태만 사용한다.
export function normalizeGame(raw) {
  if (!raw) return null;
  return {
    gameId: raw.game_id ?? raw.gameId,
    homeTeam: raw.home_team ?? raw.homeTeam,
    awayTeam: raw.away_team ?? raw.awayTeam,
    homeScore: Number(raw.home_score ?? raw.homeScore ?? 0),
    awayScore: Number(raw.away_score ?? raw.awayScore ?? 0),
    status: raw.status,
    inning: raw.inning ?? null,
  };
}

// ── /api/game ──────────────────────────────────
// GET /api/game/live — 진행 중인(status='live') 경기 목록.
// 참고: 시뮬레이션이 하나도 안 돌고 있으면 빈 배열이 정상 — 테스트하려면
// POST /api/game/:gameId/simulate 를 먼저 호출해서 경기를 진행시켜야 함.
export async function fetchLiveGames() {
  const rows = await request('/game/live');
  return (Array.isArray(rows) ? rows : []).map(normalizeGame);
}

// GET /api/game/day/:date — 그 날짜 경기 전체(scheduled/live/final/canceled)
// KBO는 하루 5경기(10구단)가 기본이라, 하루치를 한 화면에 보여줄 때 사용.
export async function fetchGamesByDate(date) {
  const rows = await request(`/game/day/${date}`);
  return (Array.isArray(rows) ? rows : []).map(normalizeGame);
}

// POST /api/game/day/:date/simulate — 그 날짜 경기 중 우천취소/이미 진행 중
// 제외하고 한꺼번에 라이브로 시작
export function triggerDaySimulate(date) {
  return request(`/game/day/${date}/simulate`, { method: 'POST' });
}

// GET /api/game/:gameId/status
// REDIS_ENABLED=true일 때는 해당 경기가 Redis game:live:* 해시에 있을 때만
// 값이 오고, 없으면 404(경기 진행 중 아님)로 떨어진다.
export async function fetchGameStatus(gameId) {
  const raw = await request(`/game/${gameId}/status`);
  return normalizeGame(raw);
}

// ── /api/vote ──────────────────────────────────
// POST /api/vote/:gameId/:playerId — 선수 MVP 투표. body에 userId 필수.
// 중복 투표(같은 user_id + game_id)는 서버가 409 + code: DUPLICATE_VOTE로 응답.
// 진행 중이 아닌 경기에 투표하면 400 + code: GAME_NOT_LIVE.
export function castVote(gameId, playerId) {
  return request(`/vote/${gameId}/${playerId}`, {
    method: 'POST',
    body: JSON.stringify({ userId: Number(getUserId()) }),
  });
}

// GET /api/vote/:gameId/ranking?limit=10
// DB/Redis 모드 둘 다 [{ player_id, name, team_short, vote_count }, ...] 형태로
// 이미 이름/팀까지 포함해서 내려주므로 별도 선수 조회가 필요 없다.
export function fetchVoteRanking(gameId, limit = 10) {
  return request(`/vote/${gameId}/ranking?limit=${limit}`);
}

// ── /api/stats ─────────────────────────────────
// GET /api/stats/players?team=LG&position=...
export function fetchPlayersByTeam(team) {
  const query = team ? `?team=${encodeURIComponent(team)}` : '';
  return request(`/stats/players${query}`);
}

// GET /api/stats/players/:id — 랭킹에 이름을 붙일 때 사용
export function fetchPlayerById(playerId) {
  return request(`/stats/players/${playerId}`);
}

// GET /api/stats/players/name/:name — 선수 이름으로 최근 경기 기록 검색
// 반환 형태: [{ name, game_date, hits, at_bats, rbi }, ...] (경기별 기록)
export function searchPlayerByName(name) {
  return request(`/stats/players/name/${encodeURIComponent(name)}`);
}

// GET /api/stats/ranking?category=&season=&limit=
// category: avg | home_runs | rbi | era | wins
export function fetchStatsRanking({ category = 'home_runs', season, limit = 10 } = {}) {
  const params = new URLSearchParams({ category, limit });
  if (season) params.set('season', season);
  return request(`/stats/ranking?${params.toString()}`);
}

export { ApiError };