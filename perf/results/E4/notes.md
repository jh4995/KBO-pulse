# E4 결과 — 인덱스: votes (game_id, player_id) 커버링 인덱스 추가 (read + mixed)

판정에 쓴 결과 폴더:
- read: `perf/results/E4/20261118T032258Z/` (한 번에 유효 — 무효 실행 없음)
- mixed: `perf/results/E4/20261118T033155Z/` (한 번에 유효 — 무효 실행 없음)
- 기준 (E0): read `perf/results/E0/20261118T013340Z/` · mixed `perf/results/E0/20261118T011708Z/`
- smoke (판정에 쓰지 않음): read `perf/results/_smoke/E4/20261118T031353Z/` · mixed `perf/results/_smoke/E4/20261118T031738Z/`

실행: 커밋 `cd4d06c`, `git.dirty = false` (둘 다), 카드 sha256 `4c645b4f…106f` (= 커밋 `385e85b` 의 card.md), 적용물 `sql/experiments/E4.sql` sha256 `5c93af47…bf07`,
k6 v2.3.0, `REDIS_ENABLED=false`. E0 와 간격: read 약 1시간 50분(E0 01:33Z, E4 03:22Z), mixed 약 2시간 15분(E0 01:17Z, E4 03:31Z).

## 결과 표

편차 = (최대 − 최소) / 중앙값. 변화 = (E4 중앙값 − E0 중앙값) / E0 중앙값. 칸 출처는 각 폴더의 `run<n>/` 파일.

### read — `20261118T032258Z` (400 VU closed · 2분 × 3 · 워밍업 30초)

| 지표 | run1 | run2 | run3 | 중앙값 | 편차 | E0 중앙값 [범위] | 변화 | 범위 겹침 | 출처 |
|---|---|---|---|---|---|---|---|---|---|
| R1 랭킹 RPS (`http_reqs.rate`) | 70.36 | 68.67 | 70.56 | **70.36** | **2.68%** | 58.79 [58.64, 59.05] | **+19.67%** | 안 겹침 | `k6_summary.json` |
| R2 랭킹 평균 ms | 5,477.1 | 5,607.6 | 5,460.7 | **5,477.1** | **2.68%** | 6,519.5 [6,500.5, 6,535.7] | **−15.99%** | 안 겹침 | 〃 `http_req_duration.avg` |
| R3 랭킹 p50 ms | 5,317.5 | 5,693.6 | 5,387.9 | **5,387.9** | **6.98%** | 6,700.9 [6,700.9, 6,701.3] | −19.59% | 안 겹침 | 〃 `med` |
| 랭킹 p95 ms (기록) | 7,298.3 | 6,917.6 | 8,791.5 | 7,298.3 | 25.7% | 8,084.6 [7,799.5, 9,102.8] | −9.73% | 겹침 | 〃 `p(95)` |
| 랭킹 p99 ms (기록) | 7,618.0 | 7,315.1 | 9,405.4 | 7,618.0 | 27.4% | 8,401.3 [8,183.5, 9,502.6] | −9.32% | 겹침 | 〃 `p(99)` |
| 실패율 (`ranking_failed`) | 0 | 0 | 0 | 0 | — | 0 | — | — | 〃 |
| 요청 수 | 8,827 | 8,612 | 8,836 | 8,827 | — | 7,456 | +18.4% | — | 〃 `http_reqs.count` |
| `stagger_ms` · `conn_error_sleep_ms` · `conn_failed.count` | 10 · 100 · 0 | 10 · 100 · 0 | 10 · 100 · 0 | — | — | 같음 | — | — | 〃 (수동 확인) |
| M4 postgres CPU 평균 | 196.86% | 197.55% | 196.49% | **196.86%** | 0.54% | 200.43% | −1.78% | 안 겹침 | `docker_stats.csv` kbo-postgres |
| postgres 메모리 평균 MiB | — | — | — | 139.0 | — | 150.1 | — | — | 〃 (analyst 계산) |
| app-1 / app-2 CPU 평균 | 6.88 / 6.58% | 5.95 / 5.78% | 5.31 / 6.11% | 5.95 / 6.11% | — | 4.69 / 5.02% | — | — | 〃 kbo-app-1 · kbo-app-2 |
| C1 랭킹 mean_exec ms | 520.4 | 533.2 | 512.7 | **520.4** | 3.94% | 632.6 [625.7, 634.9] | **−17.73%** | 안 겹침 | `pgss.csv` 랭킹 행 |
| C2 요청당 postgres CPU-ms (M4 × 10 / R1) | 27.98 | 28.77 | 27.85 | **27.98** | 3.29% | 34.09 [33.79, 34.18] | **−17.92%** | 안 겹침 | `docker_stats.csv` · `k6_summary.json` |
| lock_wait (samples · lock_sessions) | 121 · 0 | 121 · 0 | 121 · 0 | — | — | 0 | — | — | `manifest.json` `runs[].lock_wait` |

- `http_reqs.rate` 정의는 E0 와 같다 (첫 연결 시차 · 종료 구간 포함) — 비교에 중립
- 평균 ≈ 400 / RPS (리틀의 법칙): 400 / 70.36 = 5,685ms 대 실측 5,477ms — E0 와 같은 관계 (R1 · R2 는 정보가 겹친다)

### H 전제 · 블록 지표 (read, E0 `013340Z` 와 나란히)

| 기호 | 지표 | run1 | run2 | run3 | E0 (run1 / 2 / 3) | 기준 | 출처 |
|---|---|---|---|---|---|---|---|
| — | 랭킹 pgss 행 수 · calls vs k6 count | 1 · 차이 0 | 1 · 차이 0 | 1 · 차이 0 | 1 · 차이 0 ×3 | 1행 · 차이 ≤ 1% | `pgss.csv` · `k6_summary.json` |
| B1 | 랭킹 hit / call | **188.29** | **188.28** | **188.48** | 1,454.49 / 1,454.65 / 1,454.54 | 예측 < 727.3 (판정 밖) | `pgss.csv` |
| M1 | 랭킹 적중률 | **100%** (read 0) | **100%** | **100%** | 100% ×3 | < 99% 면 전제 깨짐 | 〃 |
| M2 | relation reads (client backend + background worker) | **98** | **0** | **0** | 98 / 0 / 0 | > 1,605 | `pg_stat_io.csv` |
| — | autovacuum worker reads · writes | 0 | 0 | 0 | 0 ×3 | — | 〃 |
| M3 | kbo-postgres BlockIO 읽기 증가 | **0B** | **0B** | **0B** | 0B ×3 | > 13.1MB | `docker_stats.csv` |
| — | parallel worker 평균 (최대) | 4.29 (7) | 4.43 (7) | 4.46 (7) | 4.95 / 5.02 / 5.02 (7) | 기록 | `wait_events.csv` |
| — | client backend active 랭킹 평균 (최대) | 37.2 (40) | 37.1 (40) | 36.6 (40) | 37.6 / 37.0 / 37.7 (40) | 기록 (풀 상한 40) | 〃 |
| — | active 대기 상위 | CPU · IPC MessageQueueReceive 87 · BgWorkerShutdown 77 · BtreePage 19 | CPU · BgWorkerShutdown 79 · MQReceive 74 · BtreePage 17 | CPU · BgWorkerShutdown 75 · MQReceive 74 · BtreePage 14 | 같은 분포 (IPC 59–71 · BtreePage 14–16) | 기록 | 〃 |

- run1 의 M2 98블록은 E0 run1 · E2 run1 과 같은 값 — "재시작 뒤 첫 회차" 양상이고 랭킹 행 read 는 0 이다

### EXPLAIN — E0 와 나란히 (측정 뒤 무부하 1회)

| 노드 | E0 `013340Z/explain.txt` | E4 `032258Z/explain.txt` |
|---|---|---|
| votes 접근 | Parallel Index Scan using idx_votes_game · hit 1,575 · 0.012..6.402ms (loops 2) | **Parallel Index Only Scan using idx_votes_game_player · Heap Fetches: 0** · hit 174 · 0.020..3.956ms (loops 2) |
| Hash Join | 14.841ms | 12.112ms |
| Partial HashAggregate | 20.92ms | 18.35ms |
| 나머지 계획 모양 | Limit → Sort(top-N) → Finalize GroupAggregate → Gather Merge(Planned 1 · Launched 1) → Sort → Partial HashAggregate → Hash Join + Hash ← Seq Scan players | **같다** |
| 최상위 Buffers | shared hit=1608, read 없음 | shared hit=207, read 없음 |
| Execution Time (기록) | 25.2ms | 23.3ms (−7.7%) |

### mixed — `20261118T033155Z` (투표 200/s + 랭킹 30/s + 측정 VU · 2분 × 3 · 회차마다 리셋 → DDL → 재생성)

| 지표 | run1 | run2 | run3 | 중앙값 | 편차 | E0 run1 / 2 / 3 (중앙값) | 변화 | 범위 겹침 | 출처 |
|---|---|---|---|---|---|---|---|---|---|
| W1 투표 p50 ms | 3.351 | 3.238 | 3.217 | **3.238** | **4.16%** | 3.182 / 3.243 / 3.194 (3.194) | +1.37% | 겹침 | `k6_summary.json` `vote.med` |
| W2 투표 p95 ms | 12.887 | 6.145 | 8.357 | **8.357** | 80.7% | 4.880 / **19.978** / 4.850 (4.880) | +71.2% | 겹침 | 〃 `vote.p(95)` |
| 투표 p99 ms (기록) | 141.7 | 81.5 | 172.2 | 141.7 | — | 11.6 / 97.8 / 14.2 (14.2) | — | 겹침 | 〃 |
| 투표 평균 ms (기록) | 8.02 | 5.82 | 7.98 | 7.98 | — | 3.96 / 6.92 / 3.94 (3.96) | +101.7% | 겹침 | 〃 |
| X1 혼합 랭킹 p50 ms | 18.483 | 17.848 | 18.138 | **18.138** | **3.50%** | 20.614 / 21.084 / 20.867 (20.867) | **−13.08%** | 안 겹침 | 〃 `ranking.med` |
| 랭킹 p95 · p99 ms (기록) | 41.6 · 358.1 | 29.2 · 211.0 | 32.8 · 394.7 | 32.8 · 358.1 | — | p95 25.6 / 64.4 / 25.8 · p99 42.7 / 232.9 / 42.8 | — | 겹침 | 〃 |
| W3 INSERT mean_exec ms | 0.353 | 0.245 | 0.238 | 0.245 | — | 0.139 / 0.207 / 0.180 (0.180) | +36.0% | 안 겹침 | `pgss.csv` INSERT 행 |
| W4 INSERT hit / call | **33.10** | **32.79** | **32.73** | **32.79** | 1.15% | 29.34 / 30.09 / 29.42 (29.42) | **+11.46%** | 안 겹침 | 〃 |
| INSERT dirtied / call (기록) | 0.0299 | 0.0291 | 0.0294 | 0.0294 | — | 0.0256 / 0.0267 / 0.0250 | +14.9% | 안 겹침 | 〃 |
| INSERT calls | 24,122 | 24,122 | 24,122 | — | — | 24,121 ×3 | — | — | 〃 (측정 투표 121건 — 아래 이상치 6) |
| 중복 확인 EXISTS hit/call · mean ms | 3.0 · 0.042 | 3.0 · 0.035 | 3.0 · 0.039 | — | — | 3.0 ×3 · 0.034 / 0.036 / 0.035 | hit 같음 | mean 겹침 | 〃 |
| 랭킹 pgss hit / call | 2,013.9 | 1,997.5 | 2,050.0 | 2,013.9 | — | 1,711.4 / 1,704.2 / 1,696.8 (1,704.2) | **+18.17%** | 안 겹침 | 〃 (limit=22 측정 조회 섞임) |
| 랭킹 pgss mean_exec ms | 24.77 | 19.50 | 23.69 | 23.69 | — | 19.44 / 25.00 / 19.82 (19.82) | +19.5% | 겹침 | 〃 |
| postgres CPU 평균 | 112.7% | 104.6% | 106.2% | 106.2% | — | 121.0 / 130.0 / 121.4% (121.4) | −12.56% | 안 겹침 | `docker_stats.csv` |
| postgres 메모리 평균 MiB | — | — | — | 65.2 | — | 65.9 | — | — | 〃 (analyst 계산) |
| vus_peak | 51 | 65 | 61 | — | — | 22 / 34 / 23 | — | — | `k6_summary.json` |
| 반영 지연 `lag_request_ms` 평균 · 최대 | 0 · 0 | 0.025 · 1 | 0.042 · 1 | — | — | 0.025 · 1 / 0.017 · 1 / 0.017 · 1 | — | — | 〃 `reflect_lag` |
| first_poll / samples · 미반영 | 120/120 · 0 | 120/120 · 0 | 120/120 · 0 | — | — | 120/120 · 0 ×3 | — | — | 〃 |
| vote_status · fail_codes | 201 × 24,001 · 없음 | 〃 | 〃 | — | — | 같음 | — | — | 〃 |
| dropped (투표 · 랭킹) | 0 · 0 | 0 · 0 | 0 · 0 | — | — | 0 · 0 ×3 | — | — | `manifest.json` `runs[]` |
| 1561 시작 → 끝 | 200,000 → 224,122 | 〃 | 〃 | — | — | 200,000 → 224,121 | — | — | 〃 |
| lock_wait lock_sessions | 0 | 0 | 0 | — | — | 0 ×3 | — | — | 〃 |
| 회차 끝 새 인덱스 크기 B | 7,290,880 | 7,290,880 | 7,290,880 | — | — | (없음) | 준비 직후 7,004,160 → +4.1% | — | `manifest.json` `runs[].votes_indexes` |

- 꼬리 회차(투표 p95 > 세 회차 중앙값의 2배): E0 run2, **E4 없음** (최대 12.887 < 16.71)
- 꼬리 회차를 뺀 비교 (기록만, 판정 밖): 투표 p95 E0 [4.850, 4.880] 대 E4 [6.145, 12.887] — 겹치지 않는다

mixed EXPLAIN (3회차 뒤, 무부하 1회, 1561 = 224,122):

| 항목 | E0 `011708Z/explain.txt` | E4 `033155Z/explain.txt` |
|---|---|---|
| votes 접근 | Parallel Index Scan using idx_votes_game · hit 1,802 · 0.042..7.541ms | Parallel Index Only Scan using idx_votes_game_player · **Heap Fetches: 24,189** · hit 3,859 |
| 최상위 Buffers | shared hit=1835 | shared hit=3892 |
| Execution Time | 28.8ms | 27.2ms |

### mixed 대기 (1초 샘플, active 중 대기가 있는 행 — `wait_events.csv`)

| 회차 | E0 `011708Z` | E4 `033155Z` |
|---|---|---|
| run1 | IO WALSync(INSERT) 16 · LWLock WALWrite(INSERT) 2 · IPC 랭킹 10 | **LWLock WALWrite(INSERT) 27** · IO WALSync 17 · IPC 랭킹 11 |
| run2 | **LWLock WALWrite(INSERT) 31** · IO WALSync 21 · IPC 랭킹 10 | **LWLock WALWrite 14** · IO WALSync 14 · IPC 랭킹 8 |
| run3 | IO WALSync 20 · IPC 랭킹 7 | **LWLock WALWrite 32** · IO WALSync 20 · IPC 랭킹 16 |
| active 최대 (analyst) | 4 / 15 / 3 | 27 / 20 / 32 |

- active 최대 샘플마다 INSERT 12~17개가 `LWLock:WALWrite` 에 줄 서 있다 (analyst 발췌: E4 run1 03:34:55Z 27개 중 15, run2 03:38:10Z 20개 중 13, run3 03:41:54Z 32개 중 17 · E0 run2 01:23:30Z 15개 중 12)
- autovacuum worker 샘플 0 (전 회차) — 회차 중 autovacuum 이 돌지 않았다

### 동등성 · 상태 기록 (read 측정 직후 · mixed 전, kbo_db 읽기 전용)

조회 시각 2026-11-18T03:31:47Z (read 종료 03:31Z 직후, 측정 상태 그대로):

```sql
-- docker exec -i kbo-postgres psql -U kbo_user -d kbo_db
WITH r AS (
  SELECT p.player_id, p.name, p.team_short, COUNT(*) AS vote_count
  FROM votes v JOIN players p ON v.player_id = p.player_id
  WHERE v.game_id = 1561
  GROUP BY p.player_id, p.name, p.team_short
  ORDER BY vote_count DESC LIMIT 22)
SELECT vote_count, COUNT(*) AS players FROM r GROUP BY vote_count ORDER BY vote_count DESC;
```

```
 vote_count | players
------------+---------
       9092 |      13
       9091 |       2
       9090 |       2
       9089 |       2
       9088 |       3
```

- 시드 분포(계획서 §10)와 같다 — 동등성 확인
- 같은 조회(limit 22)의 EXPLAIN (ANALYZE, BUFFERS): `Parallel Index Only Scan using idx_votes_game_player on votes v … Heap Fetches: 0 · Buffers: shared hit=174`, 최상위 shared hit=204, Execution Time 22.8ms
- `SELECT relpages, relallvisible, reltuples FROM pg_class WHERE relname = 'votes'` → `6370 | 6370 | 1e+06`
- 인덱스 크기: idx_votes_game 6,479,872 · **idx_votes_game_player 7,004,160** · idx_votes_player 6,619,136 · uidx_user_game 31,473,664 · votes_pkey 22,487,040
- `\d votes` Indexes: votes_pkey PRIMARY KEY (vote_id) · idx_votes_game (game_id) · **idx_votes_game_player (game_id, player_id)** · idx_votes_player (player_id) · uidx_user_game UNIQUE CONSTRAINT (user_id, game_id)

카드 사전 확인(임시 DB `kbo_e4_sizecheck`, 02:55Z) 값 7,004,160 B · Index Only Scan · 174블록과 본 측정이 같다.

### 표 3 E4 행

| 확인 수치 | 값 | 출처 |
|---|---|---|
| Index Only Scan 전환 여부 | **전환됨** — read `Parallel Index Only Scan using idx_votes_game_player`, Heap Fetches 0. mixed 3회차 뒤 같은 계획, Heap Fetches 24,189 | 두 폴더 `explain.txt` |
| 읽은 블록 수 | EXPLAIN votes 노드 1,575 → 174 (−89%), 전체 1,608 → 207. pgss hit/call 1,454.5 → 188.3 (−87.05%). mixed 는 1,704.2 → 2,013.9 (+18.17%) | `explain.txt` · `pgss.csv` |
| 랭킹 RPS · p50/p95 | RPS 70.36 (+19.67%) · p50 5,387.9ms (−19.59%) · p95 7,298.3ms (−9.73%, 겹침) · 평균 5,477.1ms (−15.99%) | read `k6_summary.json` |
| 혼합 투표 p95 변화 (쓰기 비용) | p95 8.357ms [6.145, 12.887] (E0 4.880 [4.850, 19.978], +71.2% · 겹침) · p50 +1.37% · INSERT hit/call +11.46% | mixed `k6_summary.json` · `pgss.csv` |
| 인덱스 크기 | 7,004,160 B (6.7MiB, idx_votes_game 의 1.08배). mixed 회차 끝 7,290,880 B | `manifest.json` `votes_indexes` |

## 유효성

| 조건 | read `032258Z` | mixed `033155Z` | 근거 |
|---|---|---|---|
| base E0 · pg_conf base · applies `sql/experiments/E4.sql` 하나 (kind sql · source id) | PASS | PASS | `manifest.json` |
| git.dirty false · commit cd4d06c · card.checked true · card sha256 = 커밋본 | PASS | PASS | 〃, `sha256sum` |
| show · nondefault_settings 가 E0 `013340Z` 와 같다 (shared_buffers 128MB · pgss 항목 sourcefile `/etc/postgresql/exp/base.conf`) | PASS (diff 없음) | PASS | 〃 |
| pending_restart 0 · file_settings_error 0 | PASS | PASS | 〃 |
| votes 인덱스 = E0 4개(정의 · 크기 같음) + idx_votes_game_player (정의 일치 · 7,004,160 B) | PASS — 최상위 · 세 회차 같음 | PASS — 회차마다 5개, 최상위 7,004,160 | 〃 `votes_indexes` · `runs[]` |
| 1561 시작 200,000 | PASS (`votes_1561_after_reset`) | PASS (회차마다 `votes_1561_start`) | 〃 |
| 자원 제한 (pg 2e9 / 2GiB, app · redis 1e9 / 512MiB, swap = memory) | PASS | PASS | 〃 `resources.inspect` |
| REDIS false · app_env "false" ×2 · flushall OK | PASS | PASS | 〃 |
| k6 v2.3.0 · running_containers kbo-* 만 · monitoring_stopped [prometheus, grafana] | PASS | PASS | 〃 |
| runs[].valid ×3 | PASS | PASS | 〃 |
| read: postmaster_start_time 3회 같음 · stagger 10 · conn_error_sleep 100 | PASS | — | 〃 · `k6_summary.json` |
| mixed: vote_failed 0 · dropped 투표 0 · 랭킹 0 ×3 | — | PASS | 〃 |
| 편차 ≤ 10% | PASS — RPS 2.68% · p50 6.98% · 평균 2.68% | PASS — 투표 p50 4.16% · 랭킹 p50 3.50% | `k6_summary.json` |
| 다른 부하 섞임 없음 | PASS (autovacuum worker 0, kbo_db 밖 client backend 없음) | PASS | `wait_events.csv` · `pg_stat_io.csv` |
| **H 전제** — Index Only Scan using idx_votes_game_player · Heap Fetches 0 · read 0 | PASS | — | read `explain.txt` |
| **H 전제** — M1 ≥ 99% · M2 ≤ 1,605 · M3 ≤ 13.1MB · pgss 랭킹 1행 · calls 차이 ≤ 1% | PASS (100% · 98/0/0 · 0B · 1행 · 0%) | — | `pgss.csv` · `pg_stat_io.csv` · `docker_stats.csv` |
| **H(쓰기) 전제** — W4 > 30.09 회차마다 | — | PASS (33.10 / 32.79 / 32.73) | `pgss.csv` |

- read p50 편차 6.98% 는 허용 범위 안이지만 E0(0.01%)보다 크다. run2 만 5,693.6ms 다 (protocol §4 "read 해석 주의"의 두 봉우리 양상). 평균 편차는 2.68% 다
  - 참고 원본으로 read 직후 `docker logs -t kbo-nginx` 를 남겼다 (결과 폴더 밖, 이 세션 scratchpad — 판정에 쓰지 않음)

## 가설 판정

### H(E4 읽기): **지지** (문턱 근처 아님)

- 전제 PASS (위 유효성 표)
- R1 RPS: E0 [58.64, 59.05] 대 E4 [68.67, 70.56] — 겹치지 않음, 중앙값 +19.67% (≥ 7%) → **효과 있음 · 개선**
- R2 평균: E0 [6,500.5, 6,535.7] 대 E4 [5,460.7, 5,607.6] — 겹치지 않음, −15.99% → **효과 있음 · 개선**
- R1 · R2 둘 다 개선 방향 효과 있음 → 카드 판정표 2행 "H 지지". 차이가 7% 이상이라 "문턱 근처" 아님
- R3 p50: −19.59%, 겹치지 않음 → 효과 있음 (판정 밖)
- 크기 예측 "R1 증가율 < B1 감소율": 19.67% < 87.05% → **맞음**
- B1 < 727.3 예측: 188.3 ×3 → 맞음. C1 ↓ · C2 ↓ 예측: −17.73% · −17.92% → 맞음
- M4 196.86% ≥ 180% → CPU 병목 유지 ("지지 안 됨" 표기 해당 없음)

### H(E4 쓰기): **문턱 아래**

- W4 33.10 / 32.79 / 32.73 > 30.09 ×3 → 카드 판정표 1행(판정 불가) 아님
- W1 투표 p50: +1.37%, 범위 겹침 → 효과 없음
- W2 투표 p95: E4 [6.145, 12.887] ⊂ E0 [4.850, 19.978] — 겹침 → 효과 없음
- 증가 · 감소 어느 쪽도 효과 있음이 없다 → 판정표 "그 밖" → **문턱 아래**: 쓰기 비용은 서버 쪽(W4 +11.46%, 범위 비겹침)에서만 판정 기준을 넘었고, 투표 지연 변화는 판정 기준에 못 미쳤다
- 카드 예측 "X1 ↓ · postgres CPU ↓": −13.08% · −12.56%, 둘 다 범위 비겹침 → 맞음
- 단, 기록 지표(투표 p99 · 평균, 꼬리 회차를 뺀 p95)는 크게 나빠졌다 — "해석" · "이상치"

## 해석

말할 수 있는 것:
- **쓰기가 없는 상태(전 페이지 all-visible)에서 커버링 인덱스는 랭킹 계획을 Parallel Index Only Scan(Heap Fetches 0)으로 바꿨다.** 호출당 접근 블록 −87%, read 처리량 +19.7% · 평균 −16.0% · 요청당 DB CPU −17.9% · mean_exec −17.7% 가 같은 실행에서 함께 관측됐다 (read `k6_summary.json` · `pgss.csv` · `docker_stats.csv`)
- **읽는 블록을 줄이는 튜닝으로 얻는 것과 남는 것**: 블록은 87% 줄었지만 처리량은 약 20% 늘었다. 개선폭은 블록 감소율이 아니라 요청당 DB CPU 감소율(−17.9%)과 맞는다. postgres CPU 는 여전히 한도(196.9%)이고 active 랭킹 쿼리는 풀 상한 40 에 붙어 있다 (`docker_stats.csv` · `wait_events.csv`)
  - 무부하 EXPLAIN 에서 votes 접근 노드는 6.4 → 4.0ms 로 줄었지만, 그 위의 Hash Join · Partial HashAggregate 가 worker 당 약 14ms 남는다 (`explain.txt`). 20만 행을 매 요청 조인 · 집계하는 구조가 그대로라는 카드 예측과 같은 방향이다 → "집계 구조의 한계 → E7" 근거
- 디스크 I/O 는 개선의 원인이 아니다 — 두 실험 모두 shared_blks_read 0 · BlockIO 0B. 개선은 "공유 버퍼 접근(블록 수) 감소와 동반됐다"이지 "디스크 읽기 감소"가 아니다
- 쓰기 비용은 서버 쪽에서 분명하다: INSERT 1건의 버퍼 접근 +11.5% (29.4 → 32.8, 인덱스 하나 더 내려가는 몫 약 3.4블록), dirtied +14.9%, INSERT mean_exec +36% (모두 범위 비겹침, mixed `pgss.csv`)
- **쓰기가 들어오면 커버링 이점이 깎인다**: mixed 에서 회차 중 들어온 1561 행이 있는 페이지는 all-visible 이 아니어서 Index Only Scan 이 heap 을 다시 읽는다 — 3회차 뒤 Heap Fetches 24,189 (≈ 회차 중 삽입 24,122), votes 노드 hit 3,859 (E0 Index Scan 1,802 의 2.1배). 회차 평균 랭킹 hit/call 도 E0 보다 +18.2% 많다 (mixed `explain.txt` · `pgss.csv`). autovacuum 임계 미달이라 회차 중 가시성 맵이 회복되지 않았다 (autovacuum worker 샘플 0)
- 실시간 반영은 DB live 경로 그대로 즉시다 (lag_request 평균 0–0.042 · 최대 1ms, 120/120 첫 폴링)

말할 수 없는 것:
- "남은 비용이 전부 조인 · 집계다"라는 단정 — 노드별 시간은 무부하 EXPLAIN 1회뿐이고, 부하 중 노드 분해는 재지 않았다
- read 개선이 쓰기가 있는 운영 상태에서도 유지된다는 것 — mixed 의 블록 역전(위)이 반대 근거다. 쓰기 뒤 VACUUM 이 돌면 회복되는지는 재지 않았다
- 투표 지연이 "악화되지 않았다"는 것 — 판정 기준상 문턱 아래일 뿐이고, p99 · 평균 · 꼬리 회차를 뺀 p95 는 크게 나빠졌다. 원인은 분리되지 않았다 (이상치 2)
- 일반 인과 · 재현 — E0 와 약 1시간 50분(read) 떨어진 단일 실행이다. 다만 시점만으로 생긴 차이의 선례(E2 ±5.5%)보다 3배 이상 크다. 재현은 ③ 클라우드 E4 에서 본다

### 이상치 · 설명 안 되는 관측

1. **mixed 에서 랭킹 블록은 늘었는데 랭킹 p50 · postgres CPU 는 줄었다.** hit/call +18.2% 대 X1 −13.1% · CPU −12.6% (모두 범위 비겹침), 랭킹 mean_exec +19.5% (겹침). mean_exec 상승은 아래 꼬리 정지가 평균을 끌어올렸을 가능성이 있다 (검증 안 됨). p50 · CPU 감소는 원본으로 설명되지 않는다 — 회차 초반(Heap Fetches 가 적을 때)의 이점이 회차 평균에 섞였을 수 있다
2. **mixed 꼬리 지연 악화.** 투표 p99 중앙값 14.2 → 141.7ms, 투표 평균 +102%, 랭킹 p99 42.8 → 358.1ms, vus_peak 22–34 → 51–65. 대기 샘플에서 INSERT 가 `LWLock:WALWrite` 에 줄 서는 정지가 E0 는 run2(꼬리 회차)에서만, E4 는 세 회차 모두에서 보였다 (`wait_events.csv`). 인덱스 하나 추가로 늘어난 WAL 양 때문인지, 호스트(WSL2) fsync 변동 때문인지 분리할 수 없다 — 원본에 WAL 바이트 지표가 없다 (`pgss.csv` 에 wal_bytes 열 없음). checkpointer · autovacuum 은 그 시점에 활동하지 않았다 (analyst)
3. **부하 중 개선폭(C1 −17.7% · C2 −17.9%)이 무부하 EXPLAIN 실행 시간 개선(−7.7%)의 2배를 넘는다.** 부하 중 parallel worker 평균이 4.95–5.02 → 4.29–4.46 으로 줄어 worker 기동 · 종료 비용이 덜 들었을 가능성이 있지만, 검증하지 않았다
4. read p50 편차 6.98% (E0 0.01%) — run2 만 높다. 허용 범위 안, 기록만
5. E0 read p50 이 세 회차 0.01% 이내로 평균 편차(0.54%)보다 훨씬 작다 — k6 분위 산출 방식 영향일 수 있다 (확인 안 됨). R3 은 판정에 쓰지 않는다
6. mixed 측정 투표가 121건 (E0 120) — `reflect_lag.incomplete` 1, 1561 끝 224,122 대 224,121. 부하 투표(201 × 24,001)는 같다. 영향 없음

## 판정 대조

- analyst 판정: 유효성 PASS (read · mixed), H(읽기) **지지** (문턱 근처 아님), H(쓰기) **문턱 아래**, 누적 후보
- 메인 판정 (원본에서 따로 계산): 같다 — R1 +19.67% · R2 −15.99% · R3 −19.59% · B1 −87.05% · C1 −17.73% · C2 −17.92% · M4 196.86%, W1 +1.37% · W2 겹침 · W4 33.10 / 32.79 / 32.73 · X1 −13.08% · CPU −12.56% 를 소수점까지 같게 얻었다
- 다른 점: 없음. analyst 가 더 짚은 것(이상치 1 의 "블록 증가 대 p50 · CPU 감소" 불일치, 이상치 3, active 최대 · WALWrite 샘플 발췌, 회차별 반영 지연)은 원본으로 확인해 위에 넣었다

## 계획 변경

- 카드 사전 확인으로 임시 DB(`kbo_e4_sizecheck`)를 만들어 인덱스 크기를 미리 쟀다 — 카드에 적힌 절차이고 kbo_db · 템플릿은 건드리지 않았다. 그 밖에 카드와 달라진 점 없음

## 누적 결정 (제안)

- **누적 후보** — H(읽기) 지지, 문턱 근처 아님 (카드 누적 기준). 보고서 6절에 올린다
- 투표 지연은 판정상 문턱 아래라 카드 규칙상 누적을 막지 않는다. 다만 아래 둘을 `[오케] 결정 요청`으로 함께 올린다
  - mixed 꼬리 지연 악화(이상치 2) — E7b 는 "E4 대비" 투표 p50/p95 를 비교한다(표 3 E7b 행). E4 가 기준 상태에 들어가면 그 기준선의 꼬리가 E0 보다 넓다
  - 쓰기가 있으면 Index Only Scan 이점이 깎인다(Heap Fetches 24,189) — E7a / E7b 와 비교할 때 E4 의 read 이점은 "all-visible 상태의 최선값"이다
- 이 세션은 `perf/bases/E4.list` 를 만들지 않는다. 확정은 오케스트레이션 세션이 한다
- 측정이 끝난 뒤 kbo_db 에는 idx_votes_game_player 가 남아 있다 (mixed 3회차 상태) — 다음 실험의 run_experiment 리셋이 템플릿에서 다시 만든다
