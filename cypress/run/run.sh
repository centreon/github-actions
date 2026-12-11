#!/usr/bin/env bash
# Run one feature of an e2e suite with `pnpm run cypress:run`, under a timeout so
# that the next steps still collect and upload the reports of a hung feature.
set -euo pipefail

WORKING_DIRECTORY="${WORKING_DIRECTORY:-}"
SPEC="${SPEC:-}"
BROWSER="${BROWSER:-electron}"
TEST_TAGS="${TEST_TAGS:-}"
TIMEOUT_MINUTES="${TIMEOUT_MINUTES:-30}"

if [[ -z "$WORKING_DIRECTORY" || -z "$SPEC" ]]; then
  echo "::error::WORKING_DIRECTORY and SPEC are required"
  exit 1
fi
if [[ ! "$TIMEOUT_MINUTES" =~ ^[1-9][0-9]*$ ]]; then
  echo "::error::timeout_minutes must be a positive number of minutes, got '${TIMEOUT_MINUTES}'"
  exit 1
fi

args=(run cypress:run --browser "$BROWSER" --spec "$SPEC")
# without tags, the suite's own default (its package.json script) applies
if [[ -n "$TEST_TAGS" ]]; then
  args+=(--env "tags=${TEST_TAGS}" --expose "tags=${TEST_TAGS}")
fi

cd "$WORKING_DIRECTORY"
mkdir -p results/cucumber-logs

status=0
timeout --kill-after=1m "${TIMEOUT_MINUTES}m" pnpm "${args[@]}" || status=$?

if ((status == 124)); then
  echo "::error::Cypress was stopped after ${TIMEOUT_MINUTES} minutes on ${SPEC}"
fi
exit "$status"
