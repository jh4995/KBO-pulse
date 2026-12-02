// src/dateHelpers.js
// 실제 "오늘"은 DB에 없으니(과거 기록 데이터라), 오늘의 월/일을 시드된
// 연도(2025 → 2024 순)에 매핑해서 "오늘의 경기"로 취급한다.
// KBO 시즌은 대략 3~10월이라, 그 기간을 벗어나면 후보가 다 비어있을 수 있다.
//
// [5차] 시연용 날짜 지정 — 우선순위: URL ?date= > VITE_DEMO_DATE > 오늘 월/일 매핑
//   ?date=2025-05-15  : 이 날짜를 "오늘"로 사용 (탭을 닫기 전까지 유지)
//   ?date=today       : 지정 해제, 다시 오늘 날짜 기준으로
//   VITE_DEMO_DATE    : .env에 고정해 두면 시연 PC에서 항상 그 날짜로 시작
// 11월 이후처럼 비시즌에 시연해도 "오늘의 경기"가 비지 않게 하려는 용도.

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const DEMO_DATE_KEY = 'kbo-pulse:demoDate';

function pad2(n) {
  return String(n).padStart(2, '0');
}

export function getDemoDate() {
  try {
    const fromUrl = new URLSearchParams(window.location.search).get('date');
    if (fromUrl === 'today') {
      sessionStorage.removeItem(DEMO_DATE_KEY);
    } else if (fromUrl && DATE_RE.test(fromUrl)) {
      sessionStorage.setItem(DEMO_DATE_KEY, fromUrl);
      return fromUrl;
    }
    const saved = sessionStorage.getItem(DEMO_DATE_KEY);
    if (saved) return saved;
  } catch {
    // sessionStorage를 못 쓰는 환경이면 env 값만 본다
  }
  const fromEnv = import.meta.env?.VITE_DEMO_DATE;
  return fromEnv && DATE_RE.test(fromEnv) ? fromEnv : null;
}

export function candidateTodayDates(years = [2025, 2024]) {
  const demo = getDemoDate();
  if (demo) return [demo];

  const now = new Date();
  const mm = pad2(now.getMonth() + 1);
  const dd = pad2(now.getDate());
  return years.map((y) => `${y}-${mm}-${dd}`);
}

// KBO 정규시즌(3~10월)이 아닌 달인지. 포스트시즌이 11월 초까지 갈 수 있지만,
// "경기가 없을 때 왜 없는지" 안내하는 용도로만 쓴다.
export function isOffSeason(dateStr) {
  const month = Number(String(dateStr).slice(5, 7));
  return month === 11 || month === 12 || month === 1 || month === 2;
}

// 월요일은 KBO 정기 휴식일 (우천 순연 경기 등 예외는 있음)
export function isMonday(dateStr) {
  const [y, m, d] = String(dateStr).split('-').map(Number);
  return new Date(y, m - 1, d).getDay() === 1;
}

export function formatKoreanDate(dateStr) {
  const [y, m, d] = String(dateStr).split('-').map(Number);
  const day = ['일', '월', '화', '수', '목', '금', '토'][new Date(y, m - 1, d).getDay()];
  return `${y}년 ${m}월 ${d}일 (${day})`;
}