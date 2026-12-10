#!/usr/bin/env bats
# Test Plan summary, and the run type it shares with the Test Execution fields.

load fixture

setup() {
  SCRIPT="${PACKAGE}/test-plan-summary/test-plan-summary.js"
  OUTPUT="${BATS_TEST_TMPDIR}/output"
  : > "$OUTPUT"
}

summarize() {
  run env -i PATH="$PATH" PROJECT_TYPE=OSS MAJOR_VERSION=27.01 RUN_TYPE= \
    GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF_NAME=develop GITHUB_OUTPUT="$OUTPUT" \
    "$@" node "$SCRIPT"
}

output_of() {
  sed -n "s/^$1=//p" "$OUTPUT" | tail -n 1
}

@test "a development branch gets a COMMON Test Plan" {
  summarize
  [ "$status" -eq 0 ]
  [ "$(output_of summary)" = "COMMON OSS 27.01" ]
  [ "$(output_of run_type)" = "COMMON" ]
}

@test "a scheduled run gets a NIGHTLY Test Plan, whatever the branch" {
  summarize GITHUB_EVENT_NAME=schedule GITHUB_REF_NAME=release-27.01-next
  [ "$(output_of summary)" = "NIGHTLY OSS 27.01" ]
}

@test "release and hotfix branches get RELEASE and HOTFIX" {
  summarize GITHUB_REF_NAME=release-26.12-next
  [ "$(output_of summary)" = "RELEASE OSS 27.01" ]
  summarize GITHUB_REF_NAME=hotfix-26.10-next
  [ "$(output_of summary)" = "HOTFIX OSS 27.01" ]
}

@test "testing bundle tags get RELEASE and HOTFIX, cloud and onprem" {
  summarize GITHUB_REF_NAME=testing-cloud-release-20270100-27.01-1
  [ "$(output_of summary)" = "RELEASE OSS 27.01" ]
  summarize GITHUB_REF_NAME=testing-cloud-hotfix-20270115-27.01-2
  [ "$(output_of summary)" = "HOTFIX OSS 27.01" ]
  summarize GITHUB_REF_NAME=testing-onprem-release-20261100-26.10-1 MAJOR_VERSION=26.10
  [ "$(output_of summary)" = "RELEASE OSS 26.10" ]
  summarize GITHUB_REF_NAME=testing-onprem-hotfix-20261101-26.10-1 MAJOR_VERSION=26.10
  [ "$(output_of summary)" = "HOTFIX OSS 26.10" ]
}

@test "other testing tags stay COMMON" {
  summarize GITHUB_REF_NAME=testing-cloud-develop-1
  [ "$(output_of summary)" = "COMMON OSS 27.01" ]
  summarize GITHUB_REF_NAME=testing-saas-release-1
  [ "$(output_of summary)" = "COMMON OSS 27.01" ]
  summarize GITHUB_REF_NAME=MON-1-release-notes
  [ "$(output_of summary)" = "COMMON OSS 27.01" ]
}

@test "run_type forces the run type" {
  summarize RUN_TYPE=NIGHTLY PROJECT_TYPE=MODULES
  [ "$(output_of summary)" = "NIGHTLY MODULES 27.01" ]
}

@test "project type and major version are required" {
  summarize MAJOR_VERSION=
  [ "$status" -eq 1 ]
  [ ! -s "$OUTPUT" ]
  summarize PROJECT_TYPE=
  [ "$status" -eq 1 ]
}
