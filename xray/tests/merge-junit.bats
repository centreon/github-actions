#!/usr/bin/env bats
# JUnit merge: one report per import, names and classnames stable across Bruno versions.

load fixture

setup() {
  SCRIPT="${PACKAGE}/merge-junit/merge.sh"
  export GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output"
  OUT="${BATS_TEST_TMPDIR}/merged.xml"
}

merge() {
  run env -i PATH="$PATH" GITHUB_OUTPUT="$GITHUB_OUTPUT" OUTPUT_FILE="$OUT" "$@" "$SCRIPT"
}

@test "every matching report is merged, recursively" {
  merge REPORT_PATH="${BATS_TEST_DIRNAME}/fixtures/junit"
  [ "$status" -eq 0 ]
  [ "$(grep -c '<testsuite ' "$OUT")" -eq 2 ]
  grep -q "^file=${OUT}$" "$GITHUB_OUTPUT"
}

@test "testcase names carry the request context" {
  merge REPORT_PATH="${BATS_TEST_DIRNAME}/fixtures/junit"
  grep -q 'name="\[API\] By Admin > Login with admin user - res.status eq 200"' "$OUT"
  grep -q 'name="\[API\] By Admin > Login with admin user"' "$OUT"
  grep -q 'name="\[API\] List hosts - res.status eq 200"' "$OUT"
}

@test "without a prefix the classname is kept" {
  merge REPORT_PATH="${BATS_TEST_DIRNAME}/fixtures/junit"
  grep -q 'classname="api/latest/hosts"' "$OUT"
}

@test "a prefix makes the classname <prefix>/<.bru file>" {
  merge REPORT_PATH="${BATS_TEST_DIRNAME}/fixtures/junit" JUNIT_CLASSNAME_FROM_FILE=centreon-web
  grep -q 'classname="centreon-web/collections/login.bru"' "$OUT"
  grep -q 'classname="centreon-web/collections/hosts/list.bru"' "$OUT"
  ! grep -q 'localhost' "$OUT"
}

@test "no report is an error" {
  merge REPORT_PATH="${BATS_TEST_TMPDIR}"
  [ "$status" -ne 0 ]
  [[ "$output" == *"No file matching"* ]]
}
