// src/pages/TodayPage.jsx
// "오늘의 경기" = 오늘 날짜(월/일)를 2025년 → 2024년 순서로 매핑해서 그중
// 데이터가 있는 첫 날짜를 오늘로 취급한다. 라이브 경기가 하나도 없으면
// 딱 한 번 POST /api/game/day/:date/simulate를 호출해서 실시간처럼 보이게 만든다.
// (과거 기록 데이터는 기본이 final이라 scheduled만 보고 판단하면 안 됨)
//
// [5차] 변경
//   - 시연용 날짜 지정: ?date=YYYY-MM-DD 또는 VITE_DEMO_DATE (dateHelpers.js 참고)
//   - 날짜는 처음 한 번만 찾고, 이후 5초 폴링은 그 날짜만 다시 조회 (이전엔 매번 후보 날짜를 다시 탐색)
//   - 이전 요청이 끝나기 전에 다음 폴링이 겹치지 않게 막고, 백그라운드 탭에서는 요청하지 않음
//   - 경기 없는 날(비시즌)은 에러가 아니라 빈 상태로 안내
//   - 갱신 실패 시 기존 목록 유지, simulate 실패는 목록은 보여주고 한 줄 경고만
//   - 우천취소 경기 안내

import { useEffect, useState } from "react";
import { useNavigate } from "react-router-dom";
import {
  fetchGamesByDate,
  triggerDaySimulate,
  userMessage,
} from "../api/gameApi";
import {
  candidateTodayDates,
  formatKoreanDate,
  getDemoDate,
  isMonday,
  isOffSeason,
} from "../dateHelpers";
import GameCard from "../components/GameCard";
import Skeleton from "../components/Skeleton";
import ErrorState from "../components/ErrorState";
import EmptyState from "../components/EmptyState";
import "./kbo-pages.css";

const POLL_MS = 5000;
// "지난 경기 기록" 화면 경로. App.jsx의 라우트와 다르면 여기만 바꾸면 된다.
const ARCHIVE_PATH = "/archive";

export default function TodayPage() {
  const navigate = useNavigate();
  const [date, setDate] = useState(null);
  const [games, setGames] = useState(null); // null = 아직 한 번도 못 받음
  const [noGames, setNoGames] = useState(false);
  const [initialError, setInitialError] = useState(null);
  const [refreshError, setRefreshError] = useState(null);
  const [startError, setStartError] = useState(null);
  const [reloadKey, setReloadKey] = useState(0);

  const demoDate = getDemoDate();
  const candidates = candidateTodayDates();

  useEffect(() => {
    let cancelled = false;
    let inFlight = false;
    let resolvedDate = null;
    let hasData = false;
    let triedStart = false;
    let timer = null;

    setDate(null);
    setGames(null);
    setNoGames(false);
    setInitialError(null);
    setRefreshError(null);
    setStartError(null);

    async function findDate() {
      for (const d of candidateTodayDates()) {
        const rows = await fetchGamesByDate(d);
        if (rows.length > 0) return { d, rows };
      }
      return null;
    }

    async function tick() {
      if (inFlight) return;
      inFlight = true;
      try {
        if (!resolvedDate) {
          const found = await findDate();
          if (cancelled) return;
          hasData = true;
          if (!found) {
            setNoGames(true);
            setGames([]);
            clearInterval(timer); // 경기 없는 날은 계속 물어볼 필요가 없다
            return;
          }
          resolvedDate = found.d;
          setDate(found.d);
          setGames(found.rows);

          if (!triedStart && found.rows.every((g) => g.status !== "live")) {
            triedStart = true;
            try {
              await triggerDaySimulate(found.d);
              if (cancelled) return;
              setGames(await fetchGamesByDate(found.d));
            } catch (err) {
              if (!cancelled) setStartError(err);
            }
          }
        } else {
          const rows = await fetchGamesByDate(resolvedDate);
          if (cancelled) return;
          setGames(rows);
        }
        setInitialError(null);
        setRefreshError(null);
      } catch (err) {
        if (cancelled) return;
        if (hasData) setRefreshError(err);
        else setInitialError(err);
      } finally {
        inFlight = false;
      }
    }

    tick();
    timer = setInterval(() => {
      if (document.visibilityState === "visible") tick();
    }, POLL_MS);

    return () => {
      cancelled = true;
      clearInterval(timer);
    };
  }, [reloadKey]);

  const retry = () => setReloadKey((k) => k + 1);
  const canceledCount = (games ?? []).filter(
    (g) => g.status === "canceled"
  ).length;
  const allCanceled =
    games && games.length > 0 && canceledCount === games.length;
  const checkedDate = candidates[0];

  let body;
  if (initialError && games === null) {
    body = <ErrorState error={initialError} onRetry={retry} />;
  } else if (games === null) {
    body = (
      <Skeleton variant="cards" rows={5} label="오늘의 경기를 불러오는 중" />
    );
  } else if (noGames) {
    let description =
      "이 날짜에는 열린 경기가 없어요. 지난 경기 기록에서 다른 날짜를 확인해 보세요.";
    if (isOffSeason(checkedDate)) {
      description =
        "KBO 정규시즌(3~10월)이 아닌 기간이에요. 지난 경기 기록에서 시즌 중 날짜를 확인해 보세요.";
    } else if (isMonday(checkedDate)) {
      description =
        "월요일은 KBO 정기 휴식일이라 보통 경기가 없어요. 지난 경기 기록에서 다른 날짜를 확인해 보세요.";
    }
    body = (
      <EmptyState
        title="오늘은 경기가 없어요"
        description={description}
        action={{
          label: "지난 경기 기록 보기",
          onClick: () => navigate(ARCHIVE_PATH),
        }}
      />
    );
  } else {
    body = (
      <>
        <div className="kbo-list">
          {games.map((game) => {
            const isLive = game.status === "live";
            const isFinal = game.status === "final";
            const destination = isLive
              ? `/games/${game.gameId}/vote`
              : `/games/${game.gameId}/ranking`;
            return (
              <GameCard
                key={game.gameId}
                game={game}
                showInning
                onClick={
                  isLive || isFinal ? () => navigate(destination) : undefined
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
              ? "오늘 경기는 모두 우천취소됐어요. 취소된 경기는 투표와 결과 조회가 없어요."
              : `우천취소 ${canceledCount}경기는 투표와 결과 조회가 없어요.`}
          </p>
        )}
      </>
    );
  }

  return (
    <div className="kbo-screen">
      <div className="kbo-header">
        <h1>오늘의 경기</h1>
        {date && (
          <p>
            {formatKoreanDate(date)}
            {demoDate ? " · 시연용 날짜" : ""} · 5초마다 갱신
          </p>
        )}
      </div>

      {body}

      {startError && (
        <p className="vote-feedback vote-feedback--warn">
          경기를 실시간으로 시작하지 못했어요. ({userMessage(startError)})
        </p>
      )}
      {refreshError && games !== null && (
        <p className="vote-feedback vote-feedback--warn">
          {userMessage(refreshError, "경기 정보를 갱신하지 못했어요.")}{" "}
          마지막으로 받은 정보를 보여주고 있어요.
        </p>
      )}
    </div>
  );
}
