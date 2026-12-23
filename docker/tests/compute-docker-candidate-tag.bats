#!/usr/bin/env bats
# Tag rules of the candidate builds: candidate refs push ci-<run_id>-<attempt>,
# other refs push their sanitized name, reserved names are rejected.

setup() {
  SCRIPT="${BATS_TEST_DIRNAME}/../compute-docker-candidate-tag/compute.sh"
  export GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output"
  : > "$GITHUB_OUTPUT"
}

# the environment of the action step, on run 1234 attempt 2
compute() {
  local ref=$1 ref_type=${2:-branch}
  : > "$GITHUB_OUTPUT"
  run env -i PATH="$PATH" GITHUB_OUTPUT="$GITHUB_OUTPUT" \
    GITHUB_RUN_ID=1234 GITHUB_RUN_ATTEMPT=2 \
    RAW_REF="$ref" REF_TYPE="$ref_type" MAJOR_VERSION=26.10 MINOR_VERSION=3 \
    "$SCRIPT"
}

out() {
  local line
  line=$(grep "^$1=" "$GITHUB_OUTPUT")
  echo "${line#*=}"
}

# expected: tag push_tag candidate guard_ref additional_tag version_tag line_tag
assert_outputs() {
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$GITHUB_OUTPUT")" -eq 7 ]
  [ "$(out tag)" = "$1" ]
  [ "$(out push_tag)" = "$2" ]
  [ "$(out candidate)" = "$3" ]
  [ "$(out guard_ref)" = "$4" ]
  [ "$(out additional_tag)" = "$5" ]
  [ "$(out version_tag)" = "$6" ]
  [ "$(out line_tag)" = "$7" ]
}

assert_reserved() {
  [ "$status" -ne 0 ]
  [[ "$output" == *"::error::"*"is reserved for validated or candidate images"* ]]
}

@test "develop pushes a candidate for develop-<major> and develop" {
  compute develop
  assert_outputs develop-26.10 ci-1234-2 true develop develop "" ""
}

@test "a maintenance branch pushes a candidate for its major" {
  compute dev-26.10.x
  assert_outputs 26.10 ci-1234-2 true dev-26.10.x "" "" ""
}

@test "a release branch pushes a candidate for its name and its version" {
  compute release-26.10-next
  assert_outputs release-26.10-next ci-1234-2 true release-26.10-next "" 26.10.3 ""
}

@test "a hotfix branch pushes a candidate for its name and its version" {
  compute hotfix-26.10-next
  assert_outputs hotfix-26.10-next ci-1234-2 true hotfix-26.10-next "" 26.10.3 ""
}

@test "a testing bundle tag pushes a candidate that also moves its release line" {
  compute testing-cloud-release-20261222-26.10-1 tag
  assert_outputs testing-cloud-release-20261222-26.10-1 ci-1234-2 true "" "" 26.10.3 release-26.10-next
}

@test "an onprem hotfix testing tag moves the hotfix line" {
  compute testing-onprem-hotfix-20261222-26.10-12 tag
  assert_outputs testing-onprem-hotfix-20261222-26.10-12 ci-1234-2 true "" "" 26.10.3 hotfix-26.10-next
}

@test "a feature branch pushes its own name, no candidate" {
  compute MON-123-my-feature
  assert_outputs MON-123-my-feature MON-123-my-feature false "" "" "" ""
}

@test "a branch named like a testing tag is rejected" {
  compute testing-cloud-release-20261222-26.10-1 branch
  assert_reserved
}

@test "a testing tag of another format is rejected" {
  compute testing-cloud-release-2026122-26.10-1 tag
  assert_reserved
}

@test "reserved names are rejected after sanitizing" {
  local ref
  for ref in develop-26.10 26.10 26.10.1 release/26.10-next hotfix-26.10/next ci-1234-1 testing-onprem-foo; do
    compute "$ref"
    echo "ref: $ref"
    assert_reserved
  done
}

@test "a branch that only starts like a reserved name is accepted" {
  compute develop-feature
  assert_outputs develop-feature develop-feature false "" "" "" ""
  compute 26.10-fix
  assert_outputs 26.10-fix 26.10-fix false "" "" "" ""
}

@test "invalid characters are replaced, leading dots and dashes dropped, dashes squeezed" {
  compute "feature/MON-1//a@b+c"
  [ "$(out tag)" = "feature-MON-1-a-b-c" ]
  compute ".-/x--y_z.1"
  [ "$(out tag)" = "x-y_z.1" ]
  [ "$(out push_tag)" = "x-y_z.1" ]
}

@test "the tag is cut to 128 characters" {
  local long
  long=$(printf 'a%.0s' {1..200})
  compute "$long"
  [ "$status" -eq 0 ]
  [ "$(out tag)" = "${long:0:128}" ]
}

@test "a ref that gives no tag is rejected" {
  compute "/.-/"
  [ "$status" -ne 0 ]
  [[ "$output" == *"::error::Unable to derive a valid Docker tag from ref '/.-/'"* ]]
  [ ! -s "$GITHUB_OUTPUT" ]
}
