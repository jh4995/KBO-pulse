-- ──────────────────────────────────────────────
-- PREP-4 — pg_stat_statements 덤프 (kbo_db 의 쿼리만)
--
-- 실행:  docker compose exec -T postgres psql -X -q --csv -v ON_ERROR_STOP=1 -U kbo_user -d kbo_db < perf/sql/snapshot_stats.sql
--        run_experiment.sh 가 회차마다 (pg_stat_statements_reset → k6 → 이 덤프) 실행해 run<n>/pgss.csv 로 남긴다.
-- 출력:  CSV (첫 줄 헤더), total_exec_time 내림차순.
--
-- pg_stat_statements 는 클러스터 전체를 기록한다 (확장은 kbo_db 에만 있다 — db/init/01_init.sql).
-- 리셋마다 kbo_db 의 oid 가 바뀌므로 dbid 는 current_database() 로 고른다 — 다른 DB(postgres 의 wait_event 샘플러 등) 쿼리는 빠진다.
-- 열 이름은 PG16 기준이다 (blk_read_time · blk_write_time — PG17 에서 shared_blk_*_time 으로 바뀐다).
-- ──────────────────────────────────────────────

SELECT
  s.queryid,
  s.toplevel,
  s.calls,
  s.total_exec_time,
  s.mean_exec_time,
  s.min_exec_time,
  s.max_exec_time,
  s.stddev_exec_time,
  s.rows,
  s.shared_blks_hit,
  s.shared_blks_read,
  s.shared_blks_dirtied,
  s.shared_blks_written,
  s.temp_blks_read,
  s.temp_blks_written,
  s.blk_read_time,
  s.blk_write_time,
  s.plans,
  s.total_plan_time,
  s.query
FROM pg_stat_statements s
WHERE s.dbid = (SELECT oid FROM pg_database WHERE datname = current_database())
ORDER BY s.total_exec_time DESC;
