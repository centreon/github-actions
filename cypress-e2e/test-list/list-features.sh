#!/usr/bin/env bash
# List the features of a suite that match the tag expression, as a JSON array of
# paths under the feature directory, without the .feature extension.
set -euo pipefail

MODULE_NAME="${MODULE_NAME:-}"
FEATURE_DIRECTORY="${FEATURE_DIRECTORY:-}"
TAGS_INPUT="${TAGS_INPUT:-}"

if [[ -z "$MODULE_NAME" || -z "$FEATURE_DIRECTORY" ]]; then
  echo "::error::MODULE_NAME and FEATURE_DIRECTORY are required"
  exit 1
fi

# "not @a and @b" becomes the cucumber CLI options: --tags ~@a --tags @b
cucumber_tags=()
if [[ -n "$TAGS_INPUT" ]]; then
  while IFS= read -r raw_tag; do
    raw_tag="${raw_tag#"${raw_tag%%[![:space:]]*}"}"
    raw_tag="${raw_tag%"${raw_tag##*[![:space:]]}"}"
    if [[ "$raw_tag" == not\ * ]]; then
      cucumber_tags+=(--tags "~${raw_tag#not }")
    elif [[ -n "$raw_tag" ]]; then
      cucumber_tags+=(--tags "$raw_tag")
    fi
  done <<< "${TAGS_INPUT// and /$'\n'}"
fi

tags="${TAGS_INPUT//not /'~'}"
tags="${tags// and /'&&'}"

cd "$MODULE_NAME"

features_json=$(cucumber "$FEATURE_DIRECTORY" "${cucumber_tags[@]}" -f json \
  | jq -r '.[].uri' \
  | sed -e "s#^${FEATURE_DIRECTORY}/##" -e 's#\.feature$##' \
  | sort -u \
  | jq -R -s -c 'split("\n") | map(select(length>0))')

echo "Features matching '${TAGS_INPUT}': ${features_json}"
echo "features_json=${features_json}" >> "$GITHUB_OUTPUT"
echo "tags=${tags}" >> "$GITHUB_OUTPUT"
