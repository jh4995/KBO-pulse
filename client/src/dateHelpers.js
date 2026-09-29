// src/dateHelpers.js
// 실제 "오늘"은 DB에 없으니(과거 기록 데이터라), 오늘의 월/일을 시드된
// 연도(2025 → 2024 순)에 매핑해서 "오늘의 경기"로 취급한다.
// KBO 시즌은 대략 3~10월이라, 그 기간을 벗어나면 후보가 다 비어있을 수 있다.

function pad2(n) {
  return String(n).padStart(2, '0');
}

export function candidateTodayDates(years = [2025, 2024]) {
  const now = new Date();
  const mm = pad2(now.getMonth() + 1);
  const dd = pad2(now.getDate());
  return years.map((y) => `${y}-${mm}-${dd}`);
}
