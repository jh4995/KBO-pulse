#!/usr/bin/env bash
# E7b — read ① 동안 컨테이너 TCP 소켓 상태(/proc/net/sockstat)를 2초 간격으로 모은다 (수동 수집, 측정 경로 밖).
#
# 출처: perf/results/E7b/card.md "nginx 상태 교대 — 소켓 상태 확인" (S1 · 수집 위치 nginx + app-1 + app-2)
# run_experiment.sh 는 준비 중에 app-1 · app-2 를 재생성하고 nginx 를 재시작한다 — docker exec 가 끊기면 1초 뒤 다시 붙는다.
# 다시 붙을 때마다 '# reconnect <host UTC>' 줄을 남긴다. 컨테이너 안 루프는 /tmp/e7b_sockstat_stop 이 생기면 끝난다.
#
# 사용:
#   bash perf/analysis/E7b_sockstat_collect.sh start <출력 폴더> &  # 세 컨테이너 수집 시작 — stop 까지 끝나지 않는다 (run_experiment 전에)
#   bash perf/analysis/E7b_sockstat_collect.sh stop  <출력 폴더>   # 수집을 멈추고 sysctl 을 한 번 읽어 저장 (run_experiment 뒤에)
# 출력 (<출력 폴더> 아래):
#   sockstat_nginx.txt · sockstat_app1.txt · sockstat_app2.txt
#     '<UTC %FT%TZ>' 줄 다음에 /proc/net/sockstat 원문 (TCP: inuse · orphan · tw · alloc · mem)
#   sockstat_sysctl.txt  컨테이너마다 ip_local_port_range · tcp_max_tw_buckets · tcp_fin_timeout · tcp_tw_reuse
set -euo pipefail

CMD="${1:-}"
OUT="${2:-}"
if [ -z "$CMD" ] || [ -z "$OUT" ]; then
  echo "사용: $0 start|stop <출력 폴더>" >&2
  exit 2
fi

TARGETS="kbo-nginx:nginx kbo-app-1:app1 kbo-app-2:app2"
INNER='rm -f /tmp/e7b_sockstat_stop; while [ ! -f /tmp/e7b_sockstat_stop ]; do date -u +%FT%TZ; cat /proc/net/sockstat; sleep 2; done'

collect_one() {
  local c="$1" f="$2" stop_host="$3"
  while [ ! -f "$stop_host" ]; do
    printf '# reconnect %s\n' "$(date -u +%FT%TZ)" >> "$f"
    MSYS_NO_PATHCONV=1 docker exec "$c" sh -c "$INNER" >> "$f" 2>/dev/null || true
    [ -f "$stop_host" ] && break
    sleep 1
  done
}

case "$CMD" in
  start)
    mkdir -p "$OUT"
    rm -f "$OUT/.stop"
    for t in $TARGETS; do
      c="${t%%:*}"; n="${t##*:}"
      : > "$OUT/sockstat_$n.txt"
      collect_one "$c" "$OUT/sockstat_$n.txt" "$OUT/.stop" &
    done
    echo "수집 시작: $OUT — stop 이 올 때까지 기다린다 (백그라운드로 실행한다)"
    wait
    echo "수집 끝: $OUT"
    ;;
  stop)
    touch "$OUT/.stop"
    for t in $TARGETS; do
      c="${t%%:*}"
      MSYS_NO_PATHCONV=1 docker exec "$c" sh -c 'touch /tmp/e7b_sockstat_stop' || true
    done
    sleep 3
    {
      for t in $TARGETS; do
        c="${t%%:*}"
        echo "== $c $(date -u +%FT%TZ)"
        MSYS_NO_PATHCONV=1 docker exec "$c" sh -c 'for k in ip_local_port_range tcp_max_tw_buckets tcp_fin_timeout tcp_tw_reuse; do printf "%s " $k; cat /proc/sys/net/ipv4/$k; done' | tr '\t' ' '
      done
    } > "$OUT/sockstat_sysctl.txt"
    rm -f "$OUT/.stop"
    echo "수집 종료: $OUT"
    ;;
  *)
    echo "알 수 없는 명령: $CMD" >&2
    exit 2
    ;;
esac
