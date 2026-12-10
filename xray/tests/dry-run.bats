#!/usr/bin/env bats
# Dry runs of provision-tests and sync-gherkin: no network, no file change.

load fixture

setup() {
  FEATURES="${BATS_TEST_TMPDIR}/features"
  cp -R "${BATS_TEST_DIRNAME}/fixtures/features" "$FEATURES"
  export GITHUB_STEP_SUMMARY="${BATS_TEST_TMPDIR}/summary"
}

@test "provision dry run lists the untagged scenarios without editing them" {
  run env -i PATH="$PATH" GITHUB_STEP_SUMMARY="$GITHUB_STEP_SUMMARY" FEATURES_DIR="$FEATURES" DRY_RUN=true \
    XRAY_GRAPHQL_URL=http://127.0.0.1:9/unreachable node "${PACKAGE}/provision-tests/provision-tests.js"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Untagged scenario"* ]]
  [[ "$output" != *"Ignored scenario"* ]]
  diff -r "${BATS_TEST_DIRNAME}/fixtures/features" "$FEATURES"
  grep -q "Untagged scenario" "$GITHUB_STEP_SUMMARY"
}

@test "provision without a token fails unless dry run" {
  run env -i PATH="$PATH" FEATURES_DIR="$FEATURES" node "${PACKAGE}/provision-tests/provision-tests.js"
  [ "$status" -ne 0 ]
  [[ "$output" == *"missing XRAY_TOKEN"* ]]
}

@test "sync dry run without a token only parses the features" {
  run env -i PATH="$PATH" GITHUB_STEP_SUMMARY="$GITHUB_STEP_SUMMARY" FEATURES_DIR="$FEATURES" DRY_RUN=true \
    XRAY_GRAPHQL_URL=http://127.0.0.1:9/unreachable node "${PACKAGE}/sync-gherkin/sync-gherkin.js"
  [ "$status" -eq 0 ]
  diff -r "${BATS_TEST_DIRNAME}/fixtures/features" "$FEATURES"
}

@test "a linked .feature file is not read" {
  printf 'Feature: outside\n\n  Scenario: Outside the features\n    Given a\n' > "${BATS_TEST_TMPDIR}/outside.txt"
  ln -s "${BATS_TEST_TMPDIR}/outside.txt" "${FEATURES}/linked.feature"
  run env -i PATH="$PATH" FEATURES_DIR="$FEATURES" DRY_RUN=true node "${PACKAGE}/provision-tests/provision-tests.js"
  [ "$status" -eq 0 ]
  [[ "$output" != *"Outside the features"* ]]
  run env -i PATH="$PATH" FEATURES_DIR="$FEATURES" DRY_RUN=true node "${PACKAGE}/sync-gherkin/sync-gherkin.js"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Found 1 tagged scenario(s)"* ]]
}

@test "a tag that only starts with @ignore does not ignore the scenario" {
  printf 'Feature: f\n\n  @ignore-firefox\n  Scenario: Runs elsewhere\n    Given a\n' > "${FEATURES}/variant.feature"
  run env -i PATH="$PATH" FEATURES_DIR="$FEATURES" DRY_RUN=true node "${PACKAGE}/provision-tests/provision-tests.js"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Runs elsewhere"* ]]
}

@test "a PROJECT_KEY that is not a key is refused" {
  run env -i PATH="$PATH" FEATURES_DIR="$FEATURES" DRY_RUN=true "PROJECT_KEY=.*" node "${PACKAGE}/sync-gherkin/sync-gherkin.js"
  [ "$status" -ne 0 ]
  [[ "$output" == *"PROJECT_KEY is not a Jira project key"* ]]
}
