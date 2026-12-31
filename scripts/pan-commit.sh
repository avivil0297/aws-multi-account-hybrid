#!/usr/bin/env bash
# Commit the PAN-OS candidate config via the XML API and wait for the job result.
# Env: PAN_HOST (mgmt IP), PANOS_API_KEY. Idempotent: "no changes" exits 0.
set -euo pipefail
: "${PAN_HOST:?PAN_HOST not set}" "${PANOS_API_KEY:?PANOS_API_KEY not set (run via make)}"

api() { curl -sk --fail --max-time 60 -G "https://${PAN_HOST}/api/" -H "X-PAN-KEY: ${PANOS_API_KEY}" "$@"; }

resp=$(api --data-urlencode "type=commit" --data-urlencode "cmd=<commit></commit>") \
  || { echo "PAN commit: API call to ${PAN_HOST} failed - check mgmt SG/admin_cidrs and the API key" >&2; exit 1; }

if grep -qi "no changes to commit" <<<"$resp"; then
  echo "PAN commit: nothing to commit"; exit 0
fi

job=$(grep -o '<job>[0-9]*</job>' <<<"$resp" | grep -o '[0-9]*' | head -1 || true)
[[ -n "$job" ]] || { echo "PAN commit did not start: $resp" >&2; exit 1; }
echo "PAN commit: job $job started"

for _ in $(seq 1 60); do
  st=$(api --data-urlencode "type=op" --data-urlencode "cmd=<show><jobs><id>${job}</id></jobs></show>")
  status=$(grep -o '<status>[A-Z]*</status>' <<<"$st" | head -1 | sed 's/<[^>]*>//g')
  if [[ "$status" == "FIN" ]]; then
    result=$(grep -o '<result>[A-Z]*</result>' <<<"$st" | head -1 | sed 's/<[^>]*>//g')
    if [[ "$result" == "OK" ]]; then echo "PAN commit: job $job OK"; exit 0; fi
    echo "PAN commit: job $job FAILED" >&2; echo "$st" >&2; exit 1
  fi
  sleep 10
done
echo "PAN commit: timed out waiting for job $job" >&2; exit 1
