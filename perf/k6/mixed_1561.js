// ──────────────────────────────────────────────
// PREP-5 — 혼합 부하: 1561 투표(고정 도착률) + 랭킹 조회(고정 VU) + 반영 지연 측정 VU 1개
//
// 실행:  k6 run perf/k6/mixed_1561.js                 (기본 구성)
//        k6 run -e SMOKE=1 perf/k6/mixed_1561.js      (smoke 기본 구성)
//        보통은 perf/scripts/run_experiment.sh <ID> --test mixed 가 회차마다 실행한다.
// 환경변수 · 기본값: 미구현 (PREP-5 GREEN 에서 정한다 — .claude/tdd/current/plan.md 게이트 1 결정)
// ──────────────────────────────────────────────

export const options = {};

/**
 * 혼합 부하 본문 (스텁)
 */
export default function () {
  throw new Error("mixed_1561 미구현");
}
