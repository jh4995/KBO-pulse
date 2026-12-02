// src/components/EmptyState.jsx
// 요청은 성공했지만 보여줄 데이터가 없는 상태 (에러와 구분).
// 예: 0표 랭킹, 빈 선수 명단, 검색 결과 없음, 시즌 외 날짜.
//
// 사용 예:
//   <EmptyState title="아직 투표가 없어요" description="첫 번째 투표의 주인공이 되어 보세요."
//     action={{ label: '투표하러 가기', onClick: () => navigate(...) }} />

import './states.css';

export default function EmptyState({ icon = '○', title, description, action, compact = false }) {
  return (
    <div className={`state-box state-box--empty ${compact ? 'state-box--compact' : ''}`}>
      <div className="state-box__icon" aria-hidden="true">
        {icon}
      </div>
      <p className="state-box__title">{title}</p>
      {description && <p className="state-box__desc">{description}</p>}
      {action && (
        <div className="state-box__actions">
          <button type="button" className="state-btn state-btn--primary" onClick={action.onClick}>
            {action.label}
          </button>
        </div>
      )}
    </div>
  );
}
