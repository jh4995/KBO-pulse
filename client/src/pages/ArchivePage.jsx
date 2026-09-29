// src/pages/ArchivePage.jsx
// 지난 경기 기록 — 날짜를 직접 골라서 그날의 경기를 조회만 하는 화면.
// "오늘의 경기"(TodayPage)와 달리 여기선 시작 버튼이 없고, 클릭하면
// 상태와 무관하게 항상 랭킹(결과) 화면으로만 이동한다 — 투표는 오늘의
// 경기에서만 하는 것이므로 여기서는 열어주지 않는다.

import { useEffect, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { fetchGamesByDate } from '../api/gameApi';
import { getTeamColor } from '../teamTheme';
import './kbo-pages.css';

const STATUS_LABEL = {
  scheduled: '경기 예정',
  live: 'LIVE',
  final: '경기 종료',
  canceled: '우천취소',
};

export default function ArchivePage() {
  const navigate = useNavigate();
  const [date, setDate] = useState('');
  const [games, setGames] = useState([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState(null);

  useEffect(() => {
    if (!date) return;
    let cancelled = false;

    async function load() {
      setLoading(true);
      setError(null);
      try {
        const data = await fetchGamesByDate(date);
        if (!cancelled) setGames(data);
      } catch (err) {
        if (!cancelled) setError(err.message || '경기 목록을 불러오지 못했습니다.');
      } finally {
        if (!cancelled) setLoading(false);
      }
    }

    load();
    return () => {
      cancelled = true;
    };
  }, [date]);

  return (
    <div className="kbo-screen">
      <div className="kbo-header">
        <h1>지난 경기 기록</h1>
        <p>날짜를 고르면 그날 열린 경기 결과를 볼 수 있어요.</p>
      </div>

      <div className="date-picker-bar">
        <input
          type="date"
          value={date}
          onChange={(e) => setDate(e.target.value)}
          className="stats-search__input"
        />
      </div>

      {!date && <div className="kbo-state">먼저 날짜를 선택하세요.</div>}
      {date && loading && <div className="kbo-state">경기 목록을 불러오는 중...</div>}
      {date && !loading && error && <div className="kbo-state kbo-state--error">{error}</div>}
      {date && !loading && !error && games.length === 0 && (
        <div className="kbo-state">해당 날짜에 경기 기록이 없습니다.</div>
      )}

      {date && !loading && !error && games.length > 0 && (
        <div className="kbo-list">
          {games.map((game) => {
            const isCanceled = game.status === 'canceled';
            const showScore = game.status === 'live' || game.status === 'final';
            const clickable = showScore; // live든 final이든 결과만 보여줌

            const card = (
              <span className="game-card__body">
                <span className="game-card__matchup">
                  {game.awayTeam}
                  <span className="game-card__vs">vs</span>
                  {game.homeTeam}
                </span>
                <span style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                  {showScore && (
                    <span className="game-card__meta">
                      {game.awayScore} : {game.homeScore}
                    </span>
                  )}
                  <span
                    className={`game-card__status ${isCanceled ? 'game-card__status--canceled' : ''}`}
                  >
                    {STATUS_LABEL[game.status] ?? game.status}
                  </span>
                </span>
              </span>
            );

            const stripe = (
              <span
                className="game-card__stripe"
                style={{
                  background: isCanceled
                    ? 'var(--panel-border)'
                    : `linear-gradient(180deg, ${getTeamColor(game.awayTeam)} 50%, ${getTeamColor(
                        game.homeTeam
                      )} 50%)`,
                }}
              />
            );

            if (!clickable) {
              return (
                <div className="game-card game-card--disabled" key={game.gameId}>
                  {stripe}
                  {card}
                </div>
              );
            }

            return (
              <button
                key={game.gameId}
                type="button"
                className="game-card"
                onClick={() => navigate(`/games/${game.gameId}/ranking`)}
              >
                {stripe}
                {card}
              </button>
            );
          })}
        </div>
      )}
    </div>
  );
}
