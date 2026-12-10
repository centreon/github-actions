#!/usr/bin/env bats
# GraphQL variables of the Test Plan operations.

load fixture

setup() {
  SCRIPT="${PACKAGE}/prepare-graphql-vars/prepare-graphql.sh"
  export GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output"
}

prepare() {
  run env -i PATH="$PATH" GITHUB_OUTPUT="$GITHUB_OUTPUT" GITHUB_REPOSITORY=owner/repo \
    GITHUB_REF_NAME=develop GITHUB_SHA=0123abc "$@" "$SCRIPT"
}

@test "the variables are written as one JSON line" {
  prepare PROJECT_KEY=MON SUMMARY="placeholder plan" ISSUE_TYPE="Test Plan"
  [ "$status" -eq 0 ]
  vars=$(sed -n 's/^graphql_vars=//p' "$GITHUB_OUTPUT")
  [ "$(jq -r .summary <<< "$vars")" = "placeholder plan" ]
  [ "$(jq -r .limit <<< "$vars")" = "1" ]
  [[ "$(jq -r .description <<< "$vars")" == *"owner/repo#develop (0123abc)"* ]]
}

@test "the summary loses its outer spaces, and a blank one is missing" {
  prepare PROJECT_KEY=MON SUMMARY="  placeholder plan "
  [ "$status" -eq 0 ]
  vars=$(sed -n 's/^graphql_vars=//p' "$GITHUB_OUTPUT")
  [ "$(jq -r .summary <<< "$vars")" = "placeholder plan" ]
  [[ "$(jq -r .description <<< "$vars")" == "placeholder plan generated"* ]]

  prepare PROJECT_KEY=MON SUMMARY="   "
  [ "$status" -ne 0 ]
  [[ "$output" == *"SUMMARY"* ]]
}

@test "missing values are all reported" {
  prepare PROJECT_KEY=MON
  [ "$status" -ne 0 ]
  [[ "$output" == *"variable(s) SUMMARY is/are empty"* ]]
}

@test "a non-numeric limit is refused" {
  prepare PROJECT_KEY=MON SUMMARY=s ISSUE_TYPE=t LIMIT=abc
  [ "$status" -ne 0 ]
}

@test "the issue type defaults to Test Plan" {
  prepare PROJECT_KEY=MON SUMMARY="placeholder plan"
  [ "$status" -eq 0 ]
  [ "$(sed -n 's/^graphql_vars=//p' "$GITHUB_OUTPUT" | jq -r .issueType)" = "Test Plan" ]
}
