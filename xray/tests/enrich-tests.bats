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
