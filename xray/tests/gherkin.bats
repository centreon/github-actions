#!/usr/bin/env bats
# Gherkin parsing shared by provision-tests and sync-gherkin.

load fixture

FEATURE='Feature: Placeholder feature

  @MON-1
  Scenario Outline: Login as <user>
    # commented-out step
    Given the user "<user>"
    Then the page shows
      """
      # Title
      Scenario: not a scenario
      @not-a-tag
      """

    @smoke
    Examples:
      | user  |
      | admin |

  @MON-2
  Scenario: Next scenario
    Given nothing'

# run a lib/gherkin.js expression on the lines of $FEATURE
gherkin() {
  run node -e '
    const g = require(process.argv[1]);
    const lines = process.argv[2].split("\n");
    console.log(JSON.stringify(eval(process.argv[3])));
  ' "${PACKAGE}/lib/gherkin.js" "$FEATURE" "$1"
  [ "$status" -eq 0 ]
}

@test "a doc string holds no scenario" {
  gherkin 'g.scenarioLineIndexes(lines)'
  [ "$output" = "[3,19]" ]
}

@test "the block keeps tagged Examples and stops at the next scenario tags" {
  gherkin 'g.scenarioBlock(lines, 3).split("\n").slice(-5)'
  [ "$output" = '["    @smoke","    Examples:","      | user  |","      | admin |",""]' ]
}

@test "comments are dropped, doc string content is kept" {
  gherkin 'g.normalizeGherkin(g.scenarioBlock(lines, 3)).split("\n")'
  [[ "$output" != *"commented-out step"* ]]
  [[ "$output" == *'"  # Title"'* ]]
  [[ "$output" == *'"  Scenario: not a scenario"'* ]]
  [[ "$output" == *'"@smoke"'* ]]
}

@test "sync does not protect a Test whose Examples are tagged" {
  run node -e '
    const { holdsMoreThanSteps } = require(process.argv[1]);
    console.log(holdsMoreThanSteps("Given a\n\n@smoke\nExamples:\n| a |"), holdsMoreThanSteps("@smoke\nScenario: x\nGiven a"),
      holdsMoreThanSteps("Given a\n\"\"\"\nFeature: text\n\"\"\""));
  ' "${PACKAGE}/sync-gherkin/sync-gherkin.js"
  [ "$output" = "false true false" ]
}

@test "provision treats @REQ_ tags as no Test key, and accepts keys with digits" {
  mkdir -p "${BATS_TEST_TMPDIR}/features"
  printf 'Feature: f\n\n  @REQ_MON-5\n  Scenario: Requirement only\n    Given a\n\n  @QA2-7\n  Scenario: Tagged with a digit key\n    Given b\n' \
    > "${BATS_TEST_TMPDIR}/features/a.feature"
  run env -i PATH="$PATH" FEATURES_DIR="${BATS_TEST_TMPDIR}/features" PROJECT_KEY=QA2 DRY_RUN=true node "${PACKAGE}/provision-tests/provision-tests.js"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Requirement only"* ]]
  [[ "$output" != *"Tagged with a digit key"* ]]
}

@test "tags separated from their keyword by blank or comment lines still apply" {
  mkdir -p "${BATS_TEST_TMPDIR}/features"
  printf 'Feature: f\n\n  @MON-5\n\n  Scenario: Blank line\n    Given a\n\n  @MON-6\n  # note\n  Scenario: Comment line\n    Given b\n\n  @ignore\n\n  Scenario: Ignored\n    Given c\n' \
    > "${BATS_TEST_TMPDIR}/features/a.feature"
  run env -i PATH="$PATH" FEATURES_DIR="${BATS_TEST_TMPDIR}/features" DRY_RUN=true node "${PACKAGE}/provision-tests/provision-tests.js"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Done: 0 test(s) to create"* ]]
  run env -i PATH="$PATH" FEATURES_DIR="${BATS_TEST_TMPDIR}/features" DRY_RUN=true node "${PACKAGE}/sync-gherkin/sync-gherkin.js"
  [[ "$output" == *"Found 2 tagged scenario(s)"* ]]
}

@test "an @ignore on a Rule applies to its scenarios only" {
  mkdir -p "${BATS_TEST_TMPDIR}/features"
  printf 'Feature: f\n\n  @ignore\n  Rule: ignored rule\n\n    Scenario: Inside ignored rule\n      Given a\n\n  Rule: other rule\n\n    Scenario: Inside other rule\n      Given b\n' \
    > "${BATS_TEST_TMPDIR}/features/a.feature"
  run env -i PATH="$PATH" FEATURES_DIR="${BATS_TEST_TMPDIR}/features" DRY_RUN=true node "${PACKAGE}/provision-tests/provision-tests.js"
  [ "$status" -eq 0 ]
  [[ "$output" != *"Inside ignored rule"* ]]
  [[ "$output" == *"Inside other rule"* ]]
}

@test "a tag that only starts with a key is not that key" {
  mkdir -p "${BATS_TEST_TMPDIR}/features"
  printf 'Feature: f\n\n  @MON-123-flaky\n  Scenario: Suffixed tag\n    Given a\n\n  @MON-12\n  Scenario: Real key\n    Given b\n' \
    > "${BATS_TEST_TMPDIR}/features/a.feature"
  run node -e '
    const { extractTaggedScenarios } = require(process.argv[1]);
    console.log(JSON.stringify(extractTaggedScenarios(process.argv[2]).scenarios.map((s) => s.key)));
  ' "${PACKAGE}/sync-gherkin/sync-gherkin.js" "${BATS_TEST_TMPDIR}/features"
  [ "$output" = '["MON-12"]' ]
  run env -i PATH="$PATH" FEATURES_DIR="${BATS_TEST_TMPDIR}/features" DRY_RUN=true node "${PACKAGE}/provision-tests/provision-tests.js"
  [[ "$output" == *"Suffixed tag"* ]]
  [[ "$output" != *"Real key"* ]]
}

@test "provision counts only the keys of its project as a Test link" {
  mkdir -p "${BATS_TEST_TMPDIR}/features"
  printf 'Feature: f\n\n  @RHEL-9\n  Scenario: Environment tag only\n    Given a\n\n  @MON-7\n  Scenario: Project key\n    Given b\n' \
    > "${BATS_TEST_TMPDIR}/features/a.feature"
  run env -i PATH="$PATH" FEATURES_DIR="${BATS_TEST_TMPDIR}/features" DRY_RUN=true node "${PACKAGE}/provision-tests/provision-tests.js"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Environment tag only"* ]]
  [[ "$output" != *"Project key"* ]]
}

@test "a doc string change is a change, a whole-step re-indent is not" {
  run node -e '
    const { comparisonKey } = require(process.argv[1]);
    const base = "Given a payload\n  \"\"\"\n  key:\n    v: 1\n\n  other: 2\n  \"\"\"";
    const moved = "Given a payload\n  \"\"\"\n  key:\n  v: 1\n\n  other: 2\n  \"\"\"";
    const noBlank = "Given a payload\n  \"\"\"\n  key:\n    v: 1\n  other: 2\n  \"\"\"";
    const shifted = "Given a payload\n    \"\"\"\n    key:\n      v: 1\n\n    other: 2\n    \"\"\"";
    const k = comparisonKey;
    console.log(k(base) === k(moved), k(base) === k(noBlank), k(base) === k(shifted));
  ' "${PACKAGE}/sync-gherkin/sync-gherkin.js"
  [ "$output" = "false false true" ]
}

@test "a comment between a tag and Examples does not protect the Test" {
  run node -e '
    const { holdsMoreThanSteps } = require(process.argv[1]);
    console.log(holdsMoreThanSteps("Given a\n\n@smoke\n# data set\nExamples:\n| a |"));
  ' "${PACKAGE}/sync-gherkin/sync-gherkin.js"
  [ "$output" = "false" ]
}
