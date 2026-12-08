#!/usr/bin/env bash
# Find the JUnit reports and merge them with merge-junit.js.
set -euo pipefail

REPORT_PATH="${REPORT_PATH:-}"
PATTERN="${PATTERN:-*-junit.xml}"
OUTPUT_FILE="${OUTPUT_FILE:-merged-junit.xml}"

if [[ -z "$REPORT_PATH" ]]; then
  echo "::error::REPORT_PATH is required"
  exit 1
fi

mapfile -t files < <(find "$REPORT_PATH" -type f -name "$PATTERN" | sort)
if ((${#files[@]} == 0)); then
  echo "::error::No file matching '${PATTERN}' in ${REPORT_PATH}"
  exit 1
fi

node "$(dirname "${BASH_SOURCE[0]}")/merge-junit.js" "$OUTPUT_FILE" "${files[@]}"
echo "file=${OUTPUT_FILE}" >> "$GITHUB_OUTPUT"
