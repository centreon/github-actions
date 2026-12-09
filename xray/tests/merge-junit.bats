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

@test "a previous merged report is never merged again" {
  REPORTS="${BATS_TEST_TMPDIR}/reports"
  cp -R "${BATS_TEST_DIRNAME}/fixtures/junit" "$REPORTS"
  run env -i PATH="$PATH" GITHUB_OUTPUT="$GITHUB_OUTPUT" REPORT_PATH="$REPORTS" OUTPUT_FILE="${REPORTS}/merged-junit.xml" "$SCRIPT"
  [ "$status" -eq 0 ]
  cp "${REPORTS}/merged-junit.xml" "${BATS_TEST_TMPDIR}/first.xml"
  run env -i PATH="$PATH" GITHUB_OUTPUT="$GITHUB_OUTPUT" REPORT_PATH="$REPORTS" OUTPUT_FILE="${REPORTS}/merged-junit.xml" "$SCRIPT"
  [ "$status" -eq 0 ]
  cmp "${BATS_TEST_TMPDIR}/first.xml" "${REPORTS}/merged-junit.xml"
}

@test "a merged report read again keeps its names and classnames" {
  cp "${BATS_TEST_DIRNAME}/fixtures/junit/a-junit.xml" "${BATS_TEST_TMPDIR}/once.xml"
  JUNIT_CLASSNAME_FROM_FILE=centreon-web node "${PACKAGE}/merge-junit/merge-junit.js" \
    "${BATS_TEST_TMPDIR}/once-junit.xml" "${BATS_TEST_TMPDIR}/once.xml"
  JUNIT_CLASSNAME_FROM_FILE=centreon-web node "${PACKAGE}/merge-junit/merge-junit.js" \
    "${BATS_TEST_TMPDIR}/twice.xml" "${BATS_TEST_TMPDIR}/once-junit.xml"
  cmp "${BATS_TEST_TMPDIR}/once-junit.xml" "${BATS_TEST_TMPDIR}/twice.xml"
}

@test "a > in a request name does not end the tag" {
  printf '%s\n' '<testsuites><testsuite name="Hosts > list" package="" file="hosts.bru"><testcase name="res.status eq 200" classname="api"/></testsuite></testsuites>' \
    > "${BATS_TEST_TMPDIR}/gt-junit.xml"
  JUNIT_CLASSNAME_FROM_FILE=centreon-web node "${PACKAGE}/merge-junit/merge-junit.js" \
    "${BATS_TEST_TMPDIR}/out.xml" "${BATS_TEST_TMPDIR}/gt-junit.xml"
  grep -q '<testcase name="\[API\] Hosts > list - res.status eq 200" classname="centreon-web/hosts.bru"/>' "${BATS_TEST_TMPDIR}/out.xml"
}

@test "a \$ pattern in a testcase name is kept as written" {
  printf '%s\n' "<testsuites><testsuite name=\"Req\" package=\"Folder\" file=\"r.bru\"><testcase name=\"price eq \$'5' and \$& ok\" classname=\"x\"/></testsuite></testsuites>" \
    > "${BATS_TEST_TMPDIR}/dollar-junit.xml"
  node "${PACKAGE}/merge-junit/merge-junit.js" "${BATS_TEST_TMPDIR}/out.xml" "${BATS_TEST_TMPDIR}/dollar-junit.xml"
  grep -qF "price eq \$'5' and \$& ok\" classname=\"x\"/>" "${BATS_TEST_TMPDIR}/out.xml"
}
