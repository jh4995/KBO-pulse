-- ──────────────────────────────────────────────
-- E7a — 랭킹 읽기: Materialized View + 주기적 REFRESH (앱 RANKING_SOURCE=mv · perf/env/E7a.env)
--
-- 출처: .claude/db-tuning-plan.md §5 표 2 E7a · §12 "E7a/E7b 랭킹 경로 전환 방식" · "E7a REFRESH 주기", E7-CODE 이슈
-- 만드는 것: ranking_mv — votes 의 (game_id, player_id) 별 표 수(vote_count, COUNT(*) = bigint)
--            uidx_ranking_mv_game_player — REFRESH MATERIALIZED VIEW CONCURRENTLY 에 필요한 유니크 인덱스
-- 조회용 인덱스((game_id, vote_count DESC) 등)는 두지 않는다 (E7-CODE 게이트 1 D6 — MV 는 경기 · 선수 조합 수만큼의 작은 표).
-- 갱신: 앱(server/src/services/voteService.js createRankingRefresher)이 RANKING_REFRESH_MS 주기로
--       advisory lock 을 얻은 쪽만 REFRESH … CONCURRENTLY 한다. 이 파일은 REFRESH 하지 않는다 (생성 시점 값으로 채운다).
-- 적용: run_experiment 가 리셋 뒤 · postgres 재생성 전에 측정 DB 에 적용한다 (mixed 는 회차마다) — 빈 상태에서 항상 성공해야 한다.
--       server 테스트(server/test/helpers/rankingFixtures.js)가 같은 파일을 kbo_test 에 node-pg 한 번의 query 로 적용한다 —
--       psql 메타명령(\…)을 쓰지 않는다.
-- 힌트 · 설정 변경 · VACUUM · ANALYZE 없음.
-- ──────────────────────────────────────────────
BEGIN;

CREATE MATERIALIZED VIEW ranking_mv AS
SELECT game_id, player_id, COUNT(*) AS vote_count
FROM votes
GROUP BY game_id, player_id;

CREATE UNIQUE INDEX uidx_ranking_mv_game_player ON ranking_mv (game_id, player_id);

COMMIT;
