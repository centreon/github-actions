#!/usr/bin/env bats
# Gherkin sync against a local stand-in of Xray.

load fixture

setup() {
  FEATURES="${BATS_TEST_TMPDIR}/features"
  mkdir -p "$FEATURES"
  cat > "${FEATURES}/a.feature" <<'FEATURE'
Feature: Placeholder feature

  @MON-1
  Scenario: Known scenario
    Given a user
    Then it works

  @MON-999
  Scenario: Scenario tagged with a deleted key
    Given nothing
FEATURE
}

teardown() {
  stop_server
}

sync() {
  run env -i PATH="$PATH" XRAY_GRAPHQL_URL="$XRAY_GRAPHQL_URL" XRAY_TOKEN=placeholder FEATURES_DIR="$FEATURES" \
    "$@" node "${PACKAGE}/sync-gherkin/sync-gherkin.js"
}

@test "a deleted key does not stop the sync of the others" {
  rejected='[200, {"errors": [{"message": "An issue with key MON-999 does not exist"}]}]'
  known='[200, {"data": {"getTests": {"total": 1, "results": [{"issueId": "1", "gherkin": "Given a user\nThen it works", "testType": {"kind": "Gherkin", "name": "Cucumber"}, "jira": {"key": "MON-1"}}]}}}]'
  serve "[${rejected}, ${known}, ${rejected}, ${rejected}, ${rejected}]"
  sync DRY_RUN=true
  [ "$status" -eq 0 ]
  [[ "$output" == *"MON-999: not found in Jira, skipped"* ]]
  grep -q 'key in (MON-1,MON-999)' "$LOG"
  grep -q 'key in (MON-1)' "$LOG"
}

@test "an HTTP error still fails the sync" {
  serve '[[401, "unauthorized"]]'
  sync DRY_RUN=true
  [ "$status" -ne 0 ]
  [[ "$output" == *"HTTP 401"* ]]
}

@test "a GraphQL error that is not about a key fails the sync" {
  serve '[[200, {"errors": [{"message": "Query complexity limit exceeded"}]}]]'
  sync DRY_RUN=true
  [ "$status" -ne 0 ]
  [[ "$output" == *"Query complexity"* ]]
  [ "$(wc -l < "$LOG")" -eq 1 ]
}

# one Test of MON-1 with the given type and definition, then an empty answer for MON-999
one_test() {
  printf '[[200, {"data": {"getTests": {"total": 1, "results": [{"issueId": "1", %s, "jira": {"key": "MON-1"}}]}}}], [200, {"data": {"getTests": {"total": 0, "results": []}}}], [200, {"data": {"getCoverableIssues": {"total": 0, "results": []}}}]]' "$1"
}

@test "a Manual Test with steps is never converted" {
  serve "$(one_test '"gherkin": null, "steps": [{"id": "s1"}], "testType": {"kind": "Steps", "name": "Manual"}')"
  sync
  [ "$status" -eq 0 ]
  [[ "$output" == *"MON-1 is a Manual Test with steps in Xray, not overwritten"* ]]
  ! grep -q 'updateTestType\|updateGherkinTestDefinition' "$LOG"
}

@test "an empty Manual Test is still converted" {
  serve "$(one_test '"gherkin": null, "steps": [], "testType": {"kind": "Steps", "name": "Manual"}')"
  sync DRY_RUN=true
  [ "$status" -eq 0 ]
  [[ "$output" == *"[dry-run] MON-1 outdated (type Manual -> Cucumber)"* ]]
}

@test "the Tests are read with their steps" {
  serve "$(one_test '"gherkin": "Given a user\nThen it works", "steps": [], "testType": {"kind": "Gherkin", "name": "Cucumber"}')"
  sync DRY_RUN=true
  [ "$status" -eq 0 ]
  grep -q 'steps' "$LOG"
}
