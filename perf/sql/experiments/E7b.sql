-- ──────────────────────────────────────────────
-- E7b — 랭킹 읽기: 집계 테이블 + 트리거 (앱 RANKING_SOURCE=agg · perf/env/E7b.env)
--
-- 출처: .claude/db-tuning-plan.md §5 표 2 E7b · §12 "E7a/E7b 랭킹 경로 전환 방식", E7-CODE 이슈
-- 만드는 것: ranking_agg (game_id, player_id) PK · vote_count bigint — votes 에서 초기 적재
--            ranking_agg_on_vote_insert() · trg_votes_ranking_agg — votes AFTER INSERT FOR EACH ROW 로 +1 upsert
--            (ON CONFLICT … DO UPDATE — 집계 행이 없는 선수에 첫 투표가 동시에 몰려도 유니크 위반 없이 합쳐진다)
-- 트리거 범위 = INSERT 만 (E7-CODE 게이트 1 D4): 앱은 votes 를 UPDATE · DELETE 하지 않는다 (server/src 에 UPDATE votes ·
--   DELETE FROM votes 0건). votes 를 지우는 곳은 측정 밖뿐이다 — 인수 검사 스크립트 뒤 리셋(템플릿에서 DB 재생성)과
--   템플릿 빌드의 TRUNCATE(이 DDL 적용 전). 리셋 뒤에는 이 파일을 다시 적용해 votes 에서 다시 적재한다.
-- FK 없음 (D5): 투표 쓰기 경로에 FK 검사 비용을 더하지 않는다 — votes 의 FK 가 (game_id, player_id) 유효성을 보장한다.
-- 한 트랜잭션: votes 를 SHARE ROW EXCLUSIVE 로 잠근 뒤(동시 INSERT 를 막는다) 생성 · 적재 · 트리거를 만든다 —
--   적재와 트리거 사이에 들어온 투표가 빠지거나 두 번 세어지지 않는다.
-- 적용: run_experiment 가 리셋 뒤 · postgres 재생성 전에 측정 DB 에 적용한다 (mixed 는 회차마다) — 빈 상태에서 항상 성공해야 한다.
--       server 테스트(server/test/helpers/rankingFixtures.js)가 같은 파일을 kbo_test 에 node-pg 한 번의 query 로 적용한다 —
--       psql 메타명령(\…)을 쓰지 않는다.
-- 힌트 · 설정 변경 · VACUUM · ANALYZE 없음.
-- ──────────────────────────────────────────────
BEGIN;

LOCK TABLE votes IN SHARE ROW EXCLUSIVE MODE;

CREATE TABLE ranking_agg (
    game_id     INTEGER NOT NULL,
    player_id   INTEGER NOT NULL,
    vote_count  BIGINT  NOT NULL,
    PRIMARY KEY (game_id, player_id)
);

INSERT INTO ranking_agg (game_id, player_id, vote_count)
SELECT game_id, player_id, COUNT(*)
FROM votes
GROUP BY game_id, player_id;

CREATE FUNCTION ranking_agg_on_vote_insert() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO ranking_agg (game_id, player_id, vote_count)
    VALUES (NEW.game_id, NEW.player_id, 1)
    ON CONFLICT (game_id, player_id)
    DO UPDATE SET vote_count = ranking_agg.vote_count + 1;
    RETURN NULL;
END;
$$;

CREATE TRIGGER trg_votes_ranking_agg
AFTER INSERT ON votes
FOR EACH ROW EXECUTE FUNCTION ranking_agg_on_vote_insert();

COMMIT;
