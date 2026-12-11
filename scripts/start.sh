#!/usr/bin/env bash
# Composes the gateway and keeps the subgraphs and the gateway running until Ctrl+C,
# so the operations can be sent by hand (GraphQL IDE: http://localhost:5100/graphql).
# Usage: scripts/start.sh <new-style|old-style> [Subgraph...]   (default: Catalog Reviews)
# old-style also has the subgraph Assistance.
set -uo pipefail
cd "$(dirname "$0")/.."
export HC_VERSION="${HC_VERSION:-16.7.7}"
STYLE="${1:?usage: start.sh <new-style|old-style> [Subgraph...]}"; shift
SUBGRAPHS=("$@")
[ ${#SUBGRAPHS[@]} -eq 0 ] && SUBGRAPHS=(Catalog Reviews)
LOGS=".logs"
mkdir -p "$LOGS"
pids=()
trap 'kill "${pids[@]}" 2>/dev/null' EXIT

port() { case "$1" in Catalog) echo 5101 ;; Reviews) echo 5102 ;; Assistance) echo 5103 ;; esac; }
start() { # project-dir port
  (cd "$1" && exec dotnet run --no-build --no-launch-profile --urls "http://localhost:$2") \
    >"$LOGS/$(basename "$1").log" 2>&1 &
  pids+=($!)
}
wait_for() { until curl -s -o /dev/null "http://localhost:$1/graphql?query=%7B__typename%7D"; do sleep 0.5; done; }

echo "Building and composing ($STYLE: ${SUBGRAPHS[*]}, Hot Chocolate $HC_VERSION) ..."
./scripts/compose.sh "$STYLE" "${SUBGRAPHS[@]}" >/dev/null || { echo "build/compose failed"; exit 1; }

for p in "${SUBGRAPHS[@]}"; do start "src/$STYLE/$p" "$(port "$p")"; done
start src/Gateway 5100
for p in "${SUBGRAPHS[@]}"; do wait_for "$(port "$p")"; done
wait_for 5100

echo
echo "Gateway (GraphQL IDE):  http://localhost:5100/graphql"
for p in "${SUBGRAPHS[@]}"; do printf '%-23s http://localhost:%s/graphql\n' "$p:" "$(port "$p")"; done
echo "Operations:             operations/$STYLE/"
echo "Logs:                   $LOGS/"
echo
echo "Ctrl+C stops everything."
wait
