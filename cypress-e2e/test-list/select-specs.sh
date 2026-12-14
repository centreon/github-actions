#!/usr/bin/env bash
# Decide which specs run: the features of an AI answer that are in the tag-filtered
# list, or every feature of that list when no answer names one of them.
set -euo pipefail

FEATURES_JSON="${FEATURES_JSON:-[]}"
AI_PRIMARY_RESPONSE="${AI_PRIMARY_RESPONSE:-}"
AI_FALLBACK_RESPONSE="${AI_FALLBACK_RESPONSE:-}"

# the AI may answer "/Login/01-login.feature": bring each entry to the
# "Login/01-login" form of the list, so that run finds the spec
select_features() {
  local payload="$1" selection dropped
  if [[ -z "${payload//[[:space:]]/}" ]]; then
    return 1
  fi
  if ! jq -e 'type=="array" and all(.[]; type=="string")' <<< "$payload" > /dev/null 2>&1; then
    echo "AI answer is not a JSON array of strings."
    return 1
  fi
  selection=$(jq -c --argjson available "$FEATURES_JSON" '
    map(sub("^/+"; "") | sub("\\.feature$"; ""))
    | reduce .[] as $feature ([]; if index([$feature]) then . else . + [$feature] end)
    | map(select(. as $feature | $available | index([$feature])))' <<< "$payload")
  dropped=$(jq -r --argjson available "$FEATURES_JSON" '
    map(sub("^/+"; "") | sub("\\.feature$"; ""))
    | map(select(. as $feature | $available | index([$feature]) | not))[]' <<< "$payload")
  if [[ -n "$dropped" ]]; then
    echo "AI answer names features that are not in the list, left out: ${dropped//$'\n'/, }"
  fi
  if [[ "$(jq 'length' <<< "$selection")" -eq 0 ]]; then
    echo "AI answer names none of the listed features."
    return 1
  fi
  SELECTION="$selection"
}

write_specs() {
  local decision="$1" specs="$2" has_features=false
  if [[ "$(jq 'length' <<< "$specs")" -gt 0 ]]; then
    has_features=true
  fi
  {
    echo "decision=${decision}"
    echo "has_features=${has_features}"
    echo "specs<<__SPECS_EOF__"
    jq -c . <<< "$specs"
    echo "__SPECS_EOF__"
  } >> "$GITHUB_OUTPUT"
}

SELECTION=""
for answer in "$AI_PRIMARY_RESPONSE" "$AI_FALLBACK_RESPONSE"; do
  if select_features "$answer"; then
    echo "::notice::E2E test selection decision: AI inference used."
    write_specs AI "$SELECTION"
    exit 0
  fi
done

write_specs FULL "$FEATURES_JSON"
