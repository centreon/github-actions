#!/usr/bin/env bash
set -euo pipefail

# Checks the requested stability and prints the one the delivery targets.
STABILITY="${STABILITY:-}"
DELIVERY_TYPE="${DELIVERY_TYPE:-standard}"
REPUBLISH_TO_STABLE="${REPUBLISH_TO_STABLE:-false}"

if [[ "${REPUBLISH_TO_STABLE}" == "true" ]]; then
  # stable is otherwise only fed by a promotion: a republication is an explicit choice
  if [[ "${STABILITY}" != "testing" || "${DELIVERY_TYPE}" == "feature" ]]; then
    echo "::error::republish_to_stable needs a testing delivery that is not a feature one (got stability '${STABILITY}', delivery type '${DELIVERY_TYPE}')"
    exit 1
  fi
  STABILITY="stable"
elif [[ "${DELIVERY_TYPE}" != "feature" && "${STABILITY}" != "testing" && "${STABILITY}" != "unstable" ]]; then
  echo "::error::stability must be one of: testing, unstable (got '${STABILITY}')"
  exit 1
fi

echo "stability=${STABILITY}" >> "${GITHUB_OUTPUT}"
