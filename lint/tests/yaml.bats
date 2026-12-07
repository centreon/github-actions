#!/usr/bin/env bats

load fixture

setup() {
  lint_fixture
  LINT="${BATS_TEST_DIRNAME}/../yaml/lint.sh"
  RULES="$(cd "${BATS_TEST_DIRNAME}/../yaml" && pwd)/rules.yml"
  mkdir -p .github/actions/build packaging
  printf 'name: ci\non: push\n' > .github/workflows/ci.yml
  printf 'name: build\n' > .github/actions/build/action.yml
  printf 'name: pkg\n' > packaging/pkg.yaml
}

lint() {
  run env -i PATH="$BIN" RUNNER_TEMP="$RUNNER_TEMP" YAMLLINT_VERSION=1.38.0 "$@" "$LINT"
}

real_lint() {
  run env PATH="$REAL_PATH" RUNNER_TEMP="$RUNNER_TEMP" YAMLLINT_VERSION=1.38.0 "$@" "$LINT"
}

@test "yamllint runs pinned on the workflows and the actions, with the rules of the organisation" {
  lint
  [ "$status" -eq 0 ]
  [ "$(tr '\n' ' ' < "${CALLS}/args-0")" = "--quiet --from yamllint==1.38.0 yamllint --config-file ${RULES} .github/workflows .github/actions " ]
}

@test "paths replaces the default ones, and its globs are expanded" {
  mkdir -p module/packaging
  printf 'name: m\n' > module/packaging/m.yaml
  lint PATHS=$'.github/workflows\n./*/packaging/'
  grep -qx -- ".github/workflows" "${CALLS}/args-0"
  grep -qx -- "./module/packaging/" "${CALLS}/args-0"
  refute grep -qx -- ".github/actions" "${CALLS}/args-0"
}

@test "a path that does not exist is skipped, and a glob matching nothing is dropped" {
  rm -r .github/actions
  lint PATHS=".github/workflows .github/actions ./*/nothing/"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Skipping .github/actions"* ]]
  [ "$(tail -n 1 "${CALLS}/args-0")" = ".github/workflows" ]
}

@test "nothing to lint fails" {
  lint PATHS="nowhere ./*/nothing/"
  [ "$status" -eq 3 ]
  [[ "$output" == *"none of the paths to lint exists"* ]]
  [ -z "$(ls "$CALLS")" ]
}

@test "config_file replaces the rules of the organisation, and must exist" {
  echo "extends: relaxed" > mine.yml
  lint CONFIG_FILE=mine.yml
  grep -qx -- "mine.yml" "${CALLS}/args-0"
  lint CONFIG_FILE=nowhere.yml
  [ "$status" -eq 3 ]
}

@test "real run: valid files pass and a badly indented one fails" {
  real_runner || skip "no uv nor pipx"
  real_lint
  [ "$status" -eq 0 ]
  printf 'jobs:\n   build:\n      runs-on: x\n' >> .github/workflows/ci.yml
  real_lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"indentation"* ]]
}

@test "real run: the rules accept a long line and a missing document start" {
  real_runner || skip "no uv nor pipx"
  printf 'description: %s\n' "$(printf 'x%.0s' {1..300})" >> .github/workflows/ci.yml
  real_lint
  [ "$status" -eq 0 ]
}
