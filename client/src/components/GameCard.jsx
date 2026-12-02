// src/components/GameCard.jsx
// TodayPage / ArchivePage에서 똑같이 쓰던 경기 카드 마크업을 하나로 합친 컴포넌트.
// onClick이 없으면 누를 수 없는 카드(경기 예정, 우천취소)로 그린다.

import { getTeamColor } from "../teamTheme";

const STATUS_LABEL = {
  scheduled: "경기 예정",
  live: "LIVE",
  final: "경기 종료",
  canceled: "우천취소",
};

export default function GameCard({ game, onClick, showInning = false }) {
  const isCanceled = game.status === "canceled";
  const isLive = game.status === "live";
  const showScore = isLive || game.status === "final";

  const statusText =
    showInning && isLive && game.inning
      ? `${game.inning}회 진행 중`
      : STATUS_LABEL[game.status] ?? game.status;

  const stripe = (
    <span
      className="game-card__stripe"
      style={{
        background: isCanceled
          ? "var(--panel-border)"
          : `linear-gradient(180deg, ${getTeamColor(
              game.awayTeam
            )} 50%, ${getTeamColor(game.homeTeam)} 50%)`,
      }}
    />
  );

  const body = (
    <span className="game-card__body">
      <span
        className="game-card__matchup"
        style={
          isCanceled
            ? { opacity: 0.55, textDecoration: "line-through" }
            : undefined
        }
      >
        {game.awayTeam}
        <span className="game-card__vs">vs</span>
        {game.homeTeam}
      </span>
      <span style={{ display: "flex", alignItems: "center", gap: 8 }}>
        {showScore && (
          <span className="game-card__meta">
            {game.awayScore} : {game.homeScore}
          </span>
        )}
        <span
          className={`game-card__status ${
            isCanceled ? "game-card__status--canceled" : ""
          }`}
        >
          {statusText}
        </span>
      </span>
    </span>
  );

  if (!onClick) {
    return (
      <div className="game-card game-card--disabled" aria-disabled="true">
        {stripe}
        {body}
      </div>
    );
  }

  return (
    <button type="button" className="game-card" onClick={onClick}>
      {stripe}
      {body}
    </button>
  );
}
