#!/usr/bin/env bats
# Xray GraphQL call: the operation file is read from the action, never the workspace.

load fixture

setup() {
  SCRIPT="${PACKAGE}/graphql/xray-graphql-call.sh"
  export GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output"
  VARIABLES='{"projectKey":"MON","summary":"placeholder plan","limit":1,"labels":["a"]}'
  cd "$BATS_TEST_TMPDIR"
}

call() {
  run env -i PATH="${BIN}:${PATH}" GITHUB_OUTPUT="$GITHUB_OUTPUT" XRAY_TOKEN=placeholder \
    INPUT_VARIABLES="$VARIABLES" "$@" "$SCRIPT"
}

@test "the operation resolves to the .graphql file of the action" {
  stub_curl '200 {"data":{"getTestPlans":{"total":0}}}'
  call GRAPHQL_OPERATION=get-test-plan
  [ "$status" -eq 0 ]
  grep -q "getTestPlans" "${BATS_TEST_TMPDIR}/curl.calls"
  grep -q '"total":0' "$GITHUB_OUTPUT"
}

@test "an operation outside the action is refused" {
  stub_curl '200 {}'
  call GRAPHQL_OPERATION=../../etc/passwd
  [ "$status" -ne 0 ]
  [[ "$output" == *"Invalid GRAPHQL_OPERATION"* ]]
  [ "$(curl_calls)" -eq 0 ]
}

@test "an unknown operation is refused" {
  stub_curl '200 {}'
  call GRAPHQL_OPERATION=delete-everything
  [ "$status" -ne 0 ]
}

@test "a missing operation is reported" {
  stub_curl '200 {}'
  call
  [ "$status" -ne 0 ]
  [[ "$output" == *"Missing GRAPHQL_OPERATION"* ]]
}

@test "a 5xx is retried, then the answer is used" {
  stub_curl '502 bad gateway' '200 {"data":{"getTestPlans":{"total":0}}}'
  call GRAPHQL_OPERATION=get-test-plan
  [ "$status" -eq 0 ]
  [ "$(curl_calls)" -eq 2 ]
}

@test "GraphQL errors in a 200 fail the step" {
  stub_curl '200 {"errors":[{"message":"boom"}]}'
  call GRAPHQL_OPERATION=get-test-plan
  [ "$status" -ne 0 ]
  [[ "$output" == *"boom"* ]]
}

@test "the lookup keeps only the plans with the exact summary" {
  stub_curl '200 {"data":{"getTestPlans":{"total":2,"results":[{"issueId":"1","jira":{"key":"MON-1","summary":"placeholder plan 2"}},{"issueId":"2","jira":{"key":"MON-2","summary":"placeholder plan"}}]}}}'
  call GRAPHQL_OPERATION=get-test-plan
  [ "$status" -eq 0 ]
  response=$(sed -n '/^response<<EOF$/{n;p;}' "$GITHUB_OUTPUT")
  [ "$(jq -c '.data.getTestPlans' <<< "$response")" = '{"total":1,"results":[{"issueId":"2","jira":{"key":"MON-2","summary":"placeholder plan"}}]}' ]
}

@test "the lookup is a phrase search, valid whatever the summary holds" {
  stub_curl '200 {"data":{"getTestPlans":{"total":0,"results":[]}}}'
  VARIABLES='{"projectKey":"MON","summary":"[E2E] Web - it'"'"'s \"x\" (a):b","limit":1}'
  call GRAPHQL_OPERATION=get-test-plan
  [ "$status" -eq 0 ]
  expected='"jql": "project = \"MON\" AND summary ~ \"\\\" E2E  Web   it'"'"'s  x   a  b\\\"\" ORDER BY created DESC"'
  [[ "$output" == *"$expected"* ]]
}

@test "the lookup reads every page of the matches" {
  stub_curl \
    '200 {"data":{"getTestPlans":{"total":2,"results":[{"issueId":"1","jira":{"key":"MON-1","summary":"placeholder plan 2"}}]}}}' \
    '200 {"data":{"getTestPlans":{"total":2,"results":[{"issueId":"2","jira":{"key":"MON-2","summary":"placeholder plan"}}]}}}'
  call GRAPHQL_OPERATION=get-test-plan
  [ "$status" -eq 0 ]
  [ "$(curl_calls)" -eq 2 ]
  grep -q '"start": 0' "${BATS_TEST_TMPDIR}/curl.calls"
  grep -q '"start": 1' "${BATS_TEST_TMPDIR}/curl.calls"
  response=$(sed -n '/^response<<EOF$/{n;p;}' "$GITHUB_OUTPUT")
  [ "$(jq -c '.data.getTestPlans' <<< "$response")" = '{"total":1,"results":[{"issueId":"2","jira":{"key":"MON-2","summary":"placeholder plan"}}]}' ]
}

@test "a lookup that cannot read every match fails" {
  stub_curl '200 {"data":{"getTestPlans":{"total":150,"results":[]}}}'
  call GRAPHQL_OPERATION=get-test-plan
  [ "$status" -ne 0 ]
  [[ "$output" == *"read 0 of the 150 plans"* ]]
}

@test "the summary is compared and created without its outer spaces" {
  stub_curl '200 {"data":{"getTestPlans":{"total":1,"results":[{"issueId":"2","jira":{"key":"MON-2","summary":"placeholder plan"}}]}}}'
  VARIABLES='{"projectKey":"MON","summary":"  placeholder plan ","limit":1}'
  call GRAPHQL_OPERATION=get-test-plan
  [ "$status" -eq 0 ]
  response=$(sed -n '/^response<<EOF$/{n;p;}' "$GITHUB_OUTPUT")
  [ "$(jq -r '.data.getTestPlans.total' <<< "$response")" = "1" ]

  stub_curl '200 {"data":{"createTestPlan":{"testPlan":{"issueId":"3"}}}}'
  VARIABLES='{"projectKey":"MON","summary":" placeholder plan  ","description":"d"}'
  call GRAPHQL_OPERATION=create-test-plan
  [ "$status" -eq 0 ]
  [[ "$output" == *'"summary": "placeholder plan"'* ]]
}

@test "create-test-plan sends the priority and accepts no labels" {
  stub_curl '200 {"data":{"createTestPlan":{"testPlan":{"issueId":"3"}}}}'
  VARIABLES='{"projectKey":"MON","summary":"placeholder plan","description":"d","priority":"High"}'
  call GRAPHQL_OPERATION=create-test-plan
  [ "$status" -eq 0 ]
  [[ "$output" == *'"priority": "High"'* ]]
  [[ "$output" == *'"labels": []'* ]]
}

@test "a failed creation is never replayed" {
  stub_curl '502 bad gateway' '200 {"data":{"createTestPlan":{"testPlan":{"issueId":"3"}}}}'
  VARIABLES='{"projectKey":"MON","summary":"placeholder plan","description":"d"}'
  call GRAPHQL_OPERATION=create-test-plan
  [ "$status" -ne 0 ]
  [ "$(curl_calls)" -eq 1 ]
}

@test "a projectKey that is not a key is refused" {
  stub_curl '200 {}'
  VARIABLES='{"projectKey":"MON\" OR project = \"SEC","summary":"placeholder plan"}'
  call GRAPHQL_OPERATION=get-test-plan
  [ "$status" -ne 0 ]
  [ "$(curl_calls)" -eq 0 ]
}

@test "a lookup without a numeric total fails instead of reading as no plan" {
  stub_curl '200 {"data":{"getTestPlans":{"results":[]}}}'
  call GRAPHQL_OPERATION=get-test-plan
  [ "$status" -ne 0 ]
  [[ "$output" == *"total"* ]]
  [ ! -s "$GITHUB_OUTPUT" ]

  stub_curl '200 {"data":{"getTestPlans":{"total":null,"results":[]}}}'
  call GRAPHQL_OPERATION=get-test-plan
  [ "$status" -ne 0 ]
}
