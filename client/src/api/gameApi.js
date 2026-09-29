// src/api/gameApi.js
// server/routes/{game,vote,stats}.js 를 기준으로 작성.
// 응답 포맷: utils/response.js의 success(data) -> { success: true, data }
//           errorHandler.js -> 실패 시 { success: false, error: { code, message } }
// 이 파일에서는 .data만 꺼내서 화면에 넘긴다.

const BASE_URL = import.meta.env?.VITE_API_BASE_URL || '/api';

class ApiError extends Error {
  constructor(message, status, code) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

async function request(path, options = {}) {
  const res = await fetch(`${BASE_URL}${path}`, {
    headers: { 'Content-Type': 'application/json' },
    ...options,
  });

  let body = null;
  try {
    body = await res.json();
  } catch {
    // 바디 없음 (204 등)
  }

  if (!res.ok) {
    const message = body?.error?.message || body?.message || `요청 실패 (${res.status})`;
    const code = body?.error?.code;
    throw new ApiError(message, res.status, code);
  }

  // success(data) 포맷이면 data만, 아니면 body 그대로
  return body && Object.prototype.hasOwnProperty.call(body, 'data') ? body.data : body;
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
