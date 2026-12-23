#!/usr/bin/env bats
# Deletion of one tag of a Harbor repository, against a stand-in for curl.

DIGEST="sha256:$(printf '1%.0s' {1..64})"

setup() {
  SCRIPT="${BATS_TEST_DIRNAME}/../delete-harbor-tag/delete.sh"
  export STUB_DIR="${BATS_TEST_TMPDIR}/stub"
  mkdir -p "${STUB_DIR}/bin"
  : > "${STUB_DIR}/calls"

  # curl stand-in: logs its call, writes a body to -o and answers HTTP_CODE
  cat > "${STUB_DIR}/bin/curl" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "${STUB_DIR}/calls"
while [[ $# -gt 0 ]]; do
  [[ "$1" == -o ]] && echo '{"errors": [{"code": "STUB"}]}' > "$2"
  shift
done
printf '%s' "${HTTP_CODE:-200}"
STUB
  chmod +x "${STUB_DIR}/bin/curl"
}

delete_tag() {
  run env -i PATH="${STUB_DIR}/bin:${PATH}" STUB_DIR="$STUB_DIR" \
    REGISTRY_URL=registry.invalid/project HARBOR_USERNAME=user HARBOR_TOKEN=placeholder \
    IMAGE_NAME=image TAG=ci-1234-2 DIGEST="$DIGEST" "$@" "$SCRIPT"
}

url() {
  echo "${*: -1}"
}

called_url() {
  local call
  call=$(tail -n 1 "${STUB_DIR}/calls")
  # shellcheck disable=SC2086 # split the logged arguments
  url $call
}

@test "a deleted tag is reported" {
  delete_tag
  [ "$status" -eq 0 ]
  [[ "$output" == *"::notice::Deleted the tag image:ci-1234-2"* ]]
  [ "$(called_url)" = "https://registry.invalid/api/v2.0/projects/project/repositories/image/artifacts/${DIGEST}/tags/ci-1234-2" ]
}

@test "the tag is deleted with the credentials, not its artifact" {
  delete_tag
  grep -q -- "-u user:placeholder -X DELETE https://.*/tags/ci-1234-2$" "${STUB_DIR}/calls"
}

@test "a tag already gone is not an error" {
  delete_tag HTTP_CODE=404
  [ "$status" -eq 0 ]
  [[ "$output" == *"::notice::Tag image:ci-1234-2 already gone"* ]]
}

@test "another answer fails with the body of the response" {
  delete_tag HTTP_CODE=500
  [ "$status" -eq 1 ]
  [[ "$output" == *'"code": "STUB"'* ]]
  [[ "$output" == *"::error::Harbor answered HTTP 500 when deleting image:ci-1234-2"* ]]
}

@test "the tag is the reference when no digest is given" {
  delete_tag DIGEST=
  [ "$status" -eq 0 ]
  [ "$(called_url)" = "https://registry.invalid/api/v2.0/projects/project/repositories/image/artifacts/ci-1234-2/tags/ci-1234-2" ]
}

@test "a subpath of the project is part of the double-encoded repository" {
  delete_tag REGISTRY_URL=https://registry.invalid/project/sub/path/ IMAGE_NAME=image
  [ "$status" -eq 0 ]
  [ "$(called_url)" = "https://registry.invalid/api/v2.0/projects/project/repositories/sub%252Fpath%252Fimage/artifacts/${DIGEST}/tags/ci-1234-2" ]
}

@test "the scheme and the trailing slash of the registry are dropped" {
  delete_tag REGISTRY_URL=https://registry.invalid/project/
  [ "$status" -eq 0 ]
  [ "$(called_url)" = "https://registry.invalid/api/v2.0/projects/project/repositories/image/artifacts/${DIGEST}/tags/ci-1234-2" ]
}

@test "a registry without a project is rejected before any call" {
  local registry
  for registry in registry.invalid https://registry.invalid/; do
    delete_tag REGISTRY_URL="$registry"
    [ "$status" -eq 1 ]
    [[ "$output" == *"::error::Unable to derive the Harbor project from the registry URL"* ]]
  done
  [ ! -s "${STUB_DIR}/calls" ]
}
