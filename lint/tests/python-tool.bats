#!/usr/bin/env bats

load fixture

setup() {
  lint_fixture
  TOOL="${BATS_TEST_DIRNAME}/../lib/python-tool.sh"
}

@test "uv runs the pinned package when it is there" {
  run env -i PATH="$BIN" "$TOOL" yamllint 1.38.0 yamllint --version
  [ "$status" -eq 0 ]
  [ "$(tr '\n' ' ' < "${CALLS}/args-0")" = "--quiet --from yamllint==1.38.0 yamllint --version " ]
}

@test "pipx runs it when uv is not there" {
  rm "${BIN}/uvx"
  printf '#!%s\nprintf "%%s " "$@" > "%s/pipx"\n' "$BASH" "$CALLS" > "${BIN}/pipx"
  chmod +x "${BIN}/pipx"
  run env -i PATH="$BIN" "$TOOL" jactionlint 2.7.0 jactionlint -h
  [ "$status" -eq 0 ]
  [ "$(cat "${CALLS}/pipx")" = "run --spec jactionlint==2.7.0 jactionlint -h " ]
}

@test "the status of the tool is the one of the script" {
  run env -i PATH="$BIN" STUB_EXIT=7 "$TOOL" yamllint 1.38.0 yamllint
  [ "$status" -eq 7 ]
}

@test "without uv, pipx nor a working venv it fails with its own message" {
  rm "${BIN}/uvx"
  printf '#!%s\nexit 1\n' "$BASH" > "${BIN}/python3"
  chmod +x "${BIN}/python3"
  run env -i PATH="$BIN" RUNNER_TEMP="$RUNNER_TEMP" "$TOOL" yamllint 1.38.0 yamllint
  [ "$status" -eq 3 ]
  [[ "$output" == *"yamllint cannot be installed"* ]]
}

@test "what is not a package and a version is refused" {
  run env -i PATH="$BIN" "$TOOL" "yamllint --index-url=x" 1.38.0 yamllint
  [ "$status" -eq 3 ]
  run env -i PATH="$BIN" "$TOOL" yamllint "latest; id" yamllint
  [ "$status" -eq 3 ]
  [ -z "$(ls "$CALLS")" ]
}
