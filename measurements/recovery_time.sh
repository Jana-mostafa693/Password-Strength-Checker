#!/usr/bin/env bash
# Behaviour when the application is stopped: run a KILL command, then poll the URL and report
# whether the service went down and how long until it answered again.
#
# usage: measurements/recovery_time.sh "<kill command>" <url> [max seconds]
#
# Examples
#   Containers : measurements/recovery_time.sh "docker kill passcheck-app" http://localhost:8000/ready
#   VM         : measurements/recovery_time.sh "sudo systemctl kill -s SIGKILL passcheck" http://localhost/ready
#   Kubernetes : measurements/recovery_time.sh "kubectl delete pod <pod-name>" <service url>/ready
# Afterwards also record: is the data still there (SELECT count(*) FROM stats;)?
set -u
KILL="${1:?kill command}"; URL="${2:?url}"; MAX="${3:-90}"
bash -c "$KILL" >/dev/null 2>&1
t0=$(date +%s.%N); first_fail=""
while :; do
  now=$(date +%s.%N)
  if awk -v a="$t0" -v n="$now" -v m="$MAX" 'BEGIN{exit !(n-a>m)}'; then break; fi
  if curl -sf --max-time 1 "$URL" >/dev/null; then
    if [ -n "$first_fail" ]; then
      awk -v f="$first_fail" -v n="$now" 'BEGIN{printf "Service went down and recovered. Downtime: %.2f s\n", n-f}'; exit 0
    fi
  else
    [ -z "$first_fail" ] && first_fail="$now"
  fi
  sleep 0.1
done
if [ -z "$first_fail" ]; then echo "No failure observed within ${MAX}s (service kept answering)."
else echo "Service did NOT recover within ${MAX}s."; exit 1; fi
