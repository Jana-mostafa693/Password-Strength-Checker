#!/usr/bin/env bash
# Time-to-ready: seconds from the START command until the first successful HTTP 200 from the URL.
# Same definition for every deployment model, so the numbers can be compared.
#
# usage: measurements/ready_time.sh "<stop command>" "<start command>" <ready url> [runs]
#
# Examples
#  Containers:
#    measurements/ready_time.sh \
#      "docker compose --env-file docker/.env -f docker/docker-compose.yml down" \
#      "docker compose --env-file docker/.env -f docker/docker-compose.yml up -d" \
#      http://localhost:8000/ready 5
#  VM (service restart; for a full boot time, time a reboot by hand instead):
#    measurements/ready_time.sh "sudo systemctl stop passcheck" "sudo systemctl start passcheck" http://localhost/ready 5
set -u
STOP="${1:?stop command}"; START="${2:?start command}"; URL="${3:?ready url}"; RUNS="${4:-3}"
TIMEOUT="${TIMEOUT:-180}"
times=()
for i in $(seq 1 "$RUNS"); do
  bash -c "$STOP" >/dev/null 2>&1 || true
  sleep 2
  s=$(date +%s.%N)
  bash -c "$START" >/dev/null 2>&1
  until curl -sf --max-time 2 "$URL" >/dev/null; do
    sleep 0.2
    n=$(date +%s.%N)
    if awk -v s="$s" -v n="$n" -v t="$TIMEOUT" 'BEGIN{exit !(n-s>t)}'; then echo "run $i: timeout after ${TIMEOUT}s"; exit 1; fi
  done
  e=$(date +%s.%N)
  t=$(awk -v s="$s" -v e="$e" 'BEGIN{printf "%.2f", e-s}')
  echo "run $i: ${t} s"; times+=("$t")
done
printf '%s\n' "${times[@]}" | awk '{s+=$1; if(min==""||$1<min)min=$1; if($1>max)max=$1}
  END{printf "mean %.2f s | min %.2f s | max %.2f s | n=%d\n", s/NR, min, max, NR}'
