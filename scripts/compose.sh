#!/usr/bin/env bash
# Builds everything, exports the subgraph schemas and composes
# src/Gateway/gateway.far.
# Usage: scripts/compose.sh [Subgraph...]   (default: Catalog Reviews)
set -euo pipefail
cd "$(dirname "$0")/.."
HC_VERSION="${HC_VERSION:-16.7.7}"
SUBGRAPHS=("$@")
[ ${#SUBGRAPHS[@]} -eq 0 ] && SUBGRAPHS=(Catalog Reviews)

dotnet tool restore >/dev/null
for dir in src/Catalog src/Reviews src/Gateway; do
  dotnet build "$dir" -p:HotChocolateVersion="$HC_VERSION" -v q --nologo >/dev/null
done

port() { case "$1" in Catalog) echo 5101 ;; Reviews) echo 5102 ;; esac; }
compose_args=()
for dir in src/Catalog src/Reviews; do
  dir="${dir%/}"; p="$(basename "$dir")"
  (cd "$dir" && dotnet run --no-build -- schema export >/dev/null)

  # `schema export` always writes port 5000; point the subgraph at its real port.
  filter='.transports.http.url = "http://localhost:\($port)/graphql"'
  jq --arg port "$(port "$p")" "$filter" "$dir/schema-settings.json" > "$dir/schema-settings.json.tmp"
  mv "$dir/schema-settings.json.tmp" "$dir/schema-settings.json"
done
for p in "${SUBGRAPHS[@]}"; do compose_args+=(-f "src/$p/schema.graphqls"); done

rm -f src/Gateway/gateway.far
dotnet nitro fusion compose "${compose_args[@]}" -a src/Gateway/gateway.far

# Keep a readable copy of the composed execution schema next to the archive.
unzip -p src/Gateway/gateway.far 'gateway/*/gateway.graphqls' > src/Gateway/gateway.graphqls
