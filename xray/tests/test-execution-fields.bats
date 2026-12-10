#!/usr/bin/env bats
# Jira fields of the Test Execution created by the import.

load fixture

setup() {
  SCRIPT="${PACKAGE}/test-execution-fields/build-test-execution-fields.js"
  OUT="${BATS_TEST_TMPDIR}/fields.json"
}

build() {
  run env -i PATH="$PATH" NORMALIZED_TYPE_TEST_EXECUTION=API NORMALIZED_TYPE_ENVIRONMENT=ONPREM \
    NORMALIZED_COMPONENT_NAME=Web NORMALIZED_OPERATING_SYSTEM=ALMA9 NORMALIZED_DATABASE_NAME=MYSQL_8 \
    MAJOR_VERSION=26.10 MINOR_VERSION=1 MODULE_NAME=centreon-web TEST_PLAN_KEY=MON-1 \
    GITHUB_REF_NAME=develop GITHUB_EVENT_NAME=push "$@" node "$SCRIPT" "$OUT"
}

field() {
  jq -c "$@" "$OUT"
}

@test "the default fields target MON" {
  build
  [ "$status" -eq 0 ]
  [ "$(field -r .fields.summary)" = "[API] COMMON ONPREM Web 26.10.1 (ALMA9 + MYSQL_8)" ]
  [ "$(field .fields.project.key)" = '"MON"' ]
  [ "$(field .fields.components)" = '[{"name":"centreon-web"}]' ]
  [ "$(field .xrayFields)" = '{"testPlanKey":"MON-1","environments":["COMMON","ONPREM","ALMA9","MYSQL_8"]}' ]
}

@test "no assignee unless one is given" {
  build
  [ "$(field .fields.assignee)" = "null" ]
  build TEST_EXECUTION_ASSIGNEE_ID=placeholder-account
  [ "$(field .fields.assignee)" = '{"id":"placeholder-account"}' ]
}

@test "the run type follows the event and the branch" {
  build GITHUB_EVENT_NAME=schedule
  [[ "$(field -r .fields.summary)" == "[API] NIGHTLY "* ]]
  build GITHUB_REF_NAME=hotfix-26.10-next
  [[ "$(field -r .fields.summary)" == "[API] HOTFIX "* ]]
  build GITHUB_REF_NAME=testing-cloud-release-20270100-27.01-1
  [[ "$(field -r .fields.summary)" == "[API] RELEASE "* ]]
  [ "$(field -c '.xrayFields.environments[0]')" = '"RELEASE"' ]
  build RUN_TYPE=RELEASE
  [[ "$(field -r .fields.summary)" == "[API] RELEASE "* ]]
}

@test "overrides replace project, components and environments" {
  build XRAY_PROJECT_KEY=SAAS JIRA_COMPONENTS="a, b" XRAY_ENVIRONMENTS=CLOUD MAJOR_VERSION= MINOR_VERSION= \
    NORMALIZED_OPERATING_SYSTEM= NORMALIZED_DATABASE_NAME=
  [ "$(field .fields.project.key)" = '"SAAS"' ]
  [ "$(field .fields.components)" = '[{"name":"a"},{"name":"b"}]' ]
  [ "$(field .xrayFields.environments)" = '["CLOUD"]' ]
  [ "$(field -r .fields.summary)" = "[API] COMMON ONPREM Web" ]
}

@test "no Test Plan key unless one is given" {
  build TEST_PLAN_KEY=
  [ "$status" -eq 0 ]
  [ "$(field '.xrayFields | has("testPlanKey")')" = "false" ]
}
