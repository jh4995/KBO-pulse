// src/pages/VotePage.jsx
// 선수 MVP 투표 화면. 경기 상태(GET /api/game/:gameId/status)에서 양 팀
// 코드를 얻은 뒤, 각 팀 선수 명단(GET /api/stats/players?team=)을 불러와
// 합쳐서 리스트로 보여준다. POST /api/vote/:gameId/:playerId 로 투표
// (userId는 gameApi.castVote가 자동으로 붙여줌).
//
// [4차] 상태별 화면
//   로딩         -> Skeleton (2분할 모양)
//   경기 로드 실패 -> ErrorState (404면 "진행 중인 경기가 아니에요")
//   명단 로드 실패 -> ErrorState + 다시 시도 (이전의 player_id 직접 입력 폴백은 제거)
//   명단 0명      -> EmptyState
//   투표 400 GAME_NOT_LIVE -> "투표가 마감됐어요" + 랭킹 이동
//   투표 409      -> "이미 투표하셨습니다"

import { useEffect, useState } from "react";
import { useNavigate, useParams } from "react-router-dom";
import {
  ApiError,
  castVote,
  fetchGameStatus,
  fetchPlayersByTeam,
  userMessage,
} from "../api/gameApi";
import { getTeamColor } from "../teamTheme";
import Skeleton from "../components/Skeleton";
import ErrorState from "../components/ErrorState";
import EmptyState from "../components/EmptyState";
import "./kbo-pages.css";

// 경기 목록 화면 경로. 라우트가 다르면 여기만 바꾸면 된다.
const GAME_LIST_PATH = "/games";

function votedKey(gameId) {
  return `kbo-pulse:voted:${gameId}`;
}

export default function VotePage() {
  const { gameId } = useParams();
  const navigate = useNavigate();
  const [reloadKey, setReloadKey] = useState(0);

  const [game, setGame] = useState(null);
  const [homePlayers, setHomePlayers] = useState([]);
  const [awayPlayers, setAwayPlayers] = useState([]);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState(null);
  const [rosterError, setRosterError] = useState(null);

  const [votingId, setVotingId] = useState(null);
  const [votedPlayerId, setVotedPlayerId] = useState(
    () => localStorage.getItem(votedKey(gameId)) || null
  );
  const [voteError, setVoteError] = useState(null);
  const [alreadyVoted, setAlreadyVoted] = useState(false);
  const [voteClosed, setVoteClosed] = useState(null); // GAME_NOT_LIVE ApiError
  const [mobileSide, setMobileSide] = useState(0); // 모바일에서 보여줄 팀 (0: 원정, 1: 홈)

  useEffect(() => {
    let cancelled = false;

    async function load() {
      setLoading(true);
      setLoadError(null);
      setRosterError(null);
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
        } catch (err) {
          if (!cancelled) setRosterError(err);
        }
      } catch (err) {
        if (!cancelled) setLoadError(err);
      } finally {
        if (!cancelled) setLoading(false);
      }
    }

    load();
    return () => {
      cancelled = true;
    };
  }, [gameId, reloadKey]);

  const retry = () => setReloadKey((k) => k + 1);
  const goRanking = () => navigate(`/games/${gameId}/ranking`);
  const goGameList = () => navigate(GAME_LIST_PATH);

  const hasVoted = Boolean(votedPlayerId) || alreadyVoted;

  async function doVote(playerId) {
    if (votingId || hasVoted || voteClosed) return;
    setVotingId(playerId);
    setVoteError(null);
    try {
      await castVote(gameId, playerId);
      localStorage.setItem(votedKey(gameId), String(playerId));
      setVotedPlayerId(String(playerId));
    } catch (err) {
      if (err instanceof ApiError && err.status === 409) {
        setAlreadyVoted(true);
      } else if (err instanceof ApiError && err.code === "GAME_NOT_LIVE") {
        setVoteClosed(err);
      } else {
        setVoteError(err);
      }
    } finally {
      setVotingId(null);
    }
  }

  // ── 로딩 ──
  if (loading) {
    return (
      <div className="kbo-screen">
        <Skeleton variant="columns" rows={6} label="경기 정보를 불러오는 중" />
      </div>
    );
  }

  // ── 경기 정보 로드 실패 ──
  if (loadError) {
    const notLive = loadError.status === 404;
    return (
      <div className="kbo-screen">
        <ErrorState
          error={loadError}
          title={notLive ? "진행 중인 경기가 아니에요" : undefined}
          description={
            notLive
              ? "경기가 시작 전이거나 이미 끝났어요. 다른 경기를 선택해 주세요."
              : undefined
          }
          onRetry={retry}
          action={{ label: "경기 목록으로", onClick: goGameList }}
        />
      </div>
    );
  }

  const groups = [
    { label: game?.awayTeam ?? "원정팀", players: awayPlayers },
    { label: game?.homeTeam ?? "홈팀", players: homePlayers },
  ];
  const rosterEmpty =
    !rosterError && homePlayers.length === 0 && awayPlayers.length === 0;

  let body;
  if (voteClosed) {
    body = (
      <ErrorState
        error={voteClosed}
        title="투표가 마감됐어요"
        description="경기가 끝나서 더 이상 투표할 수 없어요. 최종 결과는 랭킹에서 확인해 주세요."
        action={{ label: "랭킹 보러 가기", onClick: goRanking }}
      />
    );
  } else if (rosterError) {
    body = (
      <ErrorState
        error={rosterError}
        title={
          rosterError.kind === "client"
            ? "선수 명단을 불러올 수 없어요"
            : undefined
        }
        onRetry={retry}
      />
    );
  } else if (rosterEmpty) {
    body = (
      <EmptyState
        title="선수 명단이 없어요"
        description="이 경기의 출전 선수 정보가 아직 등록되지 않았어요."
        action={{ label: "경기 목록으로", onClick: goGameList }}
      />
    );
  } else {
    body = (
      <>
        {/* 모바일 전용 팀 전환 탭 (PC에서는 CSS로 숨김, 2분할 그대로) */}
        <div className="vote-team-tabs" role="tablist">
          {groups.map((group, i) => (
            <button
              key={group.label}
              type="button"
              role="tab"
              aria-selected={mobileSide === i}
              className={`vote-team-tab ${mobileSide === i ? "is-active" : ""}`}
              onClick={() => setMobileSide(i)}
            >
              <span
                className="player-row__dot"
                style={{ background: getTeamColor(group.label) }}
              />
              {group.label}
              <span className="vote-team-tab__count">
                {group.players.length}명
              </span>
            </button>
          ))}
        </div>
        <div className="vote-columns">
          {groups.map((group, i) => (
            <div
              className={`vote-column ${mobileSide === i ? "is-active" : ""}`}
              key={group.label}
            >
              <div className="player-group-label player-group-label--sticky">
                {group.label}
              </div>
              <div className="player-list">
                {group.players.length === 0 && (
                  <EmptyState compact title="선수 명단이 없어요" />
                )}
                {group.players.map((player) => {
                  const playerId = player.player_id ?? player.id;
                  // localStorage 값은 문자열이라 문자열끼리 비교 (새로고침 후에도 선택 표시 유지)
                  const isPicked =
                    votedPlayerId != null &&
                    String(votedPlayerId) === String(playerId);
                  return (
                    <div className="player-row" key={playerId}>
                      <span className="player-row__name">
                        <span
                          className="player-row__dot"
                          style={{ background: getTeamColor(group.label) }}
                        />
                        {player.name}
                        {player.position && (
                          <span className="player-row__position">
                            {player.position}
                          </span>
                        )}
                      </span>
                      <button
                        type="button"
                        className={`vote-btn ${
                          isPicked ? "vote-btn--picked" : ""
                        }`}
                        disabled={hasVoted || Boolean(votingId)}
                        onClick={() => doVote(playerId)}
                      >
                        {votingId === playerId
                          ? "..."
                          : isPicked
                          ? "투표함"
                          : "투표"}
                      </button>
                    </div>
                  );
                })}
              </div>
            </div>
          ))}
        </div>
      </>
    );
  }

  const showFooter =
    Boolean(votedPlayerId) || alreadyVoted || Boolean(voteError);

  return (
    <div className="kbo-screen">
      <div className="kbo-header">
        <h1>
          {game?.awayTeam} vs {game?.homeTeam}
        </h1>
        <p>오늘의 MVP라고 생각하는 선수에게 투표하세요.</p>
      </div>

      {body}

      {/* 모바일에서는 화면 아래에 고정되어, 명단을 내리지 않아도 결과와 랭킹 버튼이 보인다 */}
      {showFooter && !voteClosed && (
        <div className="vote-footer">
          {votedPlayerId && !alreadyVoted && (
            <p className="vote-feedback vote-feedback--ok">
              투표가 완료됐습니다.
            </p>
          )}
          {alreadyVoted && (
            <p className="vote-feedback vote-feedback--warn">
              이미 이 경기에 투표하셨습니다. 결과는 랭킹에서 확인하세요.
            </p>
          )}
          {voteError && (
            <p className="vote-feedback vote-feedback--error">
              {userMessage(voteError, "투표 처리 중 문제가 발생했어요.")}
            </p>
          )}
          {hasVoted && (
            <button
              type="button"
              className="kbo-primary-btn"
              onClick={goRanking}
            >
              랭킹 보러 가기
            </button>
          )}
        </div>
      )}
    </div>
  );
}
