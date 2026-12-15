# pulp

Delivery of rpm and deb packages, and of standalone files, to the Pulp repositories.

| Action                      | Purpose                                                                                       |
| --------------------------- | --------------------------------------------------------------------------------------------- |
| `pulp/package-delivery`     | Deliver rpm/deb packages from the actions cache to an unstable, testing or feature repository |
| `pulp/installers-delivery`  | Deliver a standalone file (an installer, a package downloaded by url) to a file repository    |
| `pulp/installers-promotion` | Promote a standalone file from its testing file repository to stable                          |
| `pulp/promote-to-stable`    | Promote the testing packages of a module to the stable repository                             |
| `pulp/setup-cli`            | Install pulp-cli and authenticate with a GitHub OIDC token                                    |
| `pulp/cypress-binary`       | Install the Cypress binary of a test job from Pulp, or from the publisher as a fallback       |
| `pulp/ci-binary`            | Download a verified file of the ci-binaries repository; the caller falls back when it cannot  |

`lib/` holds their shared scripts (repository layout, REST api, manifest, post-delivery
checks) and `tests/` their bats tests; neither is an action. The inputs and outputs of
an action are documented in its `action.yml`.

## Requirements of the calling job

- `permissions: id-token: write`: the actions authenticate to Pulp with a GitHub OIDC
  token, never with a stored credential.
- An internal runner: the Pulp api is not reachable from GitHub-hosted runners.
- An OIDC rule for the calling repository in the Pulp configuration (delivery-tooling).
  Deliveries are allowed from any ref; stable promotions only from `develop`, the
  maintenance and release branches, and tags.
- Repositories that already exist: the actions never create them, except the rpm
  feature repositories (see below).
- Inputs `pulp_url`, `pulp_content_url` and `audience` wired from the `PULP_API_URL`,
  `PULP_CONTENT_URL` and `PULP_OIDC_AUDIENCE` organization variables.

## Delivery

```yaml
deliver-pulp:
  runs-on: centreon-ubuntu-26.04-small
  permissions:
    contents: read
    id-token: write
  steps:
    - uses: centreon/github-actions/pulp/package-delivery@pulp/v1
      with:
        module_name: centreon-web
        distrib: el9
        version: "26.10"
        cache_key: ${{ github.sha }}-${{ github.run_id }}-rpm-el9
        stability: testing
        release_type: release
        is_cloud: "false"
        pulp_url: ${{ vars.PULP_API_URL }}
        pulp_content_url: ${{ vars.PULP_CONTENT_URL }}
        audience: ${{ vars.PULP_OIDC_AUDIENCE }}
```

- The packages come from the actions cache entry `cache_key`, saved by the packaging
  job as `./*.rpm` or `./*.deb`.
- `repository_name` selects the repository family: `standard` (default),
  `standard-internal`, `business`, `business-internal`, `plugins` or `connectors`.
  `plugins` and `connectors` are not versioned: leave `version` empty.
- `stability` is `unstable` or `testing`; `release_type` (`release` or `hotfix`) selects
  the testing repository.
- A testing delivery of a package version already published in stable is refused: bump
  the version.
- `delivery_type: feature` delivers rpm packages to the repositories of the ticket
  found in the branch name (`MON-12345-...`). When they do not exist yet,
  `centreon_technique_pat` is needed to request their creation. deb feature deliveries
  are skipped.
- Every delivery is verified afterwards (presence in the repository, published
  metadata, download); `verify: "false"` skips it.

## Installers delivery

```yaml
deliver-installer:
  runs-on: centreon-ubuntu-26.04-small
  permissions:
    contents: read
    id-token: write
  steps:
    - uses: centreon/github-actions/pulp/installers-delivery@pulp/v1
      with:
        module_name: monitoring-agent
        major_version: "26.10"
        stability: testing
        release_type: release
        installer_path: build/centreon-monitoring-agent-26.10.3.exe
        installer_name: centreon-monitoring-agent-26.10.3.exe
        pulp_url: ${{ vars.PULP_API_URL }}
        pulp_content_url: ${{ vars.PULP_CONTENT_URL }}
        audience: ${{ vars.PULP_OIDC_AUDIENCE }}
```

- The file is published as `<installer_os>/<installer_name>` in the file repository
  `<family>-<module_name>-<major_version>-<stability>`; `installer_os` defaults to
  `windows`.
- `family` is `installers` (default: the file is served to anyone who has its url) or
  `installers-internal` (same layout, authenticated downloads only).
- `stability` is `unstable` or `testing`; `release_type` (`release` or `hotfix`) selects
  the testing repository. Stable is reached through a promotion, not by this action.
- A repository keeps one build per `installer_os`: the delivery removes the builds it
  supersedes in that segment and leaves the other segments alone.
- Delivering the same file again reuses the content unit Pulp already holds.
- The action ends by fetching the file from its served url with the OIDC token, and
  fails if it is not served.

## Installers promotion

```yaml
promote-installer:
  runs-on: centreon-ubuntu-26.04-small
  permissions:
    contents: read
    id-token: write
  steps:
    - uses: centreon/github-actions/pulp/installers-promotion@pulp/v1
      with:
        module_name: monitoring-agent
        major_version: "26.10"
        release_type: release
        installer_name: centreon-monitoring-agent-26.10.3.exe
        pulp_url: ${{ vars.PULP_API_URL }}
        pulp_content_url: ${{ vars.PULP_CONTENT_URL }}
        audience: ${{ vars.PULP_OIDC_AUDIENCE }}
```

- Adds the unit `<installer_os>/<installer_name>` of the latest version of
  `installers-<module_name>-<major_version>-testing-<release_type>` to
  `installers-<module_name>-<major_version>-stable`: the same unit, no bytes moved.
- `release_type` (`release` or `hotfix`) is required to find the testing repository.
- The reads are retried on a 5xx or a timeout. A file absent from the testing
  repository and a lookup that cannot be answered are distinct errors; neither writes
  to stable.
- A promotion can be run again: adding a unit already in stable changes nothing.
- The action ends by fetching the file from its stable url, and fails if it is not
  served.

## Promotion

```yaml
- uses: centreon/github-actions/pulp/promote-to-stable@pulp/v1
  with:
    module_name: centreon-web
    distrib: el9
    major_version: "26.10"
    stability: stable
    release_type: release
    is_cloud: "false"
    pulp_url: ${{ vars.PULP_API_URL }}
    pulp_content_url: ${{ vars.PULP_CONTENT_URL }}
    audience: ${{ vars.PULP_OIDC_AUDIENCE }}
```

- Promotes every package of `module_name` found in the testing repository of
  `release_type`. Any `stability` other than `stable` is a dry run.
- 24.04 and 24.10 deb packages are also mirrored into their dedicated legacy stable
  repository, whose suite is the plain distribution codename.
- A promotion interrupted after the repository update can be run again.

## Cypress binary

```yaml
e2e-test:
  runs-on: ubuntu-26.04
  permissions:
    contents: read
    id-token: write
  steps:
    # after the checkout and the installation of the dependencies
    - uses: centreon/github-actions/pulp/cypress-binary@pulp/v1
      with:
        working_directory: centreon/tests/e2e
        pulp_content_url: ${{ vars.PULP_CONTENT_URL }}
        audience: ${{ vars.PULP_OIDC_AUDIENCE }}
```

- Install the dependencies with `CYPRESS_INSTALL_BINARY: "0"` first: the action reads the
  Cypress version from `working_directory` and installs that binary.
- The binary comes from the archive `cypress/<version>/linux-x64/cypress.tar.zst` of the
  `installers-internal/ci-binaries` file repository, read with the OIDC token of the job
  and extracted into the Cypress cache folder. delivery-tooling publishes the archives.
- The action only reads the content url, so it also runs on a GitHub-hosted runner. The
  calling repository needs a download rule in the Pulp configuration.
- Whenever the archive cannot be installed, the binary is downloaded from the publisher,
  with retries: a pull request from a fork has no token, and a new Cypress version is
  only published in Pulp the next night. The `source` output tells which one was used.
- The action ends with `cypress verify`, retried when it fails: it times out now and then
  on a slow runner.

## CI binary

```yaml
build:
  runs-on: ubuntu-26.04
  permissions:
    contents: read
    id-token: write
  steps:
    - id: maven
      uses: centreon/github-actions/pulp/ci-binary@pulp/v1
      with:
        path: maven/3.9.16/noarch/apache-maven-3.9.16-bin.tar.gz
        checksum: sha512:${{ env.MAVEN_SHA512 }}
        destination: ${{ runner.temp }}/maven/apache-maven-3.9.16-bin.tar.gz
        pulp_content_url: ${{ vars.PULP_CONTENT_URL }}
        audience: ${{ vars.PULP_OIDC_AUDIENCE }}

    - if: steps.maven.outputs.source != 'pulp'
      run: echo "download it from its publisher, and verify the same checksum"
```

- `path` is `<tool>/<x.y.z>/<platform>/<file>` in the `installers-internal/ci-binaries`
  file repository, read with the OIDC token of the job. delivery-tooling publishes the
  files.
- `checksum` (`sha256:<hex>` or `sha512:<hex>`) comes from the calling repository: Pulp
  is not a source of trust. The file is written to `destination` only once verified.
- Whenever the file cannot be served (a pull request from a fork has no token, a
  version not published yet, Pulp down, a wrong checksum), the step logs a warning and
  succeeds with `source=none`: the caller falls back to its own download.
  `fail_on_error: "true"` fails the step instead. A malformed input always fails it.
- Runs in minimal containers: bash, sed and coreutils, with curl or wget; no jq. The
  token is never sent to the storage Pulp redirects to.
- The action only reads the content url, so it also runs on a GitHub-hosted runner. The
  calling repository needs a download rule in the Pulp configuration.
