// src/pages/ArchivePage.jsx
// 지난 경기 기록 — 날짜를 직접 골라서 그날의 경기를 조회만 하는 화면.
// "오늘의 경기"(TodayPage)와 달리 여기선 시작 버튼이 없고, 클릭하면
// 상태와 무관하게 항상 랭킹(결과) 화면으로만 이동한다 — 투표는 오늘의
// 경기에서만 하는 것이므로 여기서는 열어주지 않는다.
//
// [5차] 상태 화면 적용, 경기 없는 날 이유 안내(비시즌 / 월요일), 우천취소 안내, 카드 컴포넌트 공통화

import { useEffect, useState } from "react";
import { useNavigate } from "react-router-dom";
import { fetchGamesByDate } from "../api/gameApi";
import { formatKoreanDate, isMonday, isOffSeason } from "../dateHelpers";
import GameCard from "../components/GameCard";
import Skeleton from "../components/Skeleton";
import ErrorState from "../components/ErrorState";
import EmptyState from "../components/EmptyState";
import "./kbo-pages.css";

export default function ArchivePage() {
  const navigate = useNavigate();
  const [date, setDate] = useState("");
  const [games, setGames] = useState(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState(null);
  const [reloadKey, setReloadKey] = useState(0);

  useEffect(() => {
    if (!date) return;
    let cancelled = false;

    async function load() {
      setLoading(true);
      setError(null);
      setGames(null);
      try {
        const data = await fetchGamesByDate(date);
        if (!cancelled) setGames(data);
      } catch (err) {
        if (!cancelled) setError(err);
      } finally {
        if (!cancelled) setLoading(false);
      }
    }

    load();
    return () => {
      cancelled = true;
    };
  }, [date, reloadKey]);

  const canceledCount = (games ?? []).filter(
    (g) => g.status === "canceled"
  ).length;
  const allCanceled =
    games && games.length > 0 && canceledCount === games.length;

  let body;
  if (!date) {
    body = <EmptyState compact title="날짜를 선택해 주세요" />;
  } else if (loading) {
    body = (
      <Skeleton variant="cards" rows={5} label="경기 목록을 불러오는 중" />
    );
  } else if (error) {
    body = (
      <ErrorState error={error} onRetry={() => setReloadKey((k) => k + 1)} />
    );
  } else if (games && games.length === 0) {
    let description = "경기 기록이 없는 날짜예요. 다른 날짜를 골라 보세요.";
    if (isOffSeason(date)) {
      description =
        "KBO 정규시즌(3~10월)이 아닌 날짜예요. 시즌 중 날짜를 골라 보세요.";
    } else if (isMonday(date)) {
      description = "월요일은 KBO 정기 휴식일이라 보통 경기가 없어요.";
    }
    body = (
      <EmptyState
        compact
        title={`${formatKoreanDate(date)}에는 경기가 없어요`}
        description={description}
      />
    );
  } else if (games) {
    body = (
      <>
        <div className="kbo-list">
          {games.map((game) => {
            const clickable = game.status === "live" || game.status === "final";
            return (
              <GameCard
                key={game.gameId}
                game={game}
                onClick={
                  clickable
                    ? () => navigate(`/games/${game.gameId}/ranking`)
                    : undefined
                }
              />
            );
          })}
        </div>
        {canceledCount > 0 && (
          <p
            style={{
              fontSize: 13,
              color: "var(--chalk-dim)",
              textAlign: "center",
              marginTop: 12,
            }}
          >
            {allCanceled
              ? "이날 경기는 모두 우천취소됐어요."
              : `우천취소 ${canceledCount}경기는 결과가 없어요.`}
          </p>
        )}
      </>
    );
  }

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

      {body}
    </div>
  );
}
