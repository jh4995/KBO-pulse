// src/pages/RankingPage.jsx
// GET /api/vote/:gameId/ranking?limit=10
// DB 모드(voteModel.getRankingByGame)와 Redis 모드(getRankingRedis) 둘 다
// [{ player_id, name, team_short, vote_count }, ...] 형태로 이름/팀까지
// 포함해서 내려주므로 별도 선수 조회가 필요 없다.
// 참고: REDIS_ENABLED=true(기본값)면 Redis Sorted Set 기준이라, votes
// 테이블에 직접 seed된 데이터(04_votes.sql)는 안 보인다 — DB 모드로 봐야
// seed 데이터가 반영된 랭킹을 확인할 수 있음.
//
// [4차] 상태별 화면
//   최초 로딩            -> Skeleton
//   최초 로드 실패        -> ErrorState + 다시 시도 (폴링이 계속 돌아서 서버가 살아나면 자동 복구)
//   0표                  -> EmptyState + 투표하러 가기
//   갱신(폴링) 중 실패    -> 기존 랭킹은 그대로 두고 한 줄 안내만 표시
//
// [6차] 동률 순위: 득표수가 같으면 같은 순위 + "공동" 표시 (rank.js)
//
// 폴링 개선
//   - 10초마다 갱신할 때 화면 전체를 로딩으로 바꾸지 않는다 (이전엔 10초마다 목록이 깜빡였음)
//   - 탭이 백그라운드에 있으면 요청하지 않는다 (불필요한 서버 부하 방지)

import { useEffect, useRef, useState } from "react";
import { useNavigate, useParams } from "react-router-dom";
import { fetchVoteRanking, userMessage } from "../api/gameApi";
import { getTeamColor } from "../teamTheme";
import Skeleton from "../components/Skeleton";
import ErrorState from "../components/ErrorState";
import EmptyState from "../components/EmptyState";
import { competitionRanks, isTied } from "../rank";
import "./kbo-pages.css";

const POLL_MS = 10000;

// PostgreSQL COUNT(bigint)와 Redis ZSCORE는 숫자를 문자열로 줄 수 있어서 숫자로 맞춘다.
function normalizeRows(rows) {
  return (Array.isArray(rows) ? rows : []).map((row) => ({
    ...row,
    vote_count: Number(row.vote_count ?? 0) || 0,
  }));
}

function formatTime(date) {
  return date.toLocaleTimeString("ko-KR", {
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
  });
}

export default function RankingPage() {
  const { gameId } = useParams();
  const navigate = useNavigate();

  const [ranking, setRanking] = useState(null); // null = 아직 한 번도 못 받음
  const [error, setError] = useState(null); // 최초 로드 실패
  const [refreshError, setRefreshError] = useState(null); // 갱신 실패 (기존 데이터는 유지)
  const [updatedAt, setUpdatedAt] = useState(null);
  const [reloadKey, setReloadKey] = useState(0);
  const hasDataRef = useRef(false);

  useEffect(() => {
    let cancelled = false;
    hasDataRef.current = false;
    setRanking(null);
    setError(null);
    setRefreshError(null);

    async function load() {
      try {
        const rows = await fetchVoteRanking(gameId, 10);
        if (cancelled) return;
        hasDataRef.current = true;
        setRanking(normalizeRows(rows));
        setError(null);
        setRefreshError(null);
        setUpdatedAt(new Date());
      } catch (err) {
        if (cancelled) return;
        if (hasDataRef.current) setRefreshError(err);
        else setError(err);
      }
    }

    load();
    const timer = setInterval(() => {
      if (document.visibilityState === "visible") load();
    }, POLL_MS);

    return () => {
      cancelled = true;
      clearInterval(timer);
    };
  }, [gameId, reloadKey]);

  const retry = () => setReloadKey((k) => k + 1);
  const goVote = () => navigate(`/games/${gameId}/vote`);

  const loading = ranking === null && !error;
  const totalVotes = (ranking ?? []).reduce(
    (sum, row) => sum + row.vote_count,
    0
  );
  const isEmpty = ranking !== null && totalVotes === 0;
  const maxVotes = (ranking ?? []).reduce(
    (max, row) => Math.max(max, row.vote_count),
    0
  );
  // [6차] 득표수가 같으면 같은 순위 (예: 48, 48, 46 -> 1, 1, 3)
  const ranks = competitionRanks((ranking ?? []).map((row) => row.vote_count));

  let body;
  if (loading) {
    body = <Skeleton rows={6} label="랭킹을 불러오는 중" />;
  } else if (ranking === null && error) {
    body = <ErrorState error={error} onRetry={retry} />;
  } else if (isEmpty) {
    body = (
      <EmptyState
        title="아직 투표가 없어요"
        description="첫 번째 투표의 주인공이 되어 보세요."
        action={{ label: "투표하러 가기", onClick: goVote }}
      />
    );
  } else {
    body = (
      <div className="ranking-panel">
        {ranking.map((row, index) => {
          const votes = row.vote_count;
          const pct = maxVotes > 0 ? Math.round((votes / maxVotes) * 100) : 0;
          const color = getTeamColor(row.team_short);
          return (
            <div className="ranking-row" key={row.player_id}>
              <div className="ranking-row__top">
                <span>
                  <span className="ranking-row__rank">{ranks[index]}</span>
                  {isTied(ranks, index) && (
                    <span className="ranking-row__tie">공동</span>
                  )}
                  <span className="ranking-row__name">{row.name}</span>
                </span>
                <span className="ranking-row__votes">
                  {votes.toLocaleString("ko-KR")}표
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
    );
  }

  return (
    <div className="kbo-screen">
      <div className="kbo-header">
        <h1>MVP 투표 랭킹</h1>
        <p>
          실시간 득표 현황이에요.
          {updatedAt && ` (마지막 갱신 ${formatTime(updatedAt)})`}
        </p>
      </div>

      {body}

      {refreshError && ranking !== null && (
        <p className="vote-feedback vote-feedback--warn">
          {userMessage(refreshError, "랭킹을 갱신하지 못했어요.")} 마지막으로
          받은 결과를 보여주고 있어요.
        </p>
      )}
    </div>
  );
}
