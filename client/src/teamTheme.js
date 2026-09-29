// src/teamTheme.js
// 팀 코드(team_short로 추정) -> 대표 색상. 실제 DB의 team_short 값과
// 다르면 키만 맞춰주면 됨 (예: 'LG' vs 'lg' vs 'LG트윈스').
export const TEAM_COLORS = {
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

export function getTeamColor(teamCode) {
  return TEAM_COLORS[teamCode] || '#3A3A3A';
}
