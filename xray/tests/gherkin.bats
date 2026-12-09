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
  run env -i PATH="$PATH" FEATURES_DIR="${BATS_TEST_TMPDIR}/features" DRY_RUN=true node "${PACKAGE}/provision-tests/provision-tests.js"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Requirement only"* ]]
  [[ "$output" != *"Tagged with a digit key"* ]]
}
