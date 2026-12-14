#!/usr/bin/env bash
# Report the retried tests of a run: one warning holding the JSON, which metrics
# collection reads, and a table in the job summary.
set -euo pipefail

RETRIES_FILE="${RETRIES_FILE:-retries.json}"
GITHUB_STEP_SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/null}"

count=$(jq 'length' "$RETRIES_FILE")
if ((count == 0)); then
  exit 0
fi

# same escaping as core.warning: the JSON keeps its lines in the annotation
body=$(jq . "$RETRIES_FILE")
body="${body//'%'/%25}"
body="${body//$'\r'/%0D}"
body="${body//$'\n'/%0A}"
echo "::warning title=${count} tests were retried during execution::${body}"

{
  echo "## Retries Summary"
  echo
  echo "| Feature | Scenario | Retries |"
  echo "| --- | --- | --- |"
  jq -r 'to_entries[]
    | (.key | gsub("\\|"; "\\|") | split(">")) as $parts
    | "| \($parts[0]) | \($parts[1:] | join(">")) | \(.value) |"' "$RETRIES_FILE"
  echo
  echo "<details><summary>Content of ${RETRIES_FILE}</summary>"
  echo
  echo '```json'
  jq . "$RETRIES_FILE"
  echo '```'
  echo
  echo "</details>"
} >> "$GITHUB_STEP_SUMMARY"
