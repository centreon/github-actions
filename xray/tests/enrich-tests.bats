#!/usr/bin/env bats
# Enrichment of the imported Tests, against a local stand-in of Xray and Jira.

load fixture

teardown() {
  stop_server
}

enrich() {
  run env -i PATH="$PATH" XRAY_GRAPHQL_URL="$XRAY_GRAPHQL_URL" JIRA_URL="$STUB_URL" XRAY_TOKEN=placeholder \
    JIRA_USER_EMAIL=placeholder@example.invalid JIRA_TOKEN=placeholder "$@" \
    node "${PACKAGE}/enrich-tests/enrich-tests.js"
}

# a Test Plan page with one test: $1 = type, $2 = JSON list of labels
plan_page() {
  printf '[200, {"data": {"getTestPlan": {"tests": {"total": 1, "results": [{"issueId": "11", "testType": {"name": "%s"}, "jira": {"key": "MON-11", "components": [{"name": "centreon-web"}], "labels": %s, "status": {"statusCategory": {"key": "new"}}}}]}}}}]' "$1" "$2"
}

@test "a JQL source pages through the current search endpoint" {
  serve '[[200, {"issues": [{"id": "11", "key": "MON-11"}], "isLast": false, "nextPageToken": "p2"}],
          [200, {"issues": [{"id": "12", "key": "MON-12"}], "isLast": true}],
          [204, ""], [204, ""]]'
  enrich SOURCE_TYPE=jql SOURCE_VALUE="project = MON" LABELS=QA
  [ "$status" -eq 0 ]
  grep -q "GET /rest/api/2/search/jql?jql=project" "$LOG"
  grep -q "nextPageToken=p2" "$LOG"
  [ "$(grep -c "PUT /rest/api/2/issue/MON-1[12]" "$LOG")" -eq 2 ]
}

@test "a missing label is added even when type and component are already set" {
  serve "[$(plan_page API '["API"]'),
          [200, {\"data\": {}}], [200, {\"data\": {\"getTest\": {\"testType\": {\"name\": \"API\"}}}}],
          [204, \"\"]]"
  enrich SOURCE_TYPE=test_plan SOURCE_VALUE=10 TEST_TYPE=API COMPONENT=centreon-web LABELS=API,QA
  [ "$status" -eq 0 ]
  grep -q 'PUT /rest/api/2/issue/MON-11 .*"add":"QA"' "$LOG"
}

@test "a test carrying every label is skipped" {
  serve "[$(plan_page API '["API", "QA"]')]"
  enrich SOURCE_TYPE=test_plan SOURCE_VALUE=10 TEST_TYPE=API COMPONENT=centreon-web LABELS=API,QA
  [ "$status" -eq 0 ]
  [[ "$output" == *"1 already up-to-date"* ]]
  ! grep -q "PUT" "$LOG"
}

@test "a test type that does not stick is reported" {
  serve "[$(plan_page Generic '[]'),
          [200, {\"data\": {}}], [200, {\"data\": {\"getTest\": {\"testType\": {\"name\": \"Generic\"}}}}],
          [200, {\"data\": {}}], [200, {\"data\": {\"getTest\": {\"testType\": {\"name\": \"Generic\"}}}}]]"
  enrich SOURCE_TYPE=test_plan SOURCE_VALUE=10 TEST_TYPE=API
  [ "$status" -eq 0 ]
  [[ "$output" == *"::warning::Test type of MON-11 did not stick to API"* ]]
  [[ "$output" == *"1 partially enriched"* ]]
}

@test "a Test Execution without tests is still finished" {
  serve '[[200, {"id": "5"}],
          [200, {"data": {"getTestExecution": {"tests": {"total": 0, "results": []}}}}],
          [200, {"id": "5"}],
          [200, {"data": {"getTestExecution": {"testRuns": {"total": 0, "results": []}}}}],
          [200, {"fields": {"status": {"name": "Open"}}, "transitions": [{"id": "7", "name": "Ready to execute", "to": {"name": "Closed"}}]}],
          [204, ""],
          [200, {"fields": {"status": {"name": "Closed"}}, "transitions": []}]]'
  enrich SOURCE_TYPE=test_execution SOURCE_VALUE=MON-5 RESOLVE=true
  [ "$status" -eq 0 ]
  grep -q "POST /rest/api/2/issue/MON-5/transitions" "$LOG"
  [[ "$output" != *"::warning::"* ]]
}

# a Test Plan page with one unresolved test, nothing else to enrich
unresolved_page='[200, {"data": {"getTestPlan": {"tests": {"total": 1, "results": [{"issueId": "11", "testType": {"name": "API"}, "jira": {"key": "MON-11", "components": [], "labels": [], "status": {"statusCategory": {"key": "indeterminate"}}}}]}}}}]'
in_progress='{"id": "3", "name": "In Progress", "statusCategory": {"key": "indeterminate"}}'
resolved='{"fields": {"status": {"id": "5", "name": "Resolved", "statusCategory": {"key": "done"}}}, "transitions": []}'

@test "resolving never takes a transition back" {
  serve "[${unresolved_page},
          [200, {\"fields\": {\"status\": ${in_progress}}, \"transitions\": [
            {\"id\": \"7\", \"name\": \"To Do\", \"to\": {\"id\": \"1\", \"statusCategory\": {\"key\": \"new\"}}},
            {\"id\": \"8\", \"name\": \"Review\", \"to\": {\"id\": \"4\", \"statusCategory\": {\"key\": \"indeterminate\"}}}]}],
          [204, \"\"],
          [200, ${resolved}]]"
  enrich SOURCE_TYPE=test_plan SOURCE_VALUE=10 RESOLVE=true
  [ "$status" -eq 0 ]
  grep -q 'POST /rest/api/2/issue/MON-11/transitions {"transition":{"id":"8"}}' "$LOG"
  [ "$(grep -c "POST /rest/api/2/issue/MON-11/transitions" "$LOG")" -eq 1 ]
}

@test "a transition answered 5xx is not replayed, the status is read again" {
  serve "[${unresolved_page},
          [200, {\"fields\": {\"status\": ${in_progress}}, \"transitions\": [
            {\"id\": \"31\", \"name\": \"Resolve\", \"to\": {\"id\": \"5\", \"statusCategory\": {\"key\": \"done\"}}}]}],
          [502, \"bad gateway\"],
          [200, ${resolved}]]"
  enrich SOURCE_TYPE=test_plan SOURCE_VALUE=10 RESOLVE=true
  [ "$status" -eq 0 ]
  [ "$(grep -c "POST /rest/api/2/issue/MON-11/transitions" "$LOG")" -eq 1 ]
  [[ "$output" != *"::warning::"* ]]
}

@test "a key whose project holds a digit is resolved to its id" {
  serve '[[200, {"id": "42"}], [200, {"data": {"getTestExecution": {"tests": {"total": 0, "results": []}}}}]]'
  enrich SOURCE_TYPE=test_execution SOURCE_VALUE=QA2-42
  [ "$status" -eq 0 ]
  grep -q "GET /rest/api/2/issue/QA2-42?fields=id" "$LOG"
  grep -q '"id":"42"' "$LOG"
}

@test "a failed Test Execution goes straight to Execution failed, never back" {
  serve '[[200, {"id": "5"}],
          [200, {"data": {"getTestExecution": {"tests": {"total": 0, "results": []}}}}],
          [200, {"id": "5"}],
          [200, {"data": {"getTestExecution": {"testRuns": {"total": 1, "results": [{"id": "r1", "status": {"name": "FAILED"}}]}}}}],
          [200, {"fields": {"status": {"id": "3", "name": "Executing"}}, "transitions": [
            {"id": "11", "name": "Ready to execute", "to": {"id": "2", "name": "Ready"}},
            {"id": "21", "name": "End execution", "to": {"id": "4", "name": "Execution completed"}},
            {"id": "31", "name": "Execution to failed", "to": {"id": "9", "name": "Execution failed"}}]}],
          [204, ""],
          [200, {"fields": {"status": {"id": "9", "name": "Execution failed"}}, "transitions": []}]]'
  enrich SOURCE_TYPE=test_execution SOURCE_VALUE=MON-5 RESOLVE=true
  [ "$status" -eq 0 ]
  [ "$(grep -c "POST /rest/api/2/issue/MON-5/transitions" "$LOG")" -eq 1 ]
  grep -q 'POST /rest/api/2/issue/MON-5/transitions {"transition":{"id":"31"}}' "$LOG"
}

@test "the Jira token goes only to an https site" {
  enrich SOURCE_TYPE=test_plan SOURCE_VALUE=10 JIRA_URL=http://jira.example.invalid
  [ "$status" -ne 0 ]
  [[ "$output" == *"JIRA_URL must be an https URL"* ]]
}

@test "the Xray endpoint can be overridden by a loopback stand-in only" {
  enrich SOURCE_TYPE=test_plan SOURCE_VALUE=10 XRAY_GRAPHQL_URL=https://xray.example.invalid/graphql
  [ "$status" -ne 0 ]
  [[ "$output" == *"XRAY_GRAPHQL_URL must be a loopback URL"* ]]
}

@test "a Test Plan is named by a key or an id only" {
  enrich SOURCE_TYPE=test_plan "SOURCE_VALUE=123/../../myself?x="
  [ "$status" -ne 0 ]
  [[ "$output" == *"SOURCE_VALUE must be an issue key or id"* ]]
}

@test "an unknown Test Plan is named in the error" {
  serve '[[200, {"data": {"getTestPlan": null}}]]'
  enrich SOURCE_TYPE=test_plan SOURCE_VALUE=123 LABELS=QA
  [ "$status" -ne 0 ]
  [[ "$output" == *"test_plan 123 not found"* ]]
  [[ "$output" != *"Cannot read properties"* ]]
}
