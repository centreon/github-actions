#!/usr/bin/env bats
# Names of components, platforms and test types as Xray expects them.

load fixture

setup() {
  SCRIPT="${PACKAGE}/normalize-environment/mapping-normalize.sh"
  export GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output"
}

normalize() {
  run env -i PATH="$PATH" GITHUB_OUTPUT="$GITHUB_OUTPUT" "$SCRIPT" "$@"
}

output_of() {
  sed -n "s/^xray_normalized_$1=//p" "$GITHUB_OUTPUT"
}

@test "components of both product families are mapped" {
  for pair in "centreon-web:Web" "centreon-open-tickets:Open Tickets" "centreon-bam:BAM" \
    "centreon-map:MAP" "centreon-cloud-extensions:CCE"; do
    : > "$GITHUB_OUTPUT"
    normalize "${pair%%:*}"
    [ "$status" -eq 0 ]
    [ "$(output_of component_name)" = "${pair#*:}" ]
  done
}

@test "the platform is normalized" {
  normalize centreon-web bookworm mariadb:10.11 chrome onprem API
  [ "$status" -eq 0 ]
  [ "$(output_of operating_system)" = "DEBIAN12" ]
  [ "$(output_of database_name)" = "MARIADB_10_11" ]
  [ "$(output_of browser)" = "CHROME" ]
  [ "$(output_of type_test_execution)" = "API" ]
}

@test "an unknown component is flagged" {
  normalize centreon-unknown
  [ "$status" -eq 0 ]
  [ "$(output_of component_name)" = "UNKNOWN_COMPONENT" ]
}

@test "the documented values and the defaults are all known" {
  normalize centreon-web
  [ "$status" -eq 0 ]
  [ "$(grep -c UNKNOWN "$GITHUB_OUTPUT")" -eq 0 ]
  : > "$GITHUB_OUTPUT"
  normalize centreon-web alma9 mysql:8.0 Chrome OnPrem e2e
  [ "$(grep -c UNKNOWN "$GITHUB_OUTPUT")" -eq 0 ]
  [ "$(output_of type_test_execution)" = "E2E" ]
}
