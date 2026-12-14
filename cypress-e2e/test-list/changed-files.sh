#!/usr/bin/env bash
# Turn the space-separated list of changed files into a JSON array.
set -euo pipefail

ALL_CHANGED_FILES="${ALL_CHANGED_FILES:-}"

if [[ -z "$ALL_CHANGED_FILES" ]]; then
  echo "changed=false" >> "$GITHUB_OUTPUT"
  echo "changed_files_json=[]" >> "$GITHUB_OUTPUT"
  exit 0
fi

changed_json=$(printf '%s' "$ALL_CHANGED_FILES" \
  | tr ' ' '\n' \
  | jq -R -s -c 'split("\n") | map(select(length>0))')

echo "changed=true" >> "$GITHUB_OUTPUT"
echo "changed_files_json=${changed_json}" >> "$GITHUB_OUTPUT"
