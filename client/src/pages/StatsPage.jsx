// src/pages/StatsPage.jsx
// GET /api/stats/players/name/:name — 선수 이름으로 최근 경기 기록 검색
// GET /api/stats/ranking?category=&season=&limit= — 부문별 랭킹
// 두 기능을 한 화면에서 탭처럼 전환한다.
//
// [5차] 750KB 응답 대응 (선수 검색)
//   검색 API가 선수의 전 경기 기록을 한 번에 내려줘서 응답이 1건당 약 750KB다.
//   전부 <tr>로 그리면 렌더링이 버벅이므로, 날짜 내림차순 정렬 후 최근 20경기만 그리고
//   "20경기 더 보기"로 늘린다. 전송량 자체는 프론트에서 줄일 수 없어서
//   서버에 limit 파라미터를 추가하는 건 팀 이관 사항으로 남긴다.
//
// [6차] 동률 순위: 기록이 같으면 같은 순위 + "공동" 표시 (rank.js)
// [5차] 상태 화면: Skeleton / ErrorState / EmptyState 적용
// [5차] 빠르게 검색어·부문을 바꿀 때 늦게 도착한 이전 응답이 새 결과를 덮어쓰지 않도록 요청 번호로 막는다.

import { useEffect, useRef, useState } from "react";
import {
  ApiError,
  fetchStatsRanking,
  searchPlayerByName,
} from "../api/gameApi";
import { getTeamColor } from "../teamTheme";
import Skeleton from "../components/Skeleton";
import ErrorState from "../components/ErrorState";
import EmptyState from "../components/EmptyState";
import { competitionRanks, isTied } from "../rank";
import "./kbo-pages.css";

const SEARCH_PAGE_SIZE = 20;

const RANKING_CATEGORIES = [
  { value: "home_runs", label: "홈런", digits: 0 },
  { value: "avg", label: "타율", digits: 3 },
  { value: "rbi", label: "타점", digits: 0 },
  { value: "era", label: "평균자책점", digits: 2, lowerIsBetter: true },
  { value: "wins", label: "다승", digits: 0 },
];

function sortByDateDesc(rows) {
  return [...rows].sort((a, b) =>
    String(b.game_date).localeCompare(String(a.game_date))
  );
}

function formatDate(value) {
  return value ? String(value).slice(0, 10) : "-";
}

// ── 선수 검색 ──────────────────────────────────
function SearchTab() {
  const [name, setName] = useState("");
  const [query, setQuery] = useState(""); // 실제로 검색한 이름 (입력 중인 값과 구분)
  const [rows, setRows] = useState(null); // null = 아직 검색 안 함
  const [visibleCount, setVisibleCount] = useState(SEARCH_PAGE_SIZE);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState(null);
  const requestRef = useRef(0);

  async function runSearch(q) {
    const requestId = ++requestRef.current;
    setQuery(q);
    setLoading(true);
    setError(null);
    setRows(null);
    setVisibleCount(SEARCH_PAGE_SIZE);

    const startedAt = performance.now();
    try {
      const data = await searchPlayerByName(q);
      if (requestId !== requestRef.current) return; // 더 최근 검색이 있음
      const sorted = sortByDateDesc(Array.isArray(data) ? data : []);
      setRows(sorted);
      if (import.meta.env.DEV) {
        console.info(
          `[stats] "${q}" ${sorted.length}건 수신 (${Math.round(
            performance.now() - startedAt
          )}ms), ` + `렌더링 ${Math.min(sorted.length, SEARCH_PAGE_SIZE)}건`
        );
      }
    } catch (err) {
      if (requestId !== requestRef.current) return;
      if (err instanceof ApiError && err.status === 404) setRows([]);
      else setError(err);
    } finally {
      if (requestId === requestRef.current) setLoading(false);
    }
  }

  function handleSubmit(e) {
    e.preventDefault();
    const q = name.trim();
    if (!q || loading) return;
    runSearch(q);
  }

  const visibleRows = rows ? rows.slice(0, visibleCount) : [];
  const remaining = rows ? rows.length - visibleRows.length : 0;

  return (
    <div>
      <form className="stats-search" onSubmit={handleSubmit}>
        <input
          type="text"
          value={name}
          onChange={(e) => setName(e.target.value)}
          placeholder="선수 이름 (예: 김하성)"
          className="stats-search__input"
        />
        <button
          type="submit"
          className="kbo-primary-btn"
          style={{ margin: 0, width: "auto" }}
          disabled={loading}
        >
          {loading ? "검색 중" : "검색"}
        </button>
      </form>

      {loading && <Skeleton rows={5} label="기록을 검색하는 중" />}

      {!loading && error && (
        <ErrorState error={error} onRetry={() => runSearch(query)} />
      )}

      {!loading && !error && rows && rows.length === 0 && (
        <EmptyState
          compact
          title={`"${query}" 선수의 기록을 찾을 수 없어요`}
          description="성과 이름을 모두 정확히 입력해 주세요. (예: 김하성)"
        />
      )}

      {!loading && !error && rows && rows.length > 0 && (
        <>
          <p
            className="stats-caption"
            style={{
              fontSize: 13,
              color: "var(--chalk-dim)",
              margin: "12px 0 8px",
            }}
          >
            {query} · 전체 {rows.length.toLocaleString("ko-KR")}경기 중 최근{" "}
            {visibleRows.length}경기
          </p>
          <div className="stats-table-wrap">
            <table className="stats-table">
              <thead>
                <tr>
                  <th>날짜</th>
                  <th>안타</th>
                  <th>타수</th>
                  <th>타점</th>
                </tr>
              </thead>
              <tbody>
                {visibleRows.map((row, i) => (
                  <tr key={`${row.game_date}-${i}`}>
                    <td>{formatDate(row.game_date)}</td>
                    <td>{row.hits ?? "-"}</td>
                    <td>{row.at_bats ?? "-"}</td>
                    <td>{row.rbi ?? "-"}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {remaining > 0 && (
            <div
              style={{
                display: "flex",
                justifyContent: "center",
                marginTop: 12,
              }}
            >
              <button
                type="button"
                className="state-btn"
                onClick={() => setVisibleCount((n) => n + SEARCH_PAGE_SIZE)}
              >
                {Math.min(remaining, SEARCH_PAGE_SIZE)}경기 더 보기
              </button>
            </div>
          )}
        </>
      )}
    </div>
  );
}

// ── 부문별 랭킹 ────────────────────────────────
function RankingTab() {
  const [category, setCategory] = useState("home_runs");
  const [seasonInput, setSeasonInput] = useState("");
  const [season, setSeason] = useState(""); // 조회 버튼을 눌렀을 때만 반영
  const [ranking, setRanking] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);
  const [reloadKey, setReloadKey] = useState(0);
  const requestRef = useRef(0);

  useEffect(() => {
    const requestId = ++requestRef.current;
    setLoading(true);
    setError(null);

    fetchStatsRanking({ category, season: season || undefined, limit: 10 })
      .then((data) => {
        if (requestId !== requestRef.current) return;
        setRanking(Array.isArray(data) ? data : []);
      })
      .catch((err) => {
        if (requestId !== requestRef.current) return;
        setError(err);
      })
      .finally(() => {
        if (requestId === requestRef.current) setLoading(false);
      });
  }, [category, season, reloadKey]);

  function handleSeasonSubmit(e) {
    e.preventDefault();
    setSeason(seasonInput.trim());
    setReloadKey((k) => k + 1); // 같은 연도로 다시 눌러도 재조회
  }

  const meta =
    RANKING_CATEGORIES.find((c) => c.value === category) ??
    RANKING_CATEGORIES[0];
  const values = ranking.map((row) => Number(row[category]) || 0);
  const maxValue = Math.max(0, ...values);
  const minPositive = Math.min(...values.filter((v) => v > 0));
  // [6차] 기록이 같으면 같은 순위 (예: 32, 32, 32 -> 8, 8, 8). 표시 자릿수 기준으로 비교한다.
  const ranks = competitionRanks(values.map((v) => v.toFixed(meta.digits)));

  // 평균자책점은 낮을수록 1위라서, 막대도 1위가 가장 길게 보이도록 반비례로 그린다.
  function barPercent(value) {
    if (value <= 0) return 0;
    if (meta.lowerIsBetter) return Math.round((minPositive / value) * 100);
    return maxValue > 0 ? Math.round((value / maxValue) * 100) : 0;
  }

  return (
    <div>
      <div className="stats-category-tabs">
        {RANKING_CATEGORIES.map((c) => (
          <button
            key={c.value}
            type="button"
            className={`stats-category-tab ${
              category === c.value ? "is-active" : ""
            }`}
            onClick={() => setCategory(c.value)}
          >
            {c.label}
          </button>
        ))}
      </div>

      <form
        className="stats-search"
        onSubmit={handleSeasonSubmit}
        style={{ marginTop: 12 }}
      >
        <input
          type="number"
          value={seasonInput}
          onChange={(e) => setSeasonInput(e.target.value)}
          placeholder="시즌 연도 (비우면 전체)"
          className="stats-search__input"
        />
        <button
          type="submit"
          className="kbo-primary-btn"
          style={{ margin: 0, width: "auto" }}
        >
          조회
        </button>
      </form>

      {loading && <Skeleton rows={6} label="랭킹을 불러오는 중" />}

      {!loading && error && (
        <ErrorState error={error} onRetry={() => setReloadKey((k) => k + 1)} />
      )}

      {!loading && !error && ranking.length === 0 && (
        <EmptyState
          compact
          title="해당 조건의 랭킹이 없어요"
          description={
            season
              ? `${season} 시즌 기록이 없어요. 다른 연도를 입력해 보세요.`
              : undefined
          }
        />
      )}

      {!loading && !error && ranking.length > 0 && (
        <div className="ranking-panel" style={{ marginTop: 16 }}>
          {ranking.map((row, index) => {
            const value = Number(row[category]) || 0;
            return (
              <div
                className="ranking-row"
                key={`${row.player_id}-${row.season_year ?? index}`}
              >
                <div className="ranking-row__top">
                  <span>
                    <span className="ranking-row__rank">{ranks[index]}</span>
                    {isTied(ranks, index) && (
                      <span className="ranking-row__tie">공동</span>
                    )}
                    <span className="ranking-row__name">{row.name}</span>
                    <span className="ranking-row__team">
                      {" "}
                      · {row.team_short}
                    </span>
                  </span>
                  <span className="ranking-row__votes">
                    {value.toFixed(meta.digits)}
                  </span>
                </div>
                <div className="ranking-row__bar-track">
                  <div
                    className="ranking-row__bar-fill"
                    style={{
                      width: `${barPercent(value)}%`,
                      background: getTeamColor(row.team_short),
                    }}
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

export default function StatsPage() {
  const [tab, setTab] = useState("ranking"); // 'ranking' | 'search'

  return (
    <div className="kbo-screen">
      <div className="kbo-header">
        <h1>선수 스탯</h1>
        <p>이름으로 최근 경기 기록을 찾거나, 부문별 랭킹을 확인하세요.</p>
      </div>

      <div
        className="stats-category-tabs"
        style={{ maxWidth: 480, margin: "0 auto 16px" }}
      >
        <button
          type="button"
          className={`stats-category-tab ${
            tab === "ranking" ? "is-active" : ""
          }`}
          onClick={() => setTab("ranking")}
        >
          부문별 랭킹
        </button>
        <button
          type="button"
          className={`stats-category-tab ${
            tab === "search" ? "is-active" : ""
          }`}
          onClick={() => setTab("search")}
        >
          선수 검색
        </button>
      </div>

      <div style={{ maxWidth: 480, margin: "0 auto" }}>
        {tab === "ranking" ? <RankingTab /> : <SearchTab />}
      </div>
    </div>
  );
}
