#!/usr/bin/env bats
# Stability a delivery targets: stable only for an explicit republication.

setup() {
  SCRIPT="${BATS_TEST_DIRNAME}/../package-delivery/validate-inputs.sh"
  export GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output"
  : > "$GITHUB_OUTPUT"
}

validate() {
  run env -i PATH="$PATH" GITHUB_OUTPUT="$GITHUB_OUTPUT" "$@" "$SCRIPT"
}

@test "testing and unstable deliveries keep their stability" {
  validate STABILITY=testing DELIVERY_TYPE=standard REPUBLISH_TO_STABLE=false
  [ "$status" -eq 0 ]
  [ "$(cat "$GITHUB_OUTPUT")" = "stability=testing" ]
  : > "$GITHUB_OUTPUT"
  validate STABILITY=unstable
  [ "$status" -eq 0 ]
  [ "$(cat "$GITHUB_OUTPUT")" = "stability=unstable" ]
}

@test "a feature delivery accepts any stability" {
  validate STABILITY=canary DELIVERY_TYPE=feature REPUBLISH_TO_STABLE=false
  [ "$status" -eq 0 ]
  [ "$(cat "$GITHUB_OUTPUT")" = "stability=canary" ]
}

@test "a stable delivery is refused" {
  validate STABILITY=stable DELIVERY_TYPE=standard
  [ "$status" -ne 0 ]
  [[ "$output" == *"stability must be one of: testing, unstable"* ]]
  [ ! -s "$GITHUB_OUTPUT" ]
}

@test "a republication turns a testing delivery into a stable one" {
  validate STABILITY=testing DELIVERY_TYPE=standard REPUBLISH_TO_STABLE=true
  [ "$status" -eq 0 ]
  [ "$(cat "$GITHUB_OUTPUT")" = "stability=stable" ]
}

@test "a republication is refused for an unstable delivery" {
  validate STABILITY=unstable DELIVERY_TYPE=standard REPUBLISH_TO_STABLE=true
  [ "$status" -ne 0 ]
  [[ "$output" == *"republish_to_stable needs a testing delivery"* ]]
  [ ! -s "$GITHUB_OUTPUT" ]
}

@test "a republication is refused for a feature delivery" {
  validate STABILITY=testing DELIVERY_TYPE=feature REPUBLISH_TO_STABLE=true
  [ "$status" -ne 0 ]
  [ ! -s "$GITHUB_OUTPUT" ]
}
