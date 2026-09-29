// src/Layout.jsx
// 모든 페이지가 공유하는 상단 헤더. 이게 없으면 화면 3개가 서로 안 이어진
// 낱개 페이지처럼 보이므로, 사이트 어디서든 이 헤더로 이동할 수 있게 한다.

import { NavLink, Outlet } from 'react-router-dom';
import './pages/kbo-pages.css';

const NAV_ITEMS = [
  { to: '/archive', label: '지난 경기 기록' },
  { to: '/stats', label: '선수 스탯' },
];

export default function Layout() {
  return (
    <div className="site-shell">
      <header className="site-header">
        <NavLink to="/" className="site-logo">
          KBO PULSE
        </NavLink>
        <nav className="site-nav">
          {NAV_ITEMS.map((item) => (
            <NavLink
              key={item.to}
              to={item.to}
              className={({ isActive }) => `site-nav__link ${isActive ? 'is-active' : ''}`}
            >
              {item.label}
            </NavLink>
          ))}
        </nav>
      </header>
      <main>
        <Outlet />
      </main>
    </div>
  );
}
