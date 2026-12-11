#!/usr/bin/env bash
# Decide which specs run: the AI selection when one of the answers is a usable list
# of existing features, every feature otherwise.
set -euo pipefail

MODULE_NAME="${MODULE_NAME:-}"
FEATURE_DIRECTORY="${FEATURE_DIRECTORY:-}"
FEATURES_JSON="${FEATURES_JSON:-[]}"
AI_PRIMARY_RESPONSE="${AI_PRIMARY_RESPONSE:-}"
AI_FALLBACK_RESPONSE="${AI_FALLBACK_RESPONSE:-}"

base_dir="${MODULE_NAME}/${FEATURE_DIRECTORY#"${FEATURE_DIRECTORY%%[!/]*}"}"

is_usable() {
  local payload="$1" feature
  if [[ -z "${payload//[[:space:]]/}" ]]; then
    return 1
  fi
  if ! jq -e 'type=="array" and length>0 and all(.[]; type=="string")' <<< "$payload" > /dev/null 2>&1; then
    echo "AI answer is not a non-empty JSON array of strings."
    return 1
  fi
  while read -r feature; do
    feature="${feature#/}"
    [[ "$feature" == *.feature ]] || feature="${feature}.feature"
    if [[ ! -e "${base_dir}/${feature}" ]]; then
      echo "AI answer names a feature that does not exist: ${feature}"
      return 1
    fi
  done < <(jq -r '.[]' <<< "$payload")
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

for answer in "$AI_PRIMARY_RESPONSE" "$AI_FALLBACK_RESPONSE"; do
  if is_usable "$answer"; then
    echo "::notice::E2E test selection decision: AI inference used."
    write_specs AI "$answer"
    exit 0
  fi
done

write_specs FULL "$FEATURES_JSON"
