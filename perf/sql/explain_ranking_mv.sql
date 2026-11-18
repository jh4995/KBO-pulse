-- ──────────────────────────────────────────────
-- E7-CODE — RANKING_SOURCE=mv (E7a) 랭킹 SQL 의 EXPLAIN (ANALYZE, BUFFERS)
--
-- 실행:  docker compose exec -T postgres psql -X -q -v ON_ERROR_STOP=1 -U kbo_user -d kbo_db < perf/sql/explain_ranking_mv.sql
--        run_experiment.sh 가 앱 RANKING_SOURCE 가 mv 일 때 본 측정 3회 뒤 실행해 explain.txt 로 남긴다 (live 는 explain_ranking.sql).
--        ranking_mv 는 perf/sql/experiments/E7a.sql 이 만든다.
--
-- PREPARE 본문은 server/src/models/voteModel.js getRankingFromMv 의 SQL 과 같아야 한다 (perf/checks/e7code_static.sh #49).
-- 매개변수 타입은 적지 않는다 — 앱(node-pg)처럼 서버가 문맥으로 추론한다. 인자는 측정 URL 과 같은 (1561, 5).
-- ──────────────────────────────────────────────

PREPARE ranking_from_mv AS
SELECT
       p.player_id,
       p.name,
       p.team_short,
       m.vote_count
     FROM ranking_mv m
     JOIN players p ON m.player_id = p.player_id
     WHERE m.game_id = $1
     ORDER BY vote_count DESC
     LIMIT $2;

EXPLAIN (ANALYZE, BUFFERS) EXECUTE ranking_from_mv(1561, 5);

DEALLOCATE ranking_from_mv;
