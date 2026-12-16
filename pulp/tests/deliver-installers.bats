#!/usr/bin/env bats
# Delivery of a standalone file to the installers repositories, against curl and
# pulp stand-ins. The curl stand-in logs every url with whether it was authenticated.

setup() {
  SCRIPT="${BATS_TEST_DIRNAME}/../installers-delivery/deliver-installers.sh"
  export STUB_DIR="${BATS_TEST_TMPDIR}/stub"
  mkdir -p "${STUB_DIR}/bin"
  : > "${STUB_DIR}/calls"
  INSTALLER="${BATS_TEST_TMPDIR}/build.bin"
  echo "payload" > "$INSTALLER"

  # REPOSITORY_EXISTS=0: the repository lookup answers an empty list
  # STALE=1: the repository already holds an older build in two os segments
  # CONTENT_STATUS: what the content host answers to an authenticated request
  # UNREADABLE: an api path that fails, as on a 5xx
  # FLAKY: an api path that answers 502 twice before answering, after
  # FLAKY_SKIP requests to it answered normally
  # DENIED: an api path that answers 403
  # EXISTING=1: the lookup by sha256 and relative path finds the unit
  cat > "${STUB_DIR}/bin/curl" <<'STUB'
#!/usr/bin/env bash
url="${*: -1}"
auth=anonymous
[[ " $* " == *"Authorization: Bearer placeholder"* ]] && auth=bearer
method=GET
[[ " $* " == *" -X POST "* || " $* " == *" -d "* || " $* " == *" --data "* || " $* " == *"@"* ]] && method=POST
echo "$method $auth $url" >> "${STUB_DIR}/calls"
if [[ "$method" == POST && "$url" == */modify/ ]]; then
  for arg in "$@"; do
    [[ "$arg" == @* ]] && echo "BODY $(cat "${arg#@}")" >> "${STUB_DIR}/calls"
  done
fi
if [[ -n "${UNREADABLE:-}" && "$method" == GET && "$url" == *"$UNREADABLE"* ]]; then
  exit 22
fi
status_wanted=0
[[ " $* " == *"%{http_code}"* ]] && status_wanted=1
# without -w, the caller asked curl to fail (-f) on an error status
if [[ -n "${DENIED:-}" && "$method" == GET && "$url" == *"$DENIED"* ]]; then
  [[ "$status_wanted" == 1 ]] || exit 22
  printf '%s
%s' '{"detail": "denied"}' 403
  exit 0
fi
if [[ -n "${FLAKY:-}" && "$method" == GET && "$url" == *"$FLAKY"* ]]; then
  echo "seen $url" >> "${STUB_DIR}/calls"
  if (($(grep -c "^seen" "${STUB_DIR}/calls") > ${FLAKY_SKIP:-0} && $(grep -c "^flaky" "${STUB_DIR}/calls") < 2)); then
    echo "flaky $url" >> "${STUB_DIR}/calls"
    [[ "$status_wanted" == 1 ]] || exit 22
    printf '%s
%s' '<html>502 Bad Gateway</html>' 502
    exit 0
  fi
fi
answer() { # body, status: the status follows the body when the caller asked for it
  if [[ "$status_wanted" == 1 ]]; then
    printf '%s\n%s' "$1" "$2"
  else
    printf '%s\n' "$1"
  fi
}
case "$url" in
  */api/v3/repositories/file/file/)
    answer "{\"count\": ${REPOSITORY_EXISTS:-1}}" 200
    ;;
  */api/v3/content/file/files/)
    if [[ "$method" == POST ]]; then
      answer '{"task": "/pulp/default/api/v3/tasks/upload/"}' 202
    else
      answer '{"results": []}' 200
    fi
    ;;
  */api/v3/content/file/files/\?sha256=*)
    if [[ "${EXISTING:-0}" == 1 ]]; then
      answer '{"results": [{"pulp_href": "/pulp/default/api/v3/content/file/files/new/"}]}' 200
    else
      answer '{"results": []}' 200
    fi
    ;;
  */api/v3/tasks/upload/)
    answer '{"state": "completed", "created_resources": ["/pulp/default/api/v3/repositories/file/file/1/versions/2/", "/pulp/default/api/v3/content/file/files/new/"]}' 200
    ;;
  */api/v3/tasks/modify/)
    answer '{"state": "completed"}' 200
    ;;
  */api/v3/repositories/file/file/1/)
    answer '{"latest_version_href": "/pulp/default/api/v3/repositories/file/file/1/versions/2/"}' 200
    ;;
  */api/v3/content/file/files/\?repository_version=*)
    if [[ "${STALE:-0}" == 1 ]]; then
      answer '{"results": [{"pulp_href": "/pulp/default/api/v3/content/file/files/new/", "relative_path": "el9/build-2.bin"}, {"pulp_href": "/pulp/default/api/v3/content/file/files/old-el9/", "relative_path": "el9/build-1.bin"}, {"pulp_href": "/pulp/default/api/v3/content/file/files/old-el10/", "relative_path": "el10/build-1.bin"}]}' 200
    else
      answer '{"results": [{"pulp_href": "/pulp/default/api/v3/content/file/files/new/", "relative_path": "el9/build-2.bin"}]}' 200
    fi
    ;;
  */modify/)
    answer '{"task": "/pulp/default/api/v3/tasks/modify/"}' 202
    ;;
  https://content.invalid/*)
    # a guarded distribution only serves authenticated requests
    if [[ "$auth" == bearer ]]; then printf '%s' "${CONTENT_STATUS:-200}"; else printf '404'; fi
    ;;
  *)
    echo "unexpected url $url" >> "${STUB_DIR}/calls"
    exit 22
    ;;
esac
STUB
  # PULP_FAILURES: the repository read fails that many times first
  cat > "${STUB_DIR}/bin/pulp" <<'STUB'
#!/usr/bin/env bash
echo "pulp $*" >> "${STUB_DIR}/calls"
if (($(grep -c "^pulp " "${STUB_DIR}/calls") <= ${PULP_FAILURES:-0})); then
  echo "Error: <html>502 Bad Gateway</html>" >&2
  exit 1
fi
echo '{"pulp_href": "/pulp/default/api/v3/repositories/file/file/1/"}'
STUB
  chmod +x "${STUB_DIR}/bin/curl" "${STUB_DIR}/bin/pulp"
}

# deliver <env...> : the environment of the action step, plus the stand-in switches
deliver() {
  run env -i PATH="${STUB_DIR}/bin:${PATH}" STUB_DIR="$STUB_DIR" GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output" \
    MODULE_NAME=some-module MAJOR_VERSION=26.10 STABILITY=unstable RELEASE_TYPE= \
    INSTALLER_PATH="$INSTALLER" INSTALLER_NAME=build-2.bin INSTALLER_OS=el9 FAMILY=installers \
    PULP_URL=https://pulp.invalid PULP_CONTENT_URL=https://content.invalid \
    PULP_TOKEN=placeholder PULP_TOKEN_ISSUED_AT="$(date +%s)" "$@" \
    bash -c 'sleep() { :; }; export -f sleep; "$1"' _ "$SCRIPT"
}

@test "a file is uploaded to the repository of the public family and verified" {
  deliver
  [ "$status" -eq 0 ]
  grep -q "pulp file repository show --name installers-some-module-26.10-unstable" "${STUB_DIR}/calls"
  grep -q "https://content.invalid/default/installers/some-module/26.10/unstable/el9/build-2.bin" "${STUB_DIR}/calls"
  [[ "$output" == *"served (HTTP 200)"* ]]
}

@test "the family defaults to installers when the caller does not pass it" {
  deliver FAMILY=
  [ "$status" -eq 0 ]
  grep -q "pulp file repository show --name installers-some-module-26.10-unstable" "${STUB_DIR}/calls"
}

@test "the internal family selects its own repository and base path" {
  deliver FAMILY=installers-internal
  [ "$status" -eq 0 ]
  grep -q "pulp file repository show --name installers-internal-some-module-26.10-unstable" "${STUB_DIR}/calls"
  grep -q "https://content.invalid/default/installers-internal/some-module/26.10/unstable/el9/build-2.bin" "${STUB_DIR}/calls"
  ! grep -q "/default/installers/some-module" "${STUB_DIR}/calls"
}

@test "the served file is fetched with the token, which a guarded distribution requires" {
  deliver FAMILY=installers-internal
  [ "$status" -eq 0 ]
  grep -q "GET bearer https://content.invalid/" "${STUB_DIR}/calls"
  ! grep -q "anonymous https://content.invalid/" "${STUB_DIR}/calls"
}

@test "an unknown family is refused before any request" {
  deliver FAMILY=installers-other
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown family 'installers-other'"* ]]
  [ ! -s "${STUB_DIR}/calls" ]
}

@test "a missing repository is an error naming it, nothing is created" {
  deliver FAMILY=installers-internal REPOSITORY_EXISTS=0
  [ "$status" -eq 1 ]
  [[ "$output" == *"installers-internal-some-module-26.10-unstable does not exist"* ]]
  ! grep -q "^POST" "${STUB_DIR}/calls"
}

@test "a testing delivery needs a release type" {
  deliver STABILITY=testing
  [ "$status" -eq 1 ]
  [[ "$output" == *"release_type is 'empty'"* ]]
}

@test "a testing delivery goes to the repository of its release type" {
  deliver STABILITY=testing RELEASE_TYPE=hotfix
  [ "$status" -eq 0 ]
  grep -q "pulp file repository show --name installers-some-module-26.10-testing-hotfix" "${STUB_DIR}/calls"
}

@test "stable is refused" {
  deliver STABILITY=stable
  [ "$status" -eq 1 ]
  [[ "$output" == *"only writes the delivery tiers"* ]]
}

@test "superseded builds are removed in the delivered os segment only" {
  deliver STALE=1
  [ "$status" -eq 0 ]
  [[ "$output" == *"removing 1 superseded unit(s)"* ]]
  [[ "$output" == *"files/old-el9/"* ]]
  [[ "$output" != *"files/old-el10/"* ]]
}

@test "only the superseded units are in the removal request" {
  deliver STALE=1
  [ "$status" -eq 0 ]
  grep -qx 'BODY {"remove_content_units":\["/pulp/default/api/v3/content/file/files/old-el9/"\]}' "${STUB_DIR}/calls"
}

@test "the content href is the output of the action" {
  deliver
  [ "$status" -eq 0 ]
  grep -qx "content_href=/pulp/default/api/v3/content/file/files/new/" "${BATS_TEST_TMPDIR}/output"
}

@test "a file that is not served fails the delivery" {
  deliver CONTENT_STATUS=404
  [ "$status" -eq 1 ]
  [[ "$output" == *"build-2.bin is not served at https://content.invalid/default/installers/some-module/26.10/unstable/el9/build-2.bin"* ]]
  [ ! -s "${BATS_TEST_TMPDIR}/output" ]
}

@test "a repository that cannot be read after the upload is an error, not nothing to remove" {
  deliver STALE=1 UNREADABLE=/api/v3/repositories/file/file/1/
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not be read to remove its superseded builds"* ]]
}

@test "a content listing that fails after the upload is an error, not nothing to remove" {
  deliver STALE=1 UNREADABLE=repository_version=
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not be listed to remove its superseded builds"* ]]
  [[ "$output" != *"nothing superseded to remove"* ]]
}

@test "a repository read that hits a gateway error is retried" {
  deliver PULP_FAILURES=2
  [ "$status" -eq 0 ]
  [ "$(grep -c "pulp file repository show --name installers-some-module-26.10-unstable" "${STUB_DIR}/calls")" -eq 3 ]
}

@test "a repository that cannot be read before the upload fails the delivery, nothing is uploaded" {
  deliver PULP_FAILURES=4
  [ "$status" -eq 1 ]
  [[ "$output" == *"Cannot read repository installers-some-module-26.10-unstable after 4 attempts"* ]]
  ! grep -q "^POST" "${STUB_DIR}/calls"
}

@test "the created content is resolved through a gateway error after the upload" {
  # the first request is the task poll, which tolerates errors on its own
  deliver FLAKY=/api/v3/tasks/upload/ FLAKY_SKIP=1
  [ "$status" -eq 0 ]
  [ "$(grep -c "^flaky" "${STUB_DIR}/calls")" -eq 2 ]
  grep -qx "content_href=/pulp/default/api/v3/content/file/files/new/" "${BATS_TEST_TMPDIR}/output"
}

@test "the repository is read through a gateway error after the upload" {
  deliver STALE=1 FLAKY=/api/v3/repositories/file/file/1/
  [ "$status" -eq 0 ]
  [ "$(grep -c "^flaky" "${STUB_DIR}/calls")" -eq 2 ]
  [[ "$output" == *"removing 1 superseded unit(s)"* ]]
}

@test "the content is listed through a gateway error after the upload" {
  deliver STALE=1 FLAKY=repository_version=
  [ "$status" -eq 0 ]
  [ "$(grep -c "^flaky" "${STUB_DIR}/calls")" -eq 2 ]
  [[ "$output" == *"removing 1 superseded unit(s)"* ]]
}

@test "a content listing refused after the upload is not retried" {
  deliver STALE=1 DENIED=repository_version=
  [ "$status" -eq 1 ]
  [[ "$output" == *"answered HTTP 403"* ]]
  [[ "$output" == *"could not be listed to remove its superseded builds"* ]]
  [ "$(grep -c "GET bearer .*repository_version=" "${STUB_DIR}/calls")" -eq 1 ]
}

@test "an identical file already in pulp is reused, not uploaded again" {
  deliver EXISTING=1
  [ "$status" -eq 0 ]
  [[ "$output" == *"content unit already exists"* ]]
  grep -q "GET bearer https://pulp.invalid/default/api/v3/content/file/files/?sha256=.*&relative_path=el9%2Fbuild-2.bin" "${STUB_DIR}/calls"
  ! grep -q "^POST bearer https://pulp.invalid/default/api/v3/content/file/files/$" "${STUB_DIR}/calls"
  ! grep -q "unexpected url" "${STUB_DIR}/calls"
}

@test "the lookup of an existing unit is retried through a gateway error" {
  deliver EXISTING=1 FLAKY=sha256=
  [ "$status" -eq 0 ]
  [ "$(grep -c "^flaky" "${STUB_DIR}/calls")" -eq 2 ]
  [[ "$output" == *"content unit already exists"* ]]
  ! grep -q "^POST bearer https://pulp.invalid/default/api/v3/content/file/files/$" "${STUB_DIR}/calls"
}

@test "a lookup of an existing unit that keeps failing falls back to the upload" {
  deliver UNREADABLE=sha256=
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not look up an existing unit of build-2.bin, uploading it"* ]]
  [ "$(grep -c "^GET bearer .*sha256=" "${STUB_DIR}/calls")" -eq 4 ]
  grep -q "^POST bearer https://pulp.invalid/default/api/v3/content/file/files/$" "${STUB_DIR}/calls"
}
