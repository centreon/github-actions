#!/usr/bin/env bash
# Merge the mochawesome reports and the retries of every feature of a run into
# mochawesome.json and retries.json, in the current directory.
set -euo pipefail

REPORTS_DIRECTORY="${REPORTS_DIRECTORY:-}"
# renovate: datasource=npm depName=mochawesome-merge
MOCHAWESOME_MERGE_VERSION="5.1.1"

if [[ -z "$REPORTS_DIRECTORY" ]]; then
  echo "::error::REPORTS_DIRECTORY is required"
  exit 1
fi

npx --yes "mochawesome-merge@${MOCHAWESOME_MERGE_VERSION}" "${REPORTS_DIRECTORY}/**/*-report.json" > mochawesome.json

shopt -s nullglob
retries=("${REPORTS_DIRECTORY}"/*retries.json)
if ((${#retries[@]} > 0)); then
  jq -s add "${retries[@]}" > retries.json
else
  echo "{}" > retries.json
fi
