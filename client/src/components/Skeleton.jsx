// src/components/Skeleton.jsx
// 로딩 중 자리표시자. 텍스트 한 줄 대신 실제 레이아웃과 비슷한 회색 블록을 보여준다.
//
// 사용 예:
//   <Skeleton rows={6} />                 // 리스트형 (선수 목록, 랭킹)
//   <Skeleton variant="columns" rows={6} /> // 투표 2분할 화면
//   <Skeleton variant="cards" rows={4} />   // 경기 카드 목록

import './states.css';

function Bar({ width = '100%', height = 14 }) {
  return <span className="sk-bar" style={{ width, height }} />;
}

function Rows({ rows }) {
  return (
    <div className="sk-list">
      {Array.from({ length: rows }, (_, i) => (
        <div className="sk-row" key={i}>
          <Bar width={`${55 + ((i * 17) % 35)}%`} />
          <Bar width={56} height={28} />
        </div>
      ))}
    </div>
  );
}

export default function Skeleton({ variant = 'list', rows = 5, label = '불러오는 중' }) {
  return (
    <div className="sk" role="status" aria-busy="true" aria-label={label}>
      {variant === 'columns' && (
        <div className="sk-columns">
          <div>
            <Bar width="40%" height={18} />
            <Rows rows={rows} />
          </div>
          <div>
            <Bar width="40%" height={18} />
            <Rows rows={rows} />
          </div>
        </div>
      )}

      {variant === 'cards' && (
        <div className="sk-cards">
          {Array.from({ length: rows }, (_, i) => (
            <div className="sk-card" key={i}>
              <Bar width="60%" height={18} />
              <Bar width="35%" />
            </div>
          ))}
        </div>
      )}

      {variant === 'list' && <Rows rows={rows} />}
    </div>
  );
}
