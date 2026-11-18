-- ──────────────────────────────────────────────
-- E7-CODE — RANKING_SOURCE=agg (E7b) 랭킹 SQL 의 EXPLAIN (ANALYZE, BUFFERS)
--
-- 실행:  docker compose exec -T postgres psql -X -q -v ON_ERROR_STOP=1 -U kbo_user -d kbo_db < perf/sql/explain_ranking_agg.sql
--        run_experiment.sh 가 앱 RANKING_SOURCE 가 agg 일 때 본 측정 3회 뒤 실행해 explain.txt 로 남긴다 (live 는 explain_ranking.sql).
--        ranking_agg 는 perf/sql/experiments/E7b.sql 이 만든다.
--
-- PREPARE 본문은 server/src/models/voteModel.js getRankingFromAgg 의 SQL 과 같아야 한다 (perf/checks/e7code_static.sh #49).
-- 매개변수 타입은 적지 않는다 — 앱(node-pg)처럼 서버가 문맥으로 추론한다. 인자는 측정 URL 과 같은 (1561, 5).
-- ──────────────────────────────────────────────

PREPARE ranking_from_agg AS
SELECT
       p.player_id,
       p.name,
       p.team_short,
       a.vote_count
     FROM ranking_agg a
     JOIN players p ON a.player_id = p.player_id
     WHERE a.game_id = $1
     ORDER BY vote_count DESC
     LIMIT $2;

EXPLAIN (ANALYZE, BUFFERS) EXECUTE ranking_from_agg(1561, 5);

DEALLOCATE ranking_from_agg;
