#!/bin/sh
# Runs the cloud services on this computer with a stand-in for Google, and checks storage, invites and Recently
# Deleted. Needs Node.js. Nothing is sent to Cloudflare or Google.
set -eu
cd "$(dirname "$0")/.."
(cd Cloud && npm run check && npm run build)
root=$PWD
scratch=$(mktemp -d "${TMPDIR:-/tmp}/screens-cloud-service.XXXXXX")
cloud_port=8797
google_port=8798
cloud=
python3 Tests/Cloud/stand_in_google.py "$google_port" &
google=$!
stop_cloud() { if [ -n "$cloud" ]; then pkill -P "$cloud" 2>/dev/null || true; kill "$cloud" 2>/dev/null || true; wait "$cloud" 2>/dev/null || true; cloud=; fi; }
trap 'stop_cloud; kill "$google" 2>/dev/null || true; rm -rf "$scratch"' EXIT

# Part one runs without Cloudflare storage, as a new setup does; part two adds the bucket, as the Mac app does.
run_part() {
    part=$1
    mkdir -p "$scratch/$part"
    if [ "$part" = new-setup ]; then bucket='/"r2_buckets"/d'; else bucket=''; fi
    sed -e "s|\.\./Apple|$root/Apple|" -e "$bucket" Cloud/wrangler.jsonc > "$scratch/$part/wrangler.jsonc"
    npx --yes wrangler dev --config "$scratch/$part/wrangler.jsonc" --port "$cloud_port" --persist-to "$scratch/state" --show-interactive-dev-session=false \
        --var SETUP_KEY:local-key --var "GOOGLE_TEST_ORIGIN:http://127.0.0.1:$google_port" > "$scratch/cloud.log" 2>&1 &
    cloud=$!
    tries=0
    until curl -sf "http://127.0.0.1:$cloud_port/api/version" > /dev/null; do
        tries=$((tries + 1))
        if [ "$tries" -gt 60 ]; then cat "$scratch/cloud.log"; echo "The cloud services did not start."; exit 1; fi
        sleep 1
    done
    python3 Tests/Cloud/cloud_service_checks.py "http://127.0.0.1:$cloud_port" "http://127.0.0.1:$google_port" "$part" "$scratch/saved.json" || { tail -30 "$scratch/cloud.log"; exit 1; }
    stop_cloud
    while curl -s "http://127.0.0.1:$cloud_port/api/version" > /dev/null; do sleep 1; done
}
run_part new-setup
run_part switching
