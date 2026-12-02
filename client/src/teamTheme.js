// src/teamTheme.js
// 팀 코드(team_short) -> 화면에 쓰는 대표 색상.
//
// [6차] 어두운 배경 대응
//   공식 팀 색 중 두산(네이비), KT(검정), 롯데(네이비), 키움(버건디)은 우리 배경(#0b1710)과
//   밝기가 거의 같아 랭킹 막대·팀 점·경기 카드 줄이 보이지 않았다.
//   그래서 화면용 색은 같은 색 계열을 유지한 채 밝게 조정해,
//   배경 대비 3:1 이상(WCAG 그래픽 요소 기준)이 되도록 맞췄다.
//   공식 색은 BRAND_COLORS에 그대로 남겨 둔다 (발표 자료 등 밝은 배경에서 쓸 때).
//
// 목 모드(mockApi.js)는 영문 팀 코드를 쓰므로 별칭도 함께 등록한다.

export const BRAND_COLORS = {
  두산: '#131230',
  LG: '#C30452',
  KT: '#000000',
  SSG: '#CE0E2D',
  NC: '#1D467F',
  키움: '#570514',
  삼성: '#074CA1',
  롯데: '#041E42',
  한화: '#FF6600',
  KIA: '#EA0029',
};

// 어두운 배경 위에서 쓰는 색 (배경 대비 3:1 이상)
export const TEAM_COLORS = {
  두산: '#6662C4', // 네이비 -> 밝은 남보라
  LG: '#D2155C',
  KT: '#9A9A9A', // 검정 -> 회색 (무채색 팀색 유지)
  SSG: '#CE0E2D',
  NC: '#5C7DB0',
  키움: '#A3475A', // 버건디 -> 밝은 버건디
  삼성: '#2F78D6',
  롯데: '#6F829E', // 네이비 -> 슬레이트 블루 (삼성 파랑과 구분)
  한화: '#FF6600',
  KIA: '#EA0029',
};

const ALIASES = {
  DOOSAN: '두산',
  KIWOOM: '키움',
  SAMSUNG: '삼성',
  LOTTE: '롯데',
  HANWHA: '한화',
};

const FALLBACK = '#7A7F7C';

export function getTeamColor(teamCode) {
  const key = ALIASES[teamCode] ?? teamCode;
  return TEAM_COLORS[key] || FALLBACK;
}