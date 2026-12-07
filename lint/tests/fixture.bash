# Shared setup: a small repository, and a stand-in of uvx that records what it is asked to
# run instead of running it.

lint_fixture() {
  REPO="${BATS_TEST_TMPDIR}/repository"
  BIN="${BATS_TEST_TMPDIR}/bin"
  CALLS="${BATS_TEST_TMPDIR}/calls"
  export RUNNER_TEMP="${BATS_TEST_TMPDIR}/runner-temp"
  mkdir -p "${REPO}/.github/workflows" "$BIN" "$CALLS" "$RUNNER_TEMP"
  # tools the scripts need, so that the test controls which Python runners exist
  for tool in bash env cat mktemp rm dirname basename printf ls grep sed cp; do
    ln -s "$(command -v "$tool")" "${BIN}/${tool}" 2> /dev/null || true
  done
  cat > "${BIN}/uvx" << STUB
#!${BASH}
n=\$(ls "${CALLS}" | grep -c "^args-" || true)
printf '%s\n' "\$@" > "${CALLS}/args-\${n}"
# keep what a configuration file argument points to: the caller removes it on exit
previous=""
for argument in "\$@"; do
  if [[ "\$previous" == "--config-file" ]]; then
    cp "\$argument" "${CALLS}/config-\${n}"
    organisation=\$(sed -n 's/^  - "\\(.*organisation.yaml\\)"\$/\\1/p' "\$argument")
    [[ -n "\$organisation" ]] && cp "\$organisation" "${CALLS}/organisation-\${n}"
  fi
  previous=\$argument
done
exit "\${STUB_EXIT:-0}"
STUB
  chmod +x "${BIN}/uvx"
  REAL_PATH=$PATH
  # jactionlint looks for the repository the workflows belong to
  git init --quiet "$REPO"
  cd "$REPO"
}

# true when a real Python tool runner is available, for the tests running the real linters
real_runner() {
  PATH=$REAL_PATH command -v uvx > /dev/null || PATH=$REAL_PATH command -v pipx > /dev/null
}

# "! command" does not fail a bats test unless it is its last line: assert it
refute() {
  if "$@"; then
    echo "unexpectedly succeeded: $*"
    return 1
  fi
}
