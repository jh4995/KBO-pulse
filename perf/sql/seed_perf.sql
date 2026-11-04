-- ──────────────────────────────────────────────
-- PREP-3 — 결정적 시드 (템플릿 DB kbo_perf_template 의 데이터 정의)
--
-- 실행:  bash perf/scripts/build_template.sh 가 이 파일을 실행한다 (직접 실행하지 않는다).
--        build_template.sh 는 "-- @include <저장소 기준 경로>" 표지 줄을 그 파일 내용으로 펼친 뒤
--        psql 단일 세션(stdin, ON_ERROR_STOP=1)으로 흘린다. -1(단일 트랜잭션)은 쓰지 않는다 — 04 의 VACUUM 때문.
--        컨테이너에는 db/seed · perf/sql 이 마운트되지 않으므로 \i 대신 표지를 쓴다.
-- 대상:  1학기 스냅샷(kbo_s1_snapshot)을 복제한 새 DB — 비투표 테이블(teams · players · games · game_batters …)은 스냅샷 그대로.
--
-- 결과:  users 300,000 (user_id 1~300,000, username 'user_' || user_id)
--        votes 1,000,000 — 1557~1560 각 200,000 (db/seed/04_votes.sql 로직 그대로, setseed 고정)
--                          1561 200,000 (k6/vote_iter.js 의 의도 매핑, 난수 없음)
--        유저 200,001~300,000 은 투표 없음. 시퀀스는 votes 1,000,000 · users 300,000.
--
-- 결정성:
--   - SEED = 0.2025 (setseed 상수). 04 의 random() 은 이 값 뒤에 같은 세션에서만 호출된다.
--   - 04 는 users 를 ORDER BY 없이 읽는다 → TRUNCATE 직후 03 으로 넣은 users 의 물리 순서 = user_id 순에 기댄다.
--   - TimeZone = UTC 로 고정한다 — 04 의 "DATE + interval" 이 timestamptz 로 바뀔 때 서버 시간대에 따라 값이 달라지지 않게.
-- ──────────────────────────────────────────────

SET TimeZone = 'UTC';

-- ──────────────────────────────────────────────
-- 1. 1학기 투표 · 유저 비우기 (시퀀스도 1 부터)
--    users 를 참조하는 FK 는 votes 하나다 — CASCADE 를 쓰지 않아 다른 참조가 생기면 여기서 실패한다
-- ──────────────────────────────────────────────
TRUNCATE votes, users RESTART IDENTITY;

-- ──────────────────────────────────────────────
-- 2. 유저 1~200,000 — 1학기 시드 파일 그대로
-- ──────────────────────────────────────────────
-- @include db/seed/03_users.sql

-- ──────────────────────────────────────────────
-- 3. 1557~1560 — setseed 후 1학기 시드 파일 그대로 (유저 200,000명일 때 실행 → 경기당 200,000표)
-- ──────────────────────────────────────────────
SELECT setseed(0.2025);

-- @include db/seed/04_votes.sql

-- ──────────────────────────────────────────────
-- 4. 1561 — k6/vote_iter.js 의 의도 매핑 (정확히 200,000건)
--    유저 u: VU = (u-1)/500 + 1, ITER = (u-1) % 500, 선수 = PLAYER_IDS[(VU + ITER) % 22]
--    PLAYER_IDS 순서는 k6/vote_iter.js:10 그대로 (인덱스가 매핑에 쓰인다)
--    voted_at = 1561 game_date + (u-1) × 72ms — 4시간(04 와 같은 폭)에 고르게, 난수 · now() 없음
-- ──────────────────────────────────────────────
INSERT INTO votes (game_id, player_id, user_id, voted_at)
SELECT
    g.game_id,
    (ARRAY[29,199,216,238,244,252,261,324,361,384,395,443,451,495,533,683,705,712,713,756,798,806])
        [((((u - 1) / 500 + 1) + ((u - 1) % 500)) % 22) + 1],
    u,
    g.game_date + (u - 1) * interval '72 milliseconds'
FROM games g
CROSS JOIN generate_series(1, 200000) AS s(u)
WHERE g.game_id = 1561
ORDER BY u;

-- ──────────────────────────────────────────────
-- 5. 유저 200,001~300,000 — 투표 없는 유저 (username 규칙은 03 과 같다)
-- ──────────────────────────────────────────────
INSERT INTO users (username)
SELECT 'user_' || i
FROM generate_series(200001, 300000) AS s(i)
ORDER BY i;

-- ──────────────────────────────────────────────
-- 6. 최종 상태 기준 통계 · visibility map
-- ──────────────────────────────────────────────
VACUUM ANALYZE votes;
VACUUM ANALYZE users;
