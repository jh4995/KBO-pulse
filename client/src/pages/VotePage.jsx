// src/pages/VotePage.jsx
// 선수 MVP 투표 화면. 경기 상태(GET /api/game/:gameId/status)에서 양 팀
// 코드를 얻은 뒤, 각 팀 선수 명단(GET /api/stats/players?team=)을 불러와
// 합쳐서 리스트로 보여준다. POST /api/vote/:gameId/:playerId 로 투표
// (userId는 gameApi.castVote가 자동으로 붙여줌).
//
// 주의: GET /api/stats/players는 statsService.getPlayers가 아직 구현되지
// 않아 지금은 500이 난다. 이 화면은 그 실패를 감지하면 선수 ID를 직접
// 입력해서 투표할 수 있는 임시 폴백으로 전환한다 — A 담당자가 getPlayers를
// 구현하면 폴백 없이 정상 목록이 뜬다.

import { useState } from 'react';
import { useEffect } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import { ApiError, castVote, fetchGameStatus, fetchPlayersByTeam } from '../api/gameApi';
import { getTeamColor } from '../teamTheme';
import './kbo-pages.css';

function votedKey(gameId) {
  return `kbo-pulse:voted:${gameId}`;
}

export default function VotePage() {
  const { gameId } = useParams();
  const navigate = useNavigate();

  const [game, setGame] = useState(null);
  const [homePlayers, setHomePlayers] = useState([]);
  const [awayPlayers, setAwayPlayers] = useState([]);
  const [rosterUnavailable, setRosterUnavailable] = useState(false);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState(null);

  const [manualPlayerId, setManualPlayerId] = useState('');
  const [votingId, setVotingId] = useState(null);
  const [votedPlayerId, setVotedPlayerId] = useState(
    () => localStorage.getItem(votedKey(gameId)) || null
  );
  const [voteError, setVoteError] = useState(null);
  const [alreadyVoted, setAlreadyVoted] = useState(false);

  useEffect(() => {
    let cancelled = false;

    async function load() {
      setLoading(true);
      setLoadError(null);
      try {
        const status = await fetchGameStatus(gameId);
        if (cancelled) return;
        setGame(status);

        try {
          const [home, away] = await Promise.all([
            fetchPlayersByTeam(status?.homeTeam),
            fetchPlayersByTeam(status?.awayTeam),
          ]);
          if (cancelled) return;
          setHomePlayers(Array.isArray(home) ? home : []);
          setAwayPlayers(Array.isArray(away) ? away : []);
        } catch {
          // GET /api/stats/players 500 (getPlayers 미구현) -> 수동 입력 폴백
          if (!cancelled) setRosterUnavailable(true);
        }
      } catch (err) {
        if (!cancelled) {
          setLoadError(
            err.message ||
              '경기 정보를 불러오지 못했습니다. (라이브 상태가 아니면 404일 수 있어요)'
          );
        }
      } finally {
        if (!cancelled) setLoading(false);
      }
    }

    load();
    return () => {
      cancelled = true;
    };
  }, [gameId]);

  const hasVoted = Boolean(votedPlayerId) || alreadyVoted;

  async function doVote(playerId) {
    if (votingId || hasVoted) return;
    setVotingId(playerId);
    setVoteError(null);
    try {
      await castVote(gameId, playerId);
      localStorage.setItem(votedKey(gameId), String(playerId));
      setVotedPlayerId(playerId);
    } catch (err) {
      if (err instanceof ApiError && err.status === 409) {
        setAlreadyVoted(true);
      } else {
        setVoteError(err.message || '투표 처리 중 문제가 발생했습니다.');
      }
    } finally {
      setVotingId(null);
    }
  }

  function handleManualVote(e) {
    e.preventDefault();
    const id = Number(manualPlayerId);
    if (!id) return;
    doVote(id);
  }

  const groups = [
    { label: game?.awayTeam ?? '원정팀', players: awayPlayers },
    { label: game?.homeTeam ?? '홈팀', players: homePlayers },
  ];

  if (loading) {
    return (
      <div className="kbo-screen">
        <div className="kbo-state">경기 정보를 불러오는 중...</div>
      </div>
    );
  }

  if (loadError) {
    return (
      <div className="kbo-screen">
        <div className="kbo-state kbo-state--error">{loadError}</div>
      </div>
    );
  }

  return (
    <div className="kbo-screen">
      <div className="kbo-header">
        <h1>
          {game?.awayTeam} vs {game?.homeTeam}
        </h1>
        <p>오늘의 MVP라고 생각하는 선수에게 투표하세요.</p>
      </div>

      {rosterUnavailable && !hasVoted && (
        <form className="vote-panel" style={{ maxWidth: 480, margin: '0 auto' }} onSubmit={handleManualVote}>
          <p style={{ color: 'var(--chalk-dim)', fontSize: 13, marginTop: 0 }}>
            선수 목록 API가 아직 준비되지 않아, player_id를 직접 입력해서
            투표를 테스트할 수 있어요.
          </p>
          <div style={{ display: 'flex', gap: 8 }}>
            <input
              type="number"
              value={manualPlayerId}
              onChange={(e) => setManualPlayerId(e.target.value)}
              placeholder="player_id"
              style={{
                flex: 1,
                padding: '10px 12px',
                background: 'transparent',
                border: '1px solid var(--panel-border)',
                color: 'var(--chalk)',
              }}
            />
            <button type="submit" className="vote-btn" disabled={Boolean(votingId)}>
              투표
            </button>
          </div>
        </form>
      )}

      {!rosterUnavailable && (
        <div className="vote-columns">
          {groups.map((group) => (
            <div className="vote-column" key={group.label}>
              <div className="player-group-label player-group-label--sticky">
                {group.label}
              </div>
              <div className="player-list">
                {group.players.length === 0 && (
                  <div className="kbo-state">선수 명단이 없습니다.</div>
                )}
                {group.players.map((player) => {
                  const playerId = player.player_id ?? player.id;
                  const isPicked = votedPlayerId === playerId;
                  return (
                    <div className="player-row" key={playerId}>
                      <span className="player-row__name">
                        <span
                          className="player-row__dot"
                          style={{ background: getTeamColor(group.label) }}
                        />
                        {player.name}
                        {player.position && (
                          <span className="player-row__position">{player.position}</span>
                        )}
                      </span>
                      <button
                        type="button"
                        className={`vote-btn ${isPicked ? 'vote-btn--picked' : ''}`}
                        disabled={hasVoted || votingId === playerId}
                        onClick={() => doVote(playerId)}
                      >
                        {isPicked ? '투표함' : '투표'}
                      </button>
                    </div>
                  );
                })}
              </div>
            </div>
          ))}
        </div>
      )}

      {votedPlayerId && (
        <p className="vote-feedback vote-feedback--ok">투표가 완료됐습니다.</p>
      )}
      {alreadyVoted && (
        <p className="vote-feedback vote-feedback--warn">
          이미 이 경기에 투표하셨습니다. 결과는 랭킹에서 확인하세요.
        </p>
      )}
      {voteError && <p className="vote-feedback vote-feedback--error">{voteError}</p>}

      {hasVoted && (
        <button
          type="button"
          className="kbo-primary-btn"
          onClick={() => navigate(`/games/${gameId}/ranking`)}
        >
          랭킹 보러 가기
        </button>
      )}
    </div>
  );
}
