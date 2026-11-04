-- ──────────────────────────────────────────────
-- PREP-4 — 측정 대상 랭킹 SQL 의 EXPLAIN (ANALYZE, BUFFERS)
--
-- 실행:  docker compose exec -T postgres psql -X -q -v ON_ERROR_STOP=1 -U kbo_user -d kbo_db < perf/sql/explain_ranking.sql
--        run_experiment.sh 가 본 측정 3회 뒤 실행해 explain.txt 로 남긴다.
--
-- PREPARE 본문은 server/src/models/voteModel.js getRankingByGame 의 SQL 과 같아야 한다 (perf/checks/prep4_static.sh S9).
-- 매개변수 타입은 적지 않는다 — 앱(node-pg)처럼 서버가 문맥으로 추론한다. 인자는 측정 URL 과 같은 (1561, 5).
-- ──────────────────────────────────────────────

PREPARE ranking_by_game AS
SELECT
       p.player_id,
       p.name,
       p.team_short,
       COUNT(*) AS vote_count
     FROM votes v
     JOIN players p ON v.player_id = p.player_id
     WHERE v.game_id = $1
     GROUP BY p.player_id, p.name, p.team_short
     ORDER BY vote_count DESC
     LIMIT $2;

EXPLAIN (ANALYZE, BUFFERS) EXECUTE ranking_by_game(1561, 5);

DEALLOCATE ranking_by_game;
