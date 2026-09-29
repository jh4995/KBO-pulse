// src/pages/RankingPage.jsx
// GET /api/vote/:gameId/ranking?limit=10
// DB 모드(voteModel.getRankingByGame)와 Redis 모드(getRankingRedis) 둘 다
// [{ player_id, name, team_short, vote_count }, ...] 형태로 이름/팀까지
// 포함해서 내려주므로 별도 선수 조회가 필요 없다.
// 참고: REDIS_ENABLED=true(기본값)면 Redis Sorted Set 기준이라, votes
// 테이블에 직접 seed된 데이터(04_votes.sql)는 안 보인다 — DB 모드로 봐야
// seed 데이터가 반영된 랭킹을 확인할 수 있음.

import { useEffect, useState } from 'react';
import { useParams } from 'react-router-dom';
import { fetchVoteRanking } from '../api/gameApi';
import { getTeamColor } from '../teamTheme';
import './kbo-pages.css';

export default function RankingPage() {
  const { gameId } = useParams();

  const [ranking, setRanking] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);

  useEffect(() => {
    let cancelled = false;

    async function load() {
      setLoading(true);
      setError(null);
      try {
        const rows = await fetchVoteRanking(gameId, 10);
        if (!cancelled) setRanking(Array.isArray(rows) ? rows : []);
      } catch (err) {
        if (!cancelled) setError(err.message || '랭킹을 불러오지 못했습니다.');
      } finally {
        if (!cancelled) setLoading(false);
      }
    }

    load();
    // 투표 직후 반영 여부를 바로 볼 수 있도록 10초마다 갱신
    const timer = setInterval(load, 10000);
    return () => {
      cancelled = true;
      clearInterval(timer);
    };
  }, [gameId]);

  const maxVotes = ranking.reduce((max, row) => Math.max(max, row.vote_count ?? 0), 0);

  return (
    <div className="kbo-screen">
      <div className="kbo-header">
        <h1>MVP 투표 랭킹</h1>
        <p>실시간 득표 현황이에요.</p>
      </div>

      {loading && <div className="kbo-state">랭킹을 불러오는 중...</div>}
      {!loading && error && <div className="kbo-state kbo-state--error">{error}</div>}

      {!loading && !error && ranking.length === 0 && (
        <div className="kbo-state">아직 투표 결과가 없습니다.</div>
      )}

      {!loading && !error && ranking.length > 0 && (
        <div className="ranking-panel">
          {ranking.map((row, index) => {
            const votes = row.vote_count ?? 0;
            const pct = maxVotes > 0 ? Math.round((votes / maxVotes) * 100) : 0;
            const color = getTeamColor(row.team_short);
            return (
              <div className="ranking-row" key={row.player_id}>
                <div className="ranking-row__top">
                  <span>
                    <span className="ranking-row__rank">{index + 1}</span>
                    <span className="ranking-row__name">{row.name}</span>
                  </span>
                  <span className="ranking-row__votes">
                    {votes.toLocaleString('ko-KR')}표
                  </span>
                </div>
                <div className="ranking-row__bar-track">
                  <div
                    className="ranking-row__bar-fill"
                    style={{ width: `${pct}%`, background: color }}
                  />
                </div>
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}
