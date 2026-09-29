// src/pages/TodayPage.jsx
// "오늘의 경기" = 오늘 날짜(월/일)를 2025년 → 2024년 순서로 매핑해서 그중
// 데이터가 있는 첫 날짜를 오늘로 취급한다. 아직 하나도 시작 안 된 상태면
// (status='scheduled') 자동으로 POST /api/game/day/:date/simulate를 한 번
// 호출해서 진짜로 실시간처럼 보이게 만든다. 이미 끝난(final) 상태면 그날
// 경기는 이미 끝난 걸로 보여준다 (매 방문마다 다시 재생하지 않음).

import { useEffect, useRef, useState } from "react";
import { useNavigate } from "react-router-dom";
import { fetchGamesByDate, triggerDaySimulate } from "../api/gameApi";
import { getTeamColor } from "../teamTheme";
import { candidateTodayDates } from "../dateHelpers";
import "./kbo-pages.css";

const STATUS_LABEL = {
  scheduled: "경기 예정",
  live: "LIVE",
  final: "경기 종료",
  canceled: "우천취소",
};

export default function TodayPage() {
  const navigate = useNavigate();
  const [resolvedDate, setResolvedDate] = useState(null);
  const [games, setGames] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);
  const triedStartRef = useRef(false);
  const pollRef = useRef(null);

  async function resolveAndLoad() {
    setError(null);
    try {
      const candidates = candidateTodayDates();
      let found = null;
      let data = [];

      for (const d of candidates) {
        const rows = await fetchGamesByDate(d);
        if (rows.length > 0) {
          found = d;
          data = rows;
          break;
        }
      }

      if (!found) {
        setResolvedDate(null);
        setGames([]);
        setError(
          '오늘 날짜에 해당하는 경기 기록이 없습니다 (비시즌 기간일 수 있어요). "지난 경기 기록"에서 다른 날짜를 확인해보세요.'
        );
        return;
      }

      setResolvedDate(found);
      setGames(data);

      // 라이브 중인 경기가 하나도 없으면(이미 final이든 아직 scheduled든)
      // 딱 한 번 자동으로 시작시켜서 "오늘의 경기"가 실시간으로 보이게 한다.
      // 과거 기록 데이터는 기본이 final이라 scheduled만 보고 판단하면 안 됨.
      const noneLiveYet = data.every((g) => g.status !== "live");
      if (noneLiveYet && !triedStartRef.current) {
        triedStartRef.current = true;
        await triggerDaySimulate(found);
        const refreshed = await fetchGamesByDate(found);
        setGames(refreshed);
      }
    } catch (err) {
      setError(err.message || "경기 정보를 불러오지 못했습니다.");
    } finally {
      setLoading(false);
    }
  }

  useEffect(() => {
    resolveAndLoad();
    pollRef.current = setInterval(resolveAndLoad, 5000);
    return () => clearInterval(pollRef.current);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  return (
    <div className="kbo-screen">
      <div className="kbo-header">
        <h1>오늘의 경기</h1>
      </div>

      {loading && <div className="kbo-state">불러오는 중...</div>}
      {!loading && error && (
        <div className="kbo-state kbo-state--error">{error}</div>
      )}

      {!loading && !error && games.length > 0 && (
        <div className="kbo-list">
          {games.map((game) => {
            const isCanceled = game.status === "canceled";
            const isLive = game.status === "live";
            const isFinal = game.status === "final";
            const showScore = isLive || isFinal;
            const clickable = isLive || isFinal;

            const card = (
              <span className="game-card__body">
                <span className="game-card__matchup">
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
                    {isLive && game.inning
                      ? `${game.inning}회 진행 중`
                      : STATUS_LABEL[game.status] ?? game.status}
                  </span>
                </span>
              </span>
            );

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

            if (!clickable) {
              return (
                <div
                  className="game-card game-card--disabled"
                  key={game.gameId}
                >
                  {stripe}
                  {card}
                </div>
              );
            }

            const destination = isLive
              ? `/games/${game.gameId}/vote`
              : `/games/${game.gameId}/ranking`;

            return (
              <button
                key={game.gameId}
                type="button"
                className="game-card"
                onClick={() => navigate(destination)}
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
