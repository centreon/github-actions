#!/usr/bin/env bash
# Tell whether SHA may still promote the tags of GUARD_REF: true when it is
# the head of GUARD_REF, or when the newer commits touch none of GUARD_PATHS.
# Env: GITHUB_TOKEN, REPOSITORY, SHA, GUARD_REF, GUARD_PATHS, GITHUB_OUTPUT.
set -euo pipefail

GITHUB_TOKEN="${GITHUB_TOKEN:-}"
REPOSITORY="${REPOSITORY:-}"
SHA="${SHA:-}"
GUARD_REF="${GUARD_REF:-}"
GUARD_PATHS="${GUARD_PATHS:-}"

compare=$(curl -fsSL --retry 3 --retry-all-errors \
  -H "Accept: application/vnd.github+json" \
  -H "Authorization: Bearer $GITHUB_TOKEN" \
  "https://api.github.com/repos/${REPOSITORY}/compare/${SHA}...${GUARD_REF}")
status=$(jq -r '.status' <<< "$compare")
head_sha=$(jq -r '.commits[-1].sha // ""' <<< "$compare")
mapfile -t patterns < <(grep -v '^[[:space:]]*$' <<< "$GUARD_PATHS" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
is_head=false
if [[ "$status" == "identical" ]]; then
  is_head=true
elif [[ "$status" == "ahead" ]]; then
  files_count=$(jq '.files | length' <<< "$compare")
  if [[ "$files_count" -ge 300 ]]; then
    echo "::notice::$GUARD_REF moved by $files_count+ files since $SHA: its tags are left to the next run."
  else
    blocking=""
    while IFS= read -r file; do
      for pattern in "${patterns[@]}"; do
        # shellcheck disable=SC2053 # unquoted: glob match, like a case pattern
        if [[ "$file" == $pattern ]]; then
          blocking="$file"
          break 2
        fi
      done
    done < <(jq -r '.files[].filename' <<< "$compare")
    if [[ -z "$blocking" ]]; then
      is_head=true
      echo "::notice::$GUARD_REF moved to $head_sha without changes to the image paths: promoting $SHA."
    else
      echo "::notice::$GUARD_REF moved to $head_sha with image path changes ($blocking): its tags are left to the newer run."
    fi
  fi
else
  echo "::notice::$SHA is $status compared to $GUARD_REF: its tags are not promoted."
fi
echo "is_head=$is_head" >> "$GITHUB_OUTPUT"
