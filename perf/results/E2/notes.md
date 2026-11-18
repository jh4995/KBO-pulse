# E2 결과 — 메모리 설정: shared_buffers 128MB → 512MB (read)

판정에 쓴 결과 폴더:
- read: `perf/results/E2/20261118T022414Z/` (한 번에 유효 — 무효 실행 없음)
- 기준 (E0 read): `perf/results/E0/20261118T013340Z/`
- smoke (판정에 쓰지 않음): `perf/results/_smoke/E2/20261118T021658Z/` (400 VU · 30초 × 3, 산출물 · manifest 확인용)

실행: 커밋 `e002144`, `git.dirty = false`, 카드 sha256 `56419ca6…c58a` (= 커밋 `4bcaef1` 의 card.md), 적용물 `pg/E2.conf` sha256 `145ca066…6e88`,
k6 v2.3.0, `REDIS_ENABLED=false`. E0 와 약 51분 간격(E0 read 01:33Z 시작, E2 02:24Z 시작).

## 결과 표

편차 = (최대 − 최소) / 중앙값. 변화 = (E2 중앙값 − E0 중앙값) / E0 중앙값. 칸 출처는 각 폴더의 `run<n>/` 파일.

### read — `20261118T022414Z` (400 VU closed · 2분 × 3 · 워밍업 30초)

| 지표 | run1 | run2 | run3 | 중앙값 | 편차 | E0 중앙값 [범위] | 변화 | 범위 겹침 | 출처 |
|---|---|---|---|---|---|---|---|---|---|
| R1 랭킹 RPS (`http_reqs.rate`) | 55.58 | 55.81 | 55.56 | **55.58** | **0.44%** | 58.79 [58.64, 59.05] | **−5.47%** | 안 겹침 | `k6_summary.json` |
| R2 랭킹 평균 ms | 6,902.6 | 6,868.3 | 6,901.9 | **6,901.9** | **0.50%** | 6,519.5 [6,500.5, 6,535.7] | **+5.87%** | 안 겹침 | 〃 `http_req_duration.avg` |
| R3 랭킹 p50 ms | 7,115.6 | 7,004.1 | 6,816.9 | **7,004.1** | **4.27%** | 6,700.9 [6,700.9, 6,701.3] | +4.52% | 안 겹침 | 〃 `med` |
| 랭킹 p95 ms (기록) | 8,005.9 | 8,488.7 | 9,690.6 | 8,488.7 | 19.9% | 8,084.6 [7,799.5, 9,102.8] | +5.00% | 겹침 | 〃 `p(95)` |
| 랭킹 p99 ms (기록) | 8,319.4 | 8,810.0 | 10,098.4 | 8,810.0 | 20.2% | 8,401.3 | +4.87% | 겹침 | 〃 `p(99)` |
| 실패율 (`ranking_failed`) | 0 | 0 | 0 | 0 | — | 0 | — | — | 〃 |
| 요청 수 | 7,036 | 7,078 | 7,034 | 7,036 | — | 7,456 | −5.6% | — | 〃 `http_reqs.count` |
| `conn_failed.count` | 0 | 0 | 0 | — | — | 0 | — | — | 〃 |
| postgres CPU 평균 / 최대 (M4) | 197.6 / 207.4% | 196.6 / 203.9% | 196.7 / 209.9% | 196.7% | — | 200.4% | −3.7%p | — | `docker_stats.csv` kbo-postgres |
| postgres 메모리 평균 / 최대 MiB (M5) | 170.8 / 174.5 | 170.7 / 173.9 | 171.2 / 175.1 | 170.8 | — | 150.1 | +20.7MiB (+13.8%) | — | 〃 |
| app-1 CPU 평균 · 메모리 평균 | 5.5% · 37.9MiB | 4.6% · 38.5MiB | 4.9% · 38.1MiB | — | — | 4.7–5.5% · 약 38MiB | — | — | 〃 kbo-app-1 |
| app-2 CPU 평균 · 메모리 평균 | 5.4% · 38.1MiB | 4.6% · 39.0MiB | 4.5% · 39.0MiB | — | — | 4.9–5.2% · 약 38MiB | — | — | 〃 kbo-app-2 |
| 랭킹 서버 실행시간 mean ms | 670.7 | 667.1 | 669.4 | 669.4 | — | 632.6 | **+5.82%** | — | `pgss.csv` 랭킹 행 `mean_exec_time` |
| 요청당 postgres CPU-ms (CPU% × 10 / RPS) | 35.56 | 35.22 | 35.40 | 35.40 | — | 34.09 | +3.8% | — | `docker_stats.csv` · `k6_summary.json` (analyst 계산, 메인 확인) |
| lock_wait (samples · lock_sessions) | 122 · 0 | 123 · 0 | 122 · 0 | — | — | 123 · 0 | — | — | `manifest.json` `runs[].lock_wait` |
| docker_stats_ms 평균 | 2,239.1 | 2,218.7 | 2,241.8 | — | — | 2,167–2,200 | — | — | `manifest.json` `runs[].docker_stats_ms` |

- `http_reqs.rate` 정의는 E0 와 같다 (count / `test_run_duration_ms`, 첫 연결 시차 약 4초 · 종료 구간 포함) — 비교에 중립
- 메모리 MiB 는 docker 의 `mem_usage` 앞 값 (2진 단위)

### H 판정 지표 (read `20261118T022414Z`, E0 `013340Z` 와 나란히)

| 기호 | 지표 | run1 | run2 | run3 | E0 (run1 / 2 / 3) | 전제 기준 | 출처 |
|---|---|---|---|---|---|---|---|
| — | 랭킹 pgss 행 수 · calls vs k6 count | 1 · 7,036 = 7,036 | 1 · 7,078 = 7,078 | 1 · 7,034 = 7,034 | 1 · 차이 0 ×3 | 1행 · 차이 ≤ 1% | `pgss.csv` · `k6_summary.json` |
| M1 | 랭킹 적중률 hit / (hit + read) | 10,230,550 / 0 → **100%** | 10,292,145 / 0 → **100%** | 10,229,738 / 0 → **100%** | 100% ×3 | < 99% 면 전제 깨짐 | `pgss.csv` |
| — | hit / call | 1,454.0 | 1,454.1 | 1,454.3 | 1,454.5 / 1,454.6 / 1,454.5 | — | 〃 |
| M2 | relation reads (client backend + background worker) | **98** | **0** | **0** | 98 / 0 / 0 | > 1,605 | `pg_stat_io.csv` |
| — | autovacuum relation reads | 0 | 0 | 0 | 0 ×3 | — | 〃 |
| M3 | kbo-postgres BlockIO 읽기 증가 | 41kB → 41kB = **0B** | **0B** | **0B** | 0B ×3 | > 13.1MB | `docker_stats.csv` |
| M4 | postgres CPU 회차 평균 | **197.6%** | **196.6%** | **196.7%** | 200.4 / 199.5 / 200.4% | < 180% 면 "CPU 병목 지지 안 됨" | 〃 |
| — | 180% 미만 샘플 | 0 / 38 | 0 / 38 | 0 / 38 | 0 / 39 ×3 | — | 〃 |
| — | parallel worker 평균 (최대) | 4.57 (7) | 4.90 (7) | 4.95 (7) | 4.95 / 5.02 / 5.02 (7) | 기록 | `wait_events.csv` |
| — | client backend active 평균 | 37.5 | 37.2 | 37.6 | 37.6 / 37.0 / 37.7 | 기록 (상한 40) | 〃 |
| — | active 대기 분포 | CPU 96.7% · IPC 약 3% | CPU 97.0% | CPU 97.1% | CPU 96.9–97.0% | 기록 | 〃 (`wait_event_type` 빈 값 = CPU) |
| — | wait IO 행 | DSMAllocate 3 | DSMAllocate 1 | DSMAllocate 1 · RelationMapRead 1 | DSMAllocate 5 / 2 / 1 | 기록 · DataFileRead 0 | 〃 |

- run1 의 M2 98블록은 E0 run1 과 같은 값 — "재시작 뒤 첫 회차" 양상이고 랭킹 행 read 는 0 이라 랭킹 몫이 아니다
- 디스크 읽기 블록 수 "감소량"(표 3)은 **0 → 0** 이다 — 줄일 것이 없었다

### EXPLAIN — E0 와 나란히 (측정 뒤 무부하 1회)

| 노드 | E0 `013340Z/explain.txt` | E2 `022414Z/explain.txt` |
|---|---|---|
| 계획 모양 | Limit → Sort(top-N heapsort) → Finalize GroupAggregate → Gather Merge(Planned 1 · Launched 1) → Sort → Partial HashAggregate → Hash Join → Parallel Index Scan using idx_votes_game + Hash ← Seq Scan players | **같다** (cost 값까지 같다 — 비용 · 시간을 지운 diff 에서 Buffers 줄만 다름) |
| 최상위 Buffers | shared hit=1608, read 없음 | shared hit=1593, read 없음 |
| Parallel Index Scan Buffers | shared hit=1575 | shared hit=1560 |
| players Seq Scan Buffers | shared hit=20 | shared hit=20 |
| Planning Buffers | shared hit=249 | shared hit=249 |
| Execution Time (기록) | 25.2ms | 27.3ms |

- hit 15 차이는 단발 EXPLAIN 에서 리더 · worker 가 나눈 몫의 차이로 보인다. pgss hit/call 은 E0 와 같다 (1,454)

### 함께 바뀐 설정 — 측정 직후 postgres 가 E2 상태일 때 조회

조회 시각 2026-11-18T02:32:37Z (측정 종료 02:32:20Z 직후, `PG_CONF=E2` 그대로):

```sql
-- docker exec kbo-postgres psql -U kbo_user -d kbo_db
SELECT name, setting, unit, source FROM pg_settings
 WHERE name IN ('wal_buffers','shared_buffers','effective_cache_size','huge_pages');
SHOW wal_buffers;
```

```
         name         | setting | unit |       source
----------------------+---------+------+--------------------
 effective_cache_size | 524288  | 8kB  | default
 huge_pages           | try     |      | default
 shared_buffers       | 65536   | 8kB  | configuration file
 wal_buffers          | 2048    | 8kB  | default
 wal_buffers
-------------
 16MB
```

- `wal_buffers` 16MB (E0 자동값 4MB) — 카드 "함께 바뀌는 것"의 예측대로. read 는 SELECT 만이다
- `huge_pages = try` 는 설정값이다. 실제로 huge page 가 쓰였는지는 이 조회로 알 수 없다

## 유효성

| 조건 | 판정 | 근거 |
|---|---|---|
| `base = E0` · `pg_conf = E2` · `applies = [pg/E2.conf]` · `git.dirty = false` | PASS | `manifest.json` |
| `card.checked = true` · sha256 = 커밋된 카드 | PASS | 56419ca6… (analyst 가 `git show HEAD:` 해시와 대조) |
| `SHOW shared_buffers` = 512MB, sourcefile `/etc/postgresql/exp/E2.conf` | PASS | `manifest.json` `show` |
| `pg_stat_statements.track` · `shared_preload_libraries` sourcefile `/etc/postgresql/base.conf` | PASS | 〃 (카드가 예고한 경로 차이) |
| 나머지 SHOW 가 E0 와 같다 (`effective_cache_size` 4GB default 등) | PASS | 값이 다른 항목은 shared_buffers 하나 |
| `nondefault_settings` 이름 집합이 E0 와 같다 | PASS | 대칭차 공집합 |
| `pending_restart_count = 0` · `file_settings_error_count = 0` | PASS | `manifest.json` |
| votes 인덱스 4개 · 크기 E0 와 같다 | PASS | 6,479,872 / 6,619,136 / 31,473,664 / 22,487,040 B |
| `votes_1561_after_reset = 200000` | PASS | `manifest.json` |
| 자원 제한 · REDIS false · flushall OK · k6 v2.3.0 · kbo-* 만 · 모니터링 정지 | PASS | `manifest.json` |
| `runs[].valid` ×3 · `postmaster_start_time` 같음 | PASS | 02:24:36.352069Z ×3 |
| 회차마다 `stagger_ms = 10` · `conn_error_sleep_ms = 100` (수동) | PASS | `run1~3/k6_summary.json` |
| 편차 ≤ 10%: RPS · p50 · 평균 | PASS | 0.44% · 4.27% · 0.50% |
| 다른 부하 혼입 없음 | PASS | `wait_events.csv` client backend 는 모두 kbo_db · 랭킹 쿼리, lock 0 |
| H 전제: EXPLAIN 계획 모양 E0 와 같음 · read 0 | PASS | 위 EXPLAIN 표 |
| H 전제: M1 ≥ 99% · M2 ≤ 1,605 · M3 ≤ 13.1MB | PASS | 위 H 판정 지표 표 |

**측정 유효, H 전제 유지.** p50 편차가 10% 이내라 nginx 로그 확인은 하지 않았다.

## 가설 판정

**H(E2) "shared_buffers 512MB 는 랭킹 읽기 성능을 바꾸지 않는다": 기각 — 방향은 악화.** (카드 판정표를 위 행부터 적용)

1. 전제 깨짐 행: 해당 없음 — M1 100% ×3, M2 98 / 0 / 0, M3 0B ×3, EXPLAIN 모양 같음, pgss calls = k6 count
2. R1 · R2 가 둘 다 "효과 있음"이고 같은 방향:
   - R1 RPS: E2 [55.56, 55.81] 와 E0 [58.64, 59.05] 가 겹치지 않고, |−5.47%| ≥ 5% → 효과 있음, RPS ↓
   - R2 평균: E2 [6,868.3, 6,902.6] 와 E0 [6,500.5, 6,535.7] 가 겹치지 않고, |+5.87%| ≥ 5% → 효과 있음, 평균 ↑
   - → **H 기각 (악화)**
3. R3 p50 (판정 외): 범위는 겹치지 않으나 +4.52% < 5% → 효과 없음
4. CPU 병목 유지 (M4 ≥ 180%): **지지** — 196.6–197.6%, 180% 미만 샘플 0

문턱을 넘은 폭은 얇다 — R1 0.47%p, R2 0.87%p. 단일 실행 결과다 (아래 해석).

## 해석

말할 수 있는 것:
- **shared_buffers 를 512MB 로 늘려도 랭킹 읽기는 나아지지 않았다.**
  - 버퍼 적중률 100% → 100%, 버퍼 밖 읽기 98 / 0 / 0 → 98 / 0 / 0, BlockIO 읽기 0B → 0B (`pgss.csv` · `pg_stat_io.csv` · `docker_stats.csv`)
  - 1학기 원인 가설이 기대한 "미스 감소 → 디스크 I/O 감소"는 E0 에서 이미 미스가 0 이라 일어날 수 없었다
- **1학기 가설에 대한 결론 (E0 + E2)**
  - E0: 128MB 에서 랭킹은 shared_buffers 밖에서 읽지 않았고, postgres CPU 가 한도에 붙어 있었다 — 가설의 전제(버퍼 초과 → 디스크 I/O)가 성립하지 않는다
  - E2: 그 가설에 따른 튜닝(512MB)을 적용해도 적중률 · 블록 읽기는 그대로였고, 처리량은 오르지 않았다 (−5.47%). CPU 는 여전히 한도 근처(196.7%)였다
  - → **랭킹 조회의 한계는 메모리(버퍼) 부족이 아니라 매 요청 집계에 드는 DB CPU 이고, 메모리 튜닝으로는 넘지 못한다** — 연구 질문("어떤 한계가 남아 Redis 가 필요해지는가")의 첫 근거
- 계획 · 호출당 접근 블록(≈ 1,454) · 동시 실행 수(≈ 37 / 상한 40) · 대기 분포(CPU 약 97%)가 E0 와 같은 상태에서
  쿼리 실행시간(pgss mean_exec +5.82%)과 요청당 DB CPU(+3.8%)가 늘었다 — 관측된 악화는 앱 · nginx 가 아니라 DB 실행 쪽에서 생겼다
- RPS 감소(−5.47%)는 요청당 CPU 증가(+3.8%)와 CPU 사용률 감소(−1.8%, 200.4 → 196.7%)를 합한 크기와 맞는다
- postgres 컨테이너 메모리는 +20.7MiB (150.1 → 170.8MiB) — 카드 예측("크게 다르지 않다")과 다르다. 512MB 전부가 잡히지는 않았다 (건드린 공유 메모리 페이지만 잡힌다)

말할 수 없는 것:
- **"512MB 가 랭킹을 5% 느리게 만든다"는 일반 인과** — E2 는 실행 한 번(postgres 기동 한 번)이고, E0 와 약 51분 떨어진 다른 시점 측정이다
  - 같은 E0 설정의 무효 실행 `E0/20261118T010836Z` run1 은 RPS 56.26 · 평균 6,822.9ms 로, E2 범위에서 각각 약 0.8% · 0.7% 떨어져 있을 뿐이다 (판정에는 쓰지 않음, 맥락)
  - 카드의 5% 문턱 자체가 그 회차(−4.3%)를 근거로 정했고, 결과는 그보다 약 1%p 위다. 호스트(WSL2) 쪽 변동을 배제할 측정이 없다
- **악화의 메커니즘** — 원본에 후보를 가를 측정이 없다
  - 후보: 큰 공유 메모리의 비용(버퍼 매핑 해시 · 디스크립터 배열 확대에 따른 CPU 캐시 / TLB 미스, 요청마다 새로 뜨는 parallel worker 의 페이지 폴트), 함께 바뀐 `wal_buffers`(read 에서는 영향이 작다고 본다), 호스트 변동
  - `huge_pages` 를 실제로 썼는지도 모른다
- 메모리 +20.7MiB 의 구성 — 추정만 있고 측정 근거가 없다
- 디스크 I/O 감소 — 0 → 0 이라 "감소했다"고 쓸 수 없다. "줄일 것이 없었다"만 쓸 수 있다
- 클라우드에서도 같다는 것 — BlockIO 0B 는 WSL2 VM 페이지 캐시 영향일 수 있다 (E0 와 같은 한계)

이상치 (판정에 영향 없음):
- p95 · p99 편차 약 20% (run3 p95 9,690.6ms) — E0 도 16% 대라 같은 성격(nginx round robin 쏠림)으로 본다. 기록 지표
- run1 parallel worker 평균 4.57 (다른 회차 4.90–4.95) — run1 RPS 는 다른 회차와 같다
- postgres CPU 가 한도 아래로 조금 내려갔다 (−3.7%p) — 동시 active 수는 같아 원본으로 설명되지 않는다

## 판정 대조

analyst 한 번 — 카드 · E2 결과 폴더 · E0 결과 폴더 경로만 넘겼다. 메인 세션은 같은 원본에서 따로 계산했다 (scratchpad 스크립트).

| 항목 | analyst | 메인 | 일치 |
|---|---|---|---|
| 유효성 | 유효 (전 항목 PASS) | 유효 | 일치 |
| 편차 RPS · p50 · 평균 | 0.44% · 4.27% · 0.50% | 같다 | 일치 |
| H 전제 (M1 · M2 · M3 · EXPLAIN · calls) | 유지 | 유지 | 일치 |
| R1 RPS 변화 | −5.46% · 안 겹침 → 효과 (악화) | −5.47% · 안 겹침 → 효과 (악화) | 일치 (반올림 차이 — 정밀값 −5.466%) |
| R2 평균 변화 | +5.87% · 안 겹침 → 효과 (악화) | +5.87% | 일치 |
| R3 p50 | +4.52% → 효과 없음 | 같다 | 일치 |
| H 판정 | 기각 (악화) | 기각 (악화) | 일치 |
| CPU 병목 유지 | 지지 | 지지 | 일치 |
| 누적 | 누적하지 않음 권고 | 누적하지 않음 제안 | 일치 |

다른 점과 해소:
1. R1 −5.46% vs −5.47% — 반올림. 정밀값 −5.466% (`k6_summary.json` 원값) → −5.47% 로 적는다
2. analyst 가 "`SHOW wal_buffers` 가 원본에 없다"고 짚음 — 카드가 notes 에 옮기라고 한 항목이고, 위 "함께 바뀐 설정"에 조회 SQL · 출력 · 시각을 남겼다
3. 요청당 CPU-ms(+3.8%)는 analyst 가 계산했고 메인이 같은 원본으로 확인했다 (CPU% × 10 / RPS)

## 계획 변경

1. **effective_cache_size 를 바꾸지 않았다** — 중간보고서 표 2 는 "shared_buffers 512MB, effective_cache_size 조정"이다
   - 이유: 실험 원칙 1(변수 하나). effective_cache_size 는 플래너 비용 추정만 바꿔 실행 계획이 달라지면 결과가 섞인다 (2026-11-18 사용자 결정, 계획서 §12 "E2 의 변수 수")
   - 결과: 실행 계획은 E0 와 같았다 (EXPLAIN 표)
2. **read 만 쟀다** — 표 4 E2 의 "쓰기 영향"은 "-" (2026-11-18 사용자 결정)
3. 카드와 다른 점: 없음 (smoke → 본 측정 순서, 명령, 판정 규칙 모두 카드대로)

## 누적 결정 (제안)

- **누적하지 않는다** — 개선 방향의 효과가 없고, 관측된 효과는 악화 방향이다. E4 의 기준 상태 = **E0 (`perf/bases/E0.list` 빈 목록)** 그대로
- 카드 누적 기준에 따라 H 기각이므로 이 세션은 `perf/bases/E2.list` 를 만들지 않고 보고서 `[오케] 결정 요청`으로 올린다
- 악화가 실제 효과인지 확인하려면 같은 시점에 E0 와 E2 를 다시 재는 방법이 있다 (예: E0 → E2 연달아, 또는 순서를 바꿔 한 번 더) — 판정 밖의 제안이고, 할지는 오케스트레이션 세션이 정한다
- 측정이 끝난 뒤 postgres 는 `PG_CONF=E2`(512MB) 상태로 남아 있다 — 다음 실험은 run_experiment 가 다시 만든다 (되돌리는 명령: `perf/README.md` §1-3)
- 확정은 오케스트레이션 세션이 한다
