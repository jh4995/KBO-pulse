// src/pages/StatsPage.jsx
// GET /api/stats/players/name/:name — 선수 이름으로 최근 경기 기록 검색
// GET /api/stats/ranking?category=&season=&limit= — 부문별 랭킹
// 두 기능을 한 화면에서 탭처럼 전환한다.

import { useEffect, useState } from 'react';
import { ApiError, fetchStatsRanking, searchPlayerByName } from '../api/gameApi';
import { getTeamColor } from '../teamTheme';
import './kbo-pages.css';

const RANKING_CATEGORIES = [
  { value: 'home_runs', label: '홈런' },
  { value: 'avg', label: '타율' },
  { value: 'rbi', label: '타점' },
  { value: 'era', label: '평균자책점' },
  { value: 'wins', label: '다승' },
];

function SearchTab() {
  const [name, setName] = useState('');
  const [rows, setRows] = useState(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState(null);

  async function handleSearch(e) {
    e.preventDefault();
    if (!name.trim()) return;
    setLoading(true);
    setError(null);
    setRows(null);
    try {
      const data = await searchPlayerByName(name.trim());
      setRows(Array.isArray(data) ? data : []);
    } catch (err) {
      if (err instanceof ApiError && err.status === 404) {
        setRows([]);
      } else {
        setError(err.message || '검색 중 문제가 발생했습니다.');
      }
    } finally {
      setLoading(false);
    }
  }

  return (
    <div>
      <form className="stats-search" onSubmit={handleSearch}>
        <input
          type="text"
          value={name}
          onChange={(e) => setName(e.target.value)}
          placeholder="선수 이름 (예: 김하성)"
          className="stats-search__input"
        />
        <button type="submit" className="kbo-primary-btn" style={{ margin: 0, width: 'auto' }}>
          검색
        </button>
      </form>

      {loading && <div className="kbo-state">검색 중...</div>}
      {error && <div className="kbo-state kbo-state--error">{error}</div>}

      {rows && rows.length === 0 && (
        <div className="kbo-state">"{name}" 선수의 기록을 찾을 수 없습니다.</div>
      )}

      {rows && rows.length > 0 && (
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
              {rows.map((row, i) => (
                <tr key={i}>
                  <td>{row.game_date}</td>
                  <td>{row.hits}</td>
                  <td>{row.at_bats}</td>
                  <td>{row.rbi}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
}

function RankingTab() {
  const [category, setCategory] = useState('home_runs');
  const [season, setSeason] = useState('');
  const [ranking, setRanking] = useState([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(null);

  async function load(nextCategory = category, nextSeason = season) {
    setLoading(true);
    setError(null);
    try {
      const data = await fetchStatsRanking({
        category: nextCategory,
        season: nextSeason || undefined,
        limit: 10,
      });
      setRanking(Array.isArray(data) ? data : []);
    } catch (err) {
      setError(err.message || '랭킹을 불러오지 못했습니다.');
    } finally {
      setLoading(false);
    }
  }

  // 최초 로드
  useEffect(() => {
    load('home_runs', '');
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  function handleCategoryChange(value) {
    setCategory(value);
    load(value, season);
  }

  function handleSeasonSubmit(e) {
    e.preventDefault();
    load(category, season);
  }

  const valueKey = category;
  const maxValue = ranking.reduce((max, row) => Math.max(max, Number(row[valueKey]) || 0), 0);

  return (
    <div>
      <div className="stats-category-tabs">
        {RANKING_CATEGORIES.map((c) => (
          <button
            key={c.value}
            type="button"
            className={`stats-category-tab ${category === c.value ? 'is-active' : ''}`}
            onClick={() => handleCategoryChange(c.value)}
          >
            {c.label}
          </button>
        ))}
      </div>

      <form className="stats-search" onSubmit={handleSeasonSubmit} style={{ marginTop: 12 }}>
        <input
          type="number"
          value={season}
          onChange={(e) => setSeason(e.target.value)}
          placeholder="시즌 연도 (예: 2024, 비우면 전체)"
          className="stats-search__input"
        />
        <button type="submit" className="kbo-primary-btn" style={{ margin: 0, width: 'auto' }}>
          조회
        </button>
      </form>

      {loading && <div className="kbo-state">랭킹을 불러오는 중...</div>}
      {!loading && error && <div className="kbo-state kbo-state--error">{error}</div>}
      {!loading && !error && ranking.length === 0 && (
        <div className="kbo-state">해당 조건의 랭킹이 없습니다.</div>
      )}

      {!loading && !error && ranking.length > 0 && (
        <div className="ranking-panel" style={{ marginTop: 16 }}>
          {ranking.map((row, index) => {
            const value = Number(row[valueKey]) || 0;
            const pct = maxValue > 0 ? Math.round((value / maxValue) * 100) : 0;
            return (
              <div className="ranking-row" key={`${row.player_id}-${row.season_year}`}>
                <div className="ranking-row__top">
                  <span>
                    <span className="ranking-row__rank">{index + 1}</span>
                    <span className="ranking-row__name">{row.name}</span>
                    <span className="ranking-row__team"> · {row.team_short}</span>
                  </span>
                  <span className="ranking-row__votes">{value}</span>
                </div>
                <div className="ranking-row__bar-track">
                  <div
                    className="ranking-row__bar-fill"
                    style={{ width: `${pct}%`, background: getTeamColor(row.team_short) }}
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
  const [tab, setTab] = useState('ranking'); // 'ranking' | 'search'

  return (
    <div className="kbo-screen">
      <div className="kbo-header">
        <h1>선수 스탯</h1>
        <p>이름으로 최근 경기 기록을 찾거나, 부문별 랭킹을 확인하세요.</p>
      </div>

      <div className="stats-category-tabs" style={{ maxWidth: 480, margin: '0 auto 16px' }}>
        <button
          type="button"
          className={`stats-category-tab ${tab === 'ranking' ? 'is-active' : ''}`}
          onClick={() => setTab('ranking')}
        >
          부문별 랭킹
        </button>
        <button
          type="button"
          className={`stats-category-tab ${tab === 'search' ? 'is-active' : ''}`}
          onClick={() => setTab('search')}
        >
          선수 검색
        </button>
      </div>

      <div style={{ maxWidth: 480, margin: '0 auto' }}>
        {tab === 'ranking' ? <RankingTab /> : <SearchTab />}
      </div>
    </div>
  );
}
