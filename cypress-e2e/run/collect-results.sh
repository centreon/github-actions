#!/usr/bin/env bash
# Prepare the results of one feature for upload, then fail if its containers did
# not start: a startup failure in a before() hook can leave the spec reported as
# passing.
set -euo pipefail

WORKING_DIRECTORY="${WORKING_DIRECTORY:-}"
FEATURE_SLUG="${FEATURE_SLUG:-}"

if [[ -z "$WORKING_DIRECTORY" || -z "$FEATURE_SLUG" ]]; then
  echo "::error::WORKING_DIRECTORY and FEATURE_SLUG are required"
  exit 1
fi

results="${WORKING_DIRECTORY}/results"
mkdir -p "${results}/reports" "${results}/cucumber-logs"

retries="${results}/retries.json"
if [[ -f "$retries" ]]; then
  jq -r 'to_entries[] | "\(.key)\t\(.value)"' "$retries" | while IFS=$'\t' read -r test count; do
    echo "::warning::Following test was retried during execution: ${test} (retries: ${count})"
  done
  mv "$retries" "${results}/reports/${FEATURE_SLUG}-retries.json"
fi

# the cucumber preprocessor always writes the same file name: without the feature
# in it, the reports of the matrix would overwrite each other once merged
for report in report.json cucumber-report.json; do
  if [[ -f "${results}/cucumber-logs/${report}" ]]; then
    mv "${results}/cucumber-logs/${report}" "${results}/cucumber-logs/${FEATURE_SLUG}-${report}"
  fi
done

marker="${results}/containers-startup-failed"
if [[ -f "$marker" ]]; then
  echo "::error::The e2e containers failed to start: $(head -n 1 "$marker")"
  exit 1
fi
