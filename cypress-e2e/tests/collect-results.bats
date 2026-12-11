#!/usr/bin/env bats
# Retries, cucumber report names and container startup check of one feature.

setup() {
  SCRIPT="${BATS_TEST_DIRNAME}/../run/collect-results.sh"
  SUITE="${BATS_TEST_TMPDIR}/suite"
  RESULTS="${SUITE}/results"
  mkdir -p "$SUITE"
}

collect() {
  run env -i PATH="$PATH" WORKING_DIRECTORY="$SUITE" FEATURE_SLUG="Group-01-a" "$@" "$SCRIPT"
}

@test "creates the report directories of a feature that wrote nothing" {
  collect
  [ "$status" -eq 0 ]
  [ -d "${RESULTS}/reports" ]
  [ -d "${RESULTS}/cucumber-logs" ]
}

@test "warns about each retried test and moves retries.json to the reports" {
  mkdir -p "$RESULTS"
  echo '{"Login with a user": 2, "Edit a host": 1}' > "${RESULTS}/retries.json"
  collect
  [ "$status" -eq 0 ]
  [[ "$output" == *"::warning::Following test was retried during execution: Login with a user (retries: 2)"* ]]
  [[ "$output" == *"::warning::Following test was retried during execution: Edit a host (retries: 1)"* ]]
  [ ! -e "${RESULTS}/retries.json" ]
  [ -f "${RESULTS}/reports/Group-01-a-retries.json" ]
}

@test "prefixes both cucumber report names with the feature" {
  mkdir -p "${RESULTS}/cucumber-logs"
  echo '[]' > "${RESULTS}/cucumber-logs/report.json"
  echo '[]' > "${RESULTS}/cucumber-logs/cucumber-report.json"
  collect
  [ "$status" -eq 0 ]
  [ -f "${RESULTS}/cucumber-logs/Group-01-a-report.json" ]
  [ -f "${RESULTS}/cucumber-logs/Group-01-a-cucumber-report.json" ]
  [ ! -e "${RESULTS}/cucumber-logs/report.json" ]
  [ ! -e "${RESULTS}/cucumber-logs/cucumber-report.json" ]
}

@test "fails when the containers did not start, after collecting the reports" {
  mkdir -p "${RESULTS}/cucumber-logs"
  echo '[]' > "${RESULTS}/cucumber-logs/report.json"
  printf 'web container exited\nstack\n' > "${RESULTS}/containers-startup-failed"
  collect
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::The e2e containers failed to start: web container exited"* ]]
  [ -f "${RESULTS}/cucumber-logs/Group-01-a-report.json" ]
}

@test "refuses to run without a feature slug" {
  run env -i PATH="$PATH" WORKING_DIRECTORY="$SUITE" "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::WORKING_DIRECTORY and FEATURE_SLUG are required"* ]]
}
