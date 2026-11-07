// src/api/mockApi.js
// VITE_USE_MOCK=true 일 때 gameApi.js가 fetch 대신 호출하는 가짜 서버.
// 실제 서버와 같은 포맷({ success, data } / { success:false, error:{code,message} })의
// Response 객체를 돌려주므로, gameApi.js의 에러 분류 로직을 그대로 거친다.
//
// 시나리오 전환: 아무 페이지 URL 뒤에 ?mock=<이름> 을 붙인다.
// 한 번 붙이면 sessionStorage에 저장돼서 화면을 이동해도 유지된다. ?mock=normal 로 원래대로.
//
//   normal         정상 동작 (같은 경기 두 번째 투표는 409)
//   vote-closed    화면은 뜨지만 투표하면 400 GAME_NOT_LIVE  (투표 중 경기 종료)
//   empty-ranking  투표 랭킹이 빈 배열                       (0표 랭킹)
//   empty-roster   선수 명단이 빈 배열                       (빈 명단)
//   down           모든 요청이 네트워크 실패                 (서버 다운)
//   server-error   모든 요청이 500 JSON 에러
//   duplicate      투표하면 항상 409 DUPLICATE_VOTE
//   slow           모든 응답 3초 지연 (스켈레톤 확인용)
//
// 팀 코드는 teamTheme.js의 키와 맞아야 팀 색이 나온다. 색이 안 나오면 TEAMS만 고치면 된다.

const SCENARIOS = [
    'normal',
    'vote-closed',
    'empty-ranking',
    'empty-roster',
    'down',
    'server-error',
    'duplicate',
    'slow',
  ];
  const SCENARIO_KEY = 'kbo-pulse:mock';
  
  export function getMockScenario() {
    try {
      const fromUrl = new URLSearchParams(window.location.search).get('mock');
      if (fromUrl && SCENARIOS.includes(fromUrl)) {
        sessionStorage.setItem(SCENARIO_KEY, fromUrl);
        return fromUrl;
      }
      return sessionStorage.getItem(SCENARIO_KEY) || 'normal';
    } catch {
      return 'normal';
    }
  }
  
  // ── 가짜 데이터 ────────────────────────────────
  const TEAMS = ['LG', 'KT', 'SSG', 'NC', 'KIA', 'SAMSUNG', 'LOTTE', 'DOOSAN', 'KIWOOM', 'HANWHA'];
  const POSITIONS = ['P', 'C', '1B', '2B', '3B', 'SS', 'LF', 'CF', 'RF', 'DH', 'P', 'P'];
  const FAMILY = ['김', '이', '박', '최', '정', '강', '조', '윤', '장', '임'];
  const GIVEN = ['민준', '서준', '도윤', '예준', '시우', '하준', '주원', '지호', '지후', '준우', '현우', '건우'];
  
  const PLAYERS = TEAMS.flatMap((team, t) =>
    POSITIONS.map((position, i) => ({
      player_id: (t + 1) * 100 + i + 1,
      name: FAMILY[(t + i) % FAMILY.length] + GIVEN[(t * 3 + i) % GIVEN.length],
      team_short: team,
      position,
    }))
  );
  
  // 경기 id = YYYYMMDD + 번호(1~5). 번호별 상태: 1·2 live, 3 scheduled, 4 final, 5 canceled
  const STATUS_BY_SLOT = ['live', 'live', 'scheduled', 'final', 'canceled'];
  
  function todayStr() {
    const d = new Date();
    const pad = (n) => String(n).padStart(2, '0');
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
  }
  
  function isOffSeason(dateStr) {
    const month = Number(dateStr.slice(5, 7));
    return month === 12 || month === 1 || month === 2; // 시즌 외 날짜 재현용
  }
  
  function buildGame(dateStr, slot) {
    const day = Number(dateStr.slice(8, 10)) || 1;
    const away = TEAMS[(slot * 2 + day) % TEAMS.length];
    const home = TEAMS[(slot * 2 + 1 + day) % TEAMS.length];
    const status = STATUS_BY_SLOT[slot];
    const played = status === 'live' || status === 'final';
    return {
      game_id: Number(dateStr.replace(/-/g, '') + String(slot + 1)),
      game_date: dateStr,
      away_team: away,
      home_team: home,
      status,
      away_score: played ? (slot * 3 + day) % 8 : 0,
      home_score: played ? (slot * 5 + day) % 7 : 0,
      inning: status === 'live' ? 3 + slot * 2 : null,
    };
  }
  
  function gamesOf(dateStr) {
    if (isOffSeason(dateStr)) return [];
    return STATUS_BY_SLOT.map((_, slot) => buildGame(dateStr, slot));
  }
  
  function findGame(gameId) {
    const id = String(gameId);
    if (/^\d{9}$/.test(id)) {
      const dateStr = `${id.slice(0, 4)}-${id.slice(4, 6)}-${id.slice(6, 8)}`;
      const slot = Number(id[8]) - 1;
      if (slot >= 0 && slot < STATUS_BY_SLOT.length) return buildGame(dateStr, slot);
    }
    // 모르는 id면 오늘 첫 번째(live) 경기로 대신 응답
    return { ...buildGame(todayStr(), 0), game_id: Number(id) || id };
  }
  
  // 브라우저 탭이 살아있는 동안만 유지되는 투표 저장소
  const voteCounts = new Map(); // gameId -> Map(playerId -> count)
  const votedGames = new Set(); // 이 브라우저가 투표한 gameId
  
  // ── 응답 헬퍼 ──────────────────────────────────
  function json(status, body) {
    return new Response(JSON.stringify(body), {
      status,
      headers: { 'Content-Type': 'application/json' },
    });
  }
  const ok = (data) => json(200, { success: true, data });
  const fail = (status, code, message) => json(status, { success: false, error: { code, message } });
  const delay = (ms) => new Promise((r) => setTimeout(r, ms));
  
  // ── 라우터 ─────────────────────────────────────
  export async function mockFetch(path, options = {}) {
    const scenario = getMockScenario();
    const method = (options.method || 'GET').toUpperCase();
  
    await delay(scenario === 'slow' ? 3000 : 400);
  
    if (scenario === 'down') {
      // 실제 fetch가 서버에 못 닿았을 때와 같은 예외
      throw new TypeError('Failed to fetch (mock: server down)');
    }
    if (scenario === 'server-error') {
      return fail(500, 'INTERNAL_ERROR', '서버 내부 오류 (mock)');
    }
  
    const url = new URL(path, 'http://mock.local');
    const p = url.pathname;
    const q = url.searchParams;
    let m;
  
    // /game
    if (method === 'GET' && p === '/game/live') {
      return ok(gamesOf(todayStr()).filter((g) => g.status === 'live'));
    }
    if (method === 'GET' && (m = p.match(/^\/game\/day\/([^/]+)$/))) {
      return ok(gamesOf(m[1]));
    }
    if (method === 'POST' && (m = p.match(/^\/game\/day\/([^/]+)\/simulate$/))) {
      return ok({ started: gamesOf(m[1]).filter((g) => g.status !== 'canceled').length });
    }
    if (method === 'GET' && (m = p.match(/^\/game\/([^/]+)\/status$/))) {
      return ok(findGame(m[1]));
    }
  
    // /vote
    if (method === 'GET' && (m = p.match(/^\/vote\/([^/]+)\/ranking$/))) {
      if (scenario === 'empty-ranking') return ok([]);
      const game = findGame(m[1]);
      const counts = voteCounts.get(String(m[1])) || new Map();
      const limit = Number(q.get('limit')) || 10;
      const rows = PLAYERS.filter((pl) => pl.team_short === game.home_team || pl.team_short === game.away_team)
        .map((pl) => ({
          player_id: pl.player_id,
          name: pl.name,
          team_short: pl.team_short,
          vote_count: ((pl.player_id * 37) % 50) + (counts.get(pl.player_id) || 0),
        }))
        .sort((a, b) => b.vote_count - a.vote_count)
        .slice(0, limit);
      return ok(rows);
    }
    if (method === 'POST' && (m = p.match(/^\/vote\/([^/]+)\/([^/]+)$/))) {
      const [, gameId, playerId] = m;
      if (scenario === 'vote-closed') {
        return fail(400, 'GAME_NOT_LIVE', '진행 중인 경기가 아니라 투표할 수 없습니다.');
      }
      if (scenario === 'duplicate' || votedGames.has(gameId)) {
        return fail(409, 'DUPLICATE_VOTE', '이미 이 경기에 투표했습니다.');
      }
      votedGames.add(gameId);
      const counts = voteCounts.get(gameId) || new Map();
      counts.set(Number(playerId), (counts.get(Number(playerId)) || 0) + 1);
      voteCounts.set(gameId, counts);
      return ok({ gameId: Number(gameId), playerId: Number(playerId) });
    }
  
    // /stats
    if (method === 'GET' && p === '/stats/players') {
      if (scenario === 'empty-roster') return ok([]);
      const team = q.get('team');
      const position = q.get('position');
      return ok(
        PLAYERS.filter((pl) => (!team || pl.team_short === team) && (!position || pl.position === position))
      );
    }
    if (method === 'GET' && (m = p.match(/^\/stats\/players\/name\/(.+)$/))) {
      const name = decodeURIComponent(m[1]);
      const hit = PLAYERS.find((pl) => pl.name.includes(name));
      if (!hit) return ok([]); // 검색 결과 없음 재현: 목록에 없는 이름으로 검색
      // 20건씩 끊어 그리기 확인용으로 120경기치 기록 생성 (실제 서버는 전 경기를 한 번에 줌)
      const records = Array.from({ length: 120 }, (_, i) => {
        const d = new Date();
        d.setDate(d.getDate() - i);
        const atBats = 3 + (i % 3);
        return {
          name: hit.name,
          game_date: d.toISOString().slice(0, 10),
          at_bats: atBats,
          hits: (i * 7 + hit.player_id) % (atBats + 1),
          rbi: (i * 3 + hit.player_id) % 4,
        };
      });
      return ok(records);
    }
    if (method === 'GET' && (m = p.match(/^\/stats\/players\/(\d+)$/))) {
      const pl = PLAYERS.find((x) => x.player_id === Number(m[1]));
      return pl ? ok(pl) : fail(404, 'PLAYER_NOT_FOUND', '선수를 찾을 수 없습니다.');
    }
    if (method === 'GET' && p === '/stats/ranking') {
      // StatsPage는 row[category] 값을 읽는다 (예: row.home_runs, row.avg)
      const category = q.get('category') || 'home_runs';
      const season = q.get('season');
      const limit = Number(q.get('limit')) || 10;
      if (season && Number(season) < 2020) return ok([]); // 기록 없는 시즌 재현: 2019 이하 입력
      const RANK_BASE = {
        home_runs: [40, -3],
        avg: [0.352, -0.011],
        rbi: [120, -7],
        era: [2.1, 0.19], // 낮을수록 1위
        wins: [18, -1],
      };
      const [start, step] = RANK_BASE[category] ?? RANK_BASE.home_runs;
      return ok(
        PLAYERS.filter((_, i) => i % 7 === 0)
          .slice(0, limit)
          .map((pl, i) => ({
            player_id: pl.player_id,
            name: pl.name,
            team_short: pl.team_short,
            season_year: Number(season) || new Date().getFullYear(),
            [category]: Number((start + step * i).toFixed(3)),
          }))
      );
    }
  
    return fail(404, 'NOT_FOUND', `mock에 없는 경로입니다: ${method} ${p}`);
  }