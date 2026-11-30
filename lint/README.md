# lint

Lint of the workflows, the composite actions and the YAML files of a repository, with
the configuration of the organisation.

| Action           | Purpose                                                         |
| ---------------- | --------------------------------------------------------------- |
| `lint/workflows` | Lint the workflows and the composite actions with jactionlint   |
| `lint/yaml`      | Lint YAML files with yamllint and the rules of the organisation |

```yaml
jobs:
  lint:
    runs-on: ubuntu-24.04
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@<sha> # vX.Y.Z
        with:
          persist-credentials: false

      - name: Lint workflows and actions
        uses: centreon/github-actions/lint/workflows@lint/v1

      - name: Lint YAML files
        uses: centreon/github-actions/lint/yaml@lint/v1
        with:
          paths: .github/workflows .github/actions ./*/packaging/
```

Both actions run a pinned version of their tool without installing it in the runner:
with `uv` or `pipx` when the runner has one (the GitHub-hosted ones do), in a temporary
Python environment otherwise. Nothing is downloaded and piped into a shell.

## Lint workflows

[jactionlint](https://jactionlint.jdx.dev) checks the workflows, the composite actions
(`action.yml` anywhere in the repository) and the Dependabot configuration. It needs a
checkout of the repository. The action gives it the configuration of the organisation:

- **Rules**: the `correctness` profile, what actionlint checks, with shellcheck on the
  `run` scripts for its errors only. shellcheck is used when the runner has it (the
  GitHub-hosted ones do); pyflakes is off, as it was in the repositories.
- **Runner labels**: the self-hosted runners of the organisation (`runner-labels.txt`)
  are known, so `runs-on: centreon-ubuntu-26.04-small` is not reported.
- **SHA pinning**: an action, a reusable workflow or a Docker image must be pinned to a
  full commit SHA or a digest, except what the organisation releases itself
  (`ref-pinned.txt`: centreon/security-tools and centreon/github-actions), called by a
  tag or a branch. This replaces a separate pinning check and its allowlist.
- **Baseline**: `.github/jactionlint-baseline.json` is applied when the repository has
  one. Write it with `jactionlint --baseline-write` to accept the findings of today and
  only fail on new ones.

A repository adapts this in three ways:

| Need                                          | How                                                                                           |
| --------------------------------------------- | --------------------------------------------------------------------------------------------- |
| Another runner label, another tag-pinned call | The `extra_runner_labels` and `extra_ref_pinned` inputs, one entry per line                   |
| Anything else: stricter profile, ignores      | A `.github/jactionlint.yaml`, inherited after the configuration of the organisation           |
| One run with other options                    | The `arguments` input, separated by spaces: `--profile default`, `--pyflakes=pyflakes`, files |

A key of `.github/jactionlint.yaml` replaces the same key of the organisation as a
whole: a repository that sets `self-hosted-runner.labels` or the `policies` of
`unpinned-uses` there loses the ones above. Use the two inputs to add to them.

Findings are printed with their snippet, then again as annotations on the files of the
pull request. Run the same check locally with `uvx jactionlint`; it reads
`.github/jactionlint.yaml` but not the configuration of the organisation.

## Lint YAML files

[yamllint](https://yamllint.readthedocs.io) with the rules the repositories used to
write in their workflow (`rules.yml`): the default rules, without `document-start`,
`line-length` and `comments-indentation`, two-space indentation, and `truthy` as an
error on values only.

- `paths` lists files, directories or globs, separated by spaces or new lines; the
  default is `.github/workflows` and `.github/actions`. A path that does not exist is
  skipped, so one list fits several repositories.
- `config_file` replaces the rules of the organisation by a configuration of the
  repository.
- In a workflow, yamllint reports its findings as annotations by itself.

## Switching from an `actionlint.yml` workflow

| Before                                                                  | After                                             |
| ----------------------------------------------------------------------- | ------------------------------------------------- |
| `bash <(curl .../download-actionlint.bash)`, then actionlint            | `lint/workflows`                                  |
| `-ignore 'label "centreon-..." is unknown'`                             | Nothing: the labels of the organisation are known |
| Another ignored label (`documentation`, ...)                            | `extra_runner_labels`                             |
| `SHELLCHECK_OPTS: "--severity=error"`, or `-shellcheck=`                | Nothing: shellcheck reports its errors            |
| `centreon/github-actions-ensure-sha-pinned-actions` and its `allowlist` | Nothing: `lint/workflows` checks the pinning      |
| `setup-python`, `pip install yamllint`, the rules written inline        | `lint/yaml` with the same `paths`                 |

jactionlint also lints the composite actions, which actionlint does not: a repository
usually has a few findings to fix, or to record in a baseline, when it switches.
