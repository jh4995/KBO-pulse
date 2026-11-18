# 표 4 진행판 — 3단계 비교 (실측값)

계획 정본: `.claude/db-tuning-plan.md` §7 표 4. 실험이 끝날 때마다 해당 행을 실측값으로 채운다 (experiment-protocol §7).
값은 세 회차 중앙값이고, 괄호 안은 [최소, 최대]다. 칸마다 출처는 `<ID>/notes.md` 다.

비교 축:
- 읽기 성능: read 400 VU, 랭킹 RPS · p50/p95
- 실시간 반영: mixed, 투표 뒤 랭킹 반영 지연
- 쓰기 영향: mixed, 투표 p50/p95 · 락 대기
- 버퍼 적중률: 랭킹 pgss 행의 hit / (hit + read)

| 단계 | 읽기 성능 | 실시간 반영 | 쓰기 영향 | 버퍼 적중률 | 출처 |
|---|---|---|---|---|---|
| E0 기준 | RPS 58.79 [58.64, 59.05] · p50 6,700.9ms [6,700.9, 6,701.3] · p95 8,084.6ms [7,799.5, 9,102.8] · 실패율 0 | 즉시 — `lag_request_ms` 평균 0.017–0.025 · 최대 1ms, 120/120 첫 폴링 반영 | 투표 p50 3.194ms [3.182, 3.243] · p95 4.880ms [4.850, 19.978 (run2 꼬리 지연)] · 락 대기 0 (1초 샘플) | read 100% × 3 · mixed 100% × 3 (shared_blks_read 0) | `E0/notes.md` (read `20261118T013340Z`, mixed `20261118T011708Z`) |
| E2 shared_buffers | | 즉시 | - | | |
| E4 인덱스 | | 즉시 | | | |
| E7a Materialized View | | | - | - | |
| E7b 집계 테이블 + 트리거 | | 즉시 | | - | |
| Redis 사용 | | | | - | |

E0 보충:
- postgres 사용량
  - read: CPU 200.4%, 메모리 150.1MiB
  - mixed: CPU 121.4%, 메모리 65.9MiB
- 3회 편차
  - read: RPS 0.70% · p50 0.01%
  - mixed: 투표 p50 1.89% · 랭킹 p50 2.26%
- read RPS 는 `http_reqs.rate` (count / 약 126.8초 — 첫 연결 시차 구간 포함)다
- read 첫 실행 `20261118T010836Z` 는 p50 편차 17.6% 로 무효다
  - 원인: nginx round robin 에서 두 app 대기열이 쏠렸다
  - 원인은 그대로 둔 채 재측정했다 — `E0/notes.md` "무효 실행"
- H1 (1학기 원인 가설의 전제) 지지
  - 랭킹 조회는 shared_buffers 밖에서 읽지 않았고 BlockIO 읽기는 0B 였다
  - postgres CPU 는 한도에 붙어 있었다 (`E0/notes.md` "가설 판정")
