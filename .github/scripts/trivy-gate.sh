#!/usr/bin/env bash
# Fail on CRITICAL findings in a Trivy JSON report, minus reviewed exceptions.
#
# Replaces the second Trivy invocation each target used to need: scans now run
# once, emit the full HIGH/CRITICAL report, and this gate reads that report.
# The exception list is applied here and never to the scan, so the retained
# report artifacts still list every finding (the property .github/trivy/
# image-critical.ignore documents in its own header).
set -euo pipefail

report=$1
ignore=${2:-}

allow='[]'
if [[ -n "$ignore" ]]; then
  if [[ ! -f "$ignore" ]]; then
    echo "::error::Exception file not found: $ignore"
    exit 1
  fi
  allow=$({ grep -oE '^CVE-[0-9]{4}-[0-9]+' "$ignore" || true; } | jq -Rn '[inputs]')
fi

blocking=$(jq -r --argjson allow "$allow" '
  [ (.Results // [])[]
    | (.Vulnerabilities // [])[]
    | select(.Severity == "CRITICAL")
    | select(.VulnerabilityID as $id | $allow | index($id) | not)
    | "\(.VulnerabilityID)\t\(.PkgName)\t\(.InstalledVersion // "n/a")"
  ] | unique | .[]' "$report")

if [[ -n "$blocking" ]]; then
  echo "::error::Blocking CRITICAL vulnerabilities in $report"
  printf 'CVE\tPACKAGE\tINSTALLED\n%s\n' "$blocking"
  exit 1
fi

echo "No blocking CRITICAL vulnerabilities in $report ($(jq 'length' <<<"$allow") reviewed exception(s) applied)."
