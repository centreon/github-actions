#!/usr/bin/env bats
# Promotion of a standalone file from a testing to the stable installers repository,
# against curl and pulp stand-ins. The curl stand-in logs every url with whether it was
# authenticated and given a timeout; the sleeps are recorded, not slept.

setup() {
  SCRIPT="${BATS_TEST_DIRNAME}/../installers-promotion/promote-installers.sh"
  export STUB_DIR="${BATS_TEST_TMPDIR}/stub"
  mkdir -p "${STUB_DIR}/bin"
  : > "${STUB_DIR}/calls"
  : > "${STUB_DIR}/sleeps"

  printf '#!/bin/sh\necho "$1" >> "%s"\n' "${STUB_DIR}/sleeps" > "${STUB_DIR}/bin/sleep"

  # REPOSITORY_EXISTS=0: the repository lookup answers an empty list
  # ABSENT=1: the source repository version does not hold the file
  # CONTENT_STATUS: what the content host answers to an authenticated request
  # FAIL_PATH, STATUSES: the requests to a path matching FAIL_PATH answer the statuses
  # of STATUSES in turn (000 is a timeout), then normally
  cat > "${STUB_DIR}/bin/curl" << 'STUB'
#!/usr/bin/env bash
url="${*: -1}"
auth=anonymous
[[ " $* " == *"Authorization: Bearer placeholder"* ]] && auth=bearer
timeout=no-timeout
[[ " $* " == *" --max-time "* ]] && timeout=timeout
method=GET
[[ " $* " == *" -X POST "* || " $* " == *" -d "* ]] && method=POST
echo "$method $auth $timeout $url" >> "${STUB_DIR}/calls"
if [[ "$method" == POST && "$url" == */modify/ ]]; then
  for arg in "$@"; do
    [[ "$arg" == @* ]] && echo "BODY $(cat "${arg#@}")" >> "${STUB_DIR}/calls"
  done
fi
status_wanted=0
[[ " $* " == *"%{http_code}"* ]] && status_wanted=1
if [[ -n "${FAIL_PATH:-}" && "$url" == *"$FAIL_PATH"* ]]; then
  echo "seen $url" >> "${STUB_DIR}/calls"
  read -ra codes <<< "${STATUSES:-}"
  code="${codes[$(($(grep -c "^seen " "${STUB_DIR}/calls") - 1))]:-}"
  case "$code" in
    "") ;;
    000)
      echo "curl: (28) Operation timed out" >&2
      [[ "$status_wanted" == 1 ]] && printf '\n000'
      exit 28
      ;;
    *)
      [[ "$status_wanted" == 1 ]] || exit 22
      printf '%s\n%s' "<html>$code</html>" "$code"
      exit 0
      ;;
  esac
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
  */api/v3/content/file/files/\?repository_version=*)
    if [[ "${ABSENT:-0}" == 1 ]]; then
      answer '{"results": []}' 200
    else
      answer '{"results": [{"pulp_href": "/pulp/default/api/v3/content/file/files/unit/"}]}' 200
    fi
    ;;
  */api/v3/content/file/files/unit/)
    answer '{"pulp_href": "/pulp/default/api/v3/content/file/files/unit/", "sha256": "0123abcd"}' 200
    ;;
  */api/v3/repositories/file/file/stable/modify/)
    answer '{"task": "/pulp/default/api/v3/tasks/modify/"}' 202
    ;;
  */api/v3/tasks/modify/)
    answer '{"state": "completed"}' 200
    ;;
  https://content.invalid/*)
    if [[ "$auth" == bearer ]]; then printf '%s' "${CONTENT_STATUS:-200}"; else printf '404'; fi
    ;;
  *)
    echo "unexpected url $url" >> "${STUB_DIR}/calls"
    exit 22
    ;;
esac
STUB
  # PULP_FAILURES: the repository reads fail that many times first
  # NO_VERSION=1: the source repository has no version yet
  cat > "${STUB_DIR}/bin/pulp" << 'STUB'
#!/usr/bin/env bash
echo "pulp $*" >> "${STUB_DIR}/calls"
if (($(grep -c "^pulp " "${STUB_DIR}/calls") <= ${PULP_FAILURES:-0})); then
  echo "Error: <html>502 Bad Gateway</html>" >&2
  exit 1
fi
case "$*" in
  *"--name installers-monitoring-agent-26.10-stable")
    echo '{"pulp_href": "/pulp/default/api/v3/repositories/file/file/stable/", "latest_version_href": "/pulp/default/api/v3/repositories/file/file/stable/versions/8/"}'
    ;;
  *"--name installers-monitoring-agent-26.10-testing-"*)
    if [[ "${NO_VERSION:-0}" == 1 ]]; then
      echo '{"pulp_href": "/pulp/default/api/v3/repositories/file/file/testing/", "latest_version_href": null}'
    else
      echo '{"pulp_href": "/pulp/default/api/v3/repositories/file/file/testing/", "latest_version_href": "/pulp/default/api/v3/repositories/file/file/testing/versions/3/"}'
    fi
    ;;
  *) exit 1 ;;
esac
STUB
  chmod +x "${STUB_DIR}/bin/curl" "${STUB_DIR}/bin/pulp" "${STUB_DIR}/bin/sleep"
}

# promote <env...> : the environment of the action step, plus the stand-in switches
promote() {
  run env -i PATH="${STUB_DIR}/bin:${PATH}" STUB_DIR="$STUB_DIR" \
    MODULE_NAME=monitoring-agent MAJOR_VERSION=26.10 RELEASE_TYPE=release \
    INSTALLER_NAME=centreon-monitoring-agent-26.10.3.exe INSTALLER_OS=windows \
    PULP_URL=https://pulp.invalid PULP_CONTENT_URL=https://content.invalid \
    PULP_TOKEN=placeholder PULP_TOKEN_ISSUED_AT="$(date +%s)" "$@" "$SCRIPT"
}

sleeps() {
  tr '\n' ' ' < "${STUB_DIR}/sleeps"
}

lookups() {
  grep -c "^GET bearer .*repository_version=" "${STUB_DIR}/calls"
}

@test "the unit of the testing repository is added to stable and verified" {
  promote
  [ "$status" -eq 0 ]
  grep -q "pulp file repository show --name installers-monitoring-agent-26.10-testing-release" "${STUB_DIR}/calls"
  grep -q "pulp file repository show --name installers-monitoring-agent-26.10-stable" "${STUB_DIR}/calls"
  grep -qx "POST bearer no-timeout https://pulp.invalid/pulp/default/api/v3/repositories/file/file/stable/modify/" "${STUB_DIR}/calls"
  grep -qx 'BODY {"add_content_units":\["/pulp/default/api/v3/content/file/files/unit/"\]}' "${STUB_DIR}/calls"
  grep -q "GET bearer timeout https://content.invalid/default/installers/monitoring-agent/26.10/stable/windows/centreon-monitoring-agent-26.10.3.exe" "${STUB_DIR}/calls"
  [[ "$output" == *"sha256:       0123abcd"* ]]
  [[ "$output" == *"served (HTTP 200)"* ]]
  ! grep -q "unexpected url" "${STUB_DIR}/calls"
  [ "$(sleeps)" = "" ]
}

@test "the unit is looked up in the latest version of the source, read once" {
  promote
  [ "$status" -eq 0 ]
  grep -q "repository_version=/pulp/default/api/v3/repositories/file/file/testing/versions/3/&relative_path=windows%2Fcentreon-monitoring-agent-26.10.3.exe$" "${STUB_DIR}/calls"
  # the repository record carries its latest version: no second read of the repository
  ! grep -q "GET .*/repositories/file/file/testing/$" "${STUB_DIR}/calls"
  [ "$(grep -c "^pulp " "${STUB_DIR}/calls")" -eq 2 ]
}

@test "every read of the pulp api has a timeout" {
  promote
  [ "$status" -eq 0 ]
  ! grep -q "^GET [a-z]* no-timeout .*/content/file/files/" "${STUB_DIR}/calls"
}

@test "a hotfix is promoted from the testing repository of its release type" {
  promote RELEASE_TYPE=hotfix
  [ "$status" -eq 0 ]
  grep -q "pulp file repository show --name installers-monitoring-agent-26.10-testing-hotfix" "${STUB_DIR}/calls"
}

@test "a promotion needs a release type, nothing is requested" {
  promote RELEASE_TYPE=
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::release_type must be 'release' or 'hotfix'"* ]]
  [ ! -s "${STUB_DIR}/calls" ]
}

@test "a missing repository is an error naming it, nothing is promoted" {
  promote REPOSITORY_EXISTS=0
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::pulp repository installers-monitoring-agent-26.10-testing-release does not exist"* ]]
  ! grep -q "^POST" "${STUB_DIR}/calls"
}

@test "a lookup that hits a gateway error is retried" {
  promote FAIL_PATH=repository_version= STATUSES="502"
  [ "$status" -eq 0 ]
  [ "$(lookups)" -eq 2 ]
  [ "$(sleeps)" = "5 " ]
  grep -q "^BODY" "${STUB_DIR}/calls"
}

@test "a lookup that times out is retried" {
  promote FAIL_PATH=repository_version= STATUSES="000"
  [ "$status" -eq 0 ]
  [ "$(lookups)" -eq 2 ]
  [ "$(sleeps)" = "5 " ]
  grep -q "^BODY" "${STUB_DIR}/calls"
}

@test "a lookup answered with a 404 fails at once as a lookup error, not as absent" {
  promote FAIL_PATH=repository_version= STATUSES="404"
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::GET "*"answered HTTP 404"* ]]
  [[ "$output" == *"::error::could not look up windows/centreon-monitoring-agent-26.10.3.exe in installers-monitoring-agent-26.10-testing-release"* ]]
  [[ "$output" != *"is not in"* ]]
  [ "$(lookups)" -eq 1 ]
  [ "$(sleeps)" = "" ]
  ! grep -q "^POST" "${STUB_DIR}/calls"
}

@test "a lookup that keeps failing fails after four tries as a lookup error, not as absent" {
  promote FAIL_PATH=repository_version= STATUSES="502 000 503 502"
  [ "$status" -eq 1 ]
  [[ "$output" == *"failed after 4 attempts (HTTP 502)"* ]]
  [[ "$output" == *"::error::could not look up windows/centreon-monitoring-agent-26.10.3.exe"* ]]
  [[ "$output" != *"is not in"* ]]
  [ "$(lookups)" -eq 4 ]
  [ "$(sleeps)" = "5 10 15 " ]
  ! grep -q "^POST" "${STUB_DIR}/calls"
}

@test "a file absent from the source repository is an error, nothing is promoted" {
  promote ABSENT=1
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::windows/centreon-monitoring-agent-26.10.3.exe is not in installers-monitoring-agent-26.10-testing-release."* ]]
  [ "$(lookups)" -eq 1 ]
  ! grep -q "^POST" "${STUB_DIR}/calls"
}

@test "a source repository without any version is an error" {
  promote NO_VERSION=1
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::installers-monitoring-agent-26.10-testing-release has no repository version to promote from"* ]]
  ! grep -q "^POST" "${STUB_DIR}/calls"
}

@test "a repository read that hits a gateway error is retried" {
  promote PULP_FAILURES=2
  [ "$status" -eq 0 ]
  [ "$(grep -c "pulp file repository show --name installers-monitoring-agent-26.10-testing-release" "${STUB_DIR}/calls")" -eq 3 ]
  [ "$(sleeps)" = "5 10 " ]
}

@test "a repository that cannot be read fails the promotion, nothing is promoted" {
  promote PULP_FAILURES=4
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::Cannot read repository installers-monitoring-agent-26.10-testing-release after 4 attempts"* ]]
  [[ "$output" == *"::error::could not read installers-monitoring-agent-26.10-testing-release, nothing was promoted"* ]]
  [ "$(sleeps)" = "5 10 15 " ]
  ! grep -q "^POST" "${STUB_DIR}/calls"
}

@test "the content unit is read through a timeout" {
  promote FAIL_PATH=/content/file/files/unit/ STATUSES="000"
  [ "$status" -eq 0 ]
  [ "$(grep -c "^GET bearer timeout .*/content/file/files/unit/$" "${STUB_DIR}/calls")" -eq 2 ]
  [[ "$output" == *"sha256:       0123abcd"* ]]
}

@test "a content unit that cannot be read fails the promotion, nothing is promoted" {
  promote FAIL_PATH=/content/file/files/unit/ STATUSES="502 502 502 502"
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::could not read the content unit /pulp/default/api/v3/content/file/files/unit/"* ]]
  ! grep -q "^POST" "${STUB_DIR}/calls"
}

@test "the addition to stable is retried through a gateway error" {
  promote FAIL_PATH=/stable/modify/ STATUSES="502"
  [ "$status" -eq 0 ]
  [ "$(grep -c "^BODY" "${STUB_DIR}/calls")" -eq 2 ]
  [[ "$output" == *"served (HTTP 200)"* ]]
}

@test "an addition to stable that cannot start is an error" {
  promote FAIL_PATH=/stable/modify/ STATUSES="502 502 502 502 502"
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::Repository modify failed after 5 attempts"* ]]
  [[ "$output" == *"::error::could not start adding windows/centreon-monitoring-agent-26.10.3.exe to installers-monitoring-agent-26.10-stable"* ]]
}

@test "a file that is not served fails the promotion" {
  promote CONTENT_STATUS=404
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::centreon-monitoring-agent-26.10.3.exe is not served at https://content.invalid/default/installers/monitoring-agent/26.10/stable/windows/centreon-monitoring-agent-26.10.3.exe"* ]]
}
