#!/usr/bin/env bats
# Test provisioning against a local stand-in of Xray.

load fixture

setup() {
  FEATURES="${BATS_TEST_TMPDIR}/features"
  mkdir -p "$FEATURES"
  cat > "${FEATURES}/a.feature" <<'FEATURE'
Feature: Placeholder feature

  Scenario: New scenario
    # commented-out step
    Given a user
    Then it works
FEATURE
}

teardown() {
  stop_server
}

@test "a new Test gets the definition sync-gherkin writes, and its tag" {
  serve '[[200, {"data": {"createTest": {"test": {"issueId": "77", "jira": {"key": "MON-77"}}}}}]]'
  run env -i PATH="$PATH" XRAY_GRAPHQL_URL="$XRAY_GRAPHQL_URL" XRAY_TOKEN=placeholder FEATURES_DIR="$FEATURES" \
    node "${PACKAGE}/provision-tests/provision-tests.js"
  [ "$status" -eq 0 ]
  grep -qF '"gherkin":"Given a user\nThen it works"' "$LOG"
  grep -q '"summary":"New scenario"' "$LOG"
  [ "$(sed -n 3p "${FEATURES}/a.feature")" = "  @MON-77" ]
}
