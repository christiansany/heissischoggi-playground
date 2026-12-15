#!/usr/bin/env bash
# Runs the operations against the two gateways started by the Aspire AppHost and
# writes the outcome to results/<HC_VERSION>/<composition>/.
#   compositions: catalog-only (control), catalog+reviews
set -uo pipefail
cd "$(dirname "$0")/.."
export HC_VERSION="${HC_VERSION:-16.7.7}"
for port in 5100 5110; do
  curl -fsS --connect-timeout 2 --max-time 5 -o /dev/null \
    "http://localhost:$port/graphql?query=%7B__typename%7D" \
    || { echo "Start the Aspire AppHost first: dotnet run --project src/AppHost"; exit 1; }
done

run_composition() { # label port archive
  local label="$1" port="$2" archive="$3"
  local out="results/$HC_VERSION/$label"
  mkdir -p "$out"; rm -f "$out"/*
  unzip -p "src/Gateway/$archive" 'gateway/*/gateway.graphqls' > "$out/gateway.graphqls" \
    || { echo "Could not read the Aspire-composed archive: $archive"; exit 1; }

  {
    echo "HotChocolate $HC_VERSION, composition: $label"
    printf '%-26s %-5s %s\n' "operation" "http" "result"
    for file in operations/*.graphql; do
      name="$(basename "$file" .graphql)"
      status="$(jq -Rs '{query: .}' "$file" | curl -s -o "$out/$name.response.txt" -w '%{http_code}' \
        "http://localhost:$port/graphql" \
        -H 'Content-Type: application/json' \
        -H 'Accept: multipart/mixed; incrementalSpec=v0.2, application/json' \
        -H 'Fusion-Operation-Plan: 1' \
        --data-binary @-)"
      result="$(grep '^{' "$out/$name.response.txt" | jq -rs \
        'if any(.[]; .errors) then "ERROR: " + ([.[] | .errors // [] | .[] | (.extensions.exception.message // .message)] | first)
         elif length > 1 then "ok, \(length) parts (deferred)" else "ok, single response" end')"
      printf '%-26s %-5s %s\n' "$name" "$status" "$result"

      # The plan is in `extensions.fusion.operationPlan` of the first JSON payload.
      grep -m1 '^{' "$out/$name.response.txt" \
        | jq -e '.extensions.fusion.operationPlan' >"$out/$name.plan.json" 2>/dev/null \
        || rm -f "$out/$name.plan.json"
    done
  } | tee "$out/summary.txt"
  echo
}

run_composition catalog-only 5110 catalog-only.far
run_composition catalog+reviews 5100 gateway.far

./scripts/report.sh
