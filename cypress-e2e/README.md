# cypress-e2e

Actions to run the Cypress e2e suites of the Centreon repositories, one feature per
matrix job, with the same results layout everywhere. A workflow lists the features, runs
each one in a matrix job, then reports on the whole run:

```yaml
jobs:
  test-list:
    outputs:
      features: ${{ steps.list.outputs.specs }}
      has_features: ${{ steps.list.outputs.has_features }}
    steps:
      - id: list
        uses: centreon/github-actions/cypress-e2e/test-list@cypress-e2e/v1
        with:
          module_name: centreon
          feature_directory: tests/e2e/features
  test-run:
    needs: [test-list]
    if: needs.test-list.outputs.has_features == 'true'
    strategy:
      matrix:
        feature: ${{ fromJson(needs.test-list.outputs.features) }}
    steps:
      # checkout, dependencies, Cypress binary, images...
      - uses: centreon/github-actions/cypress-e2e/run@cypress-e2e/v1
        with:
          working_directory: centreon/tests/e2e
          feature: ${{ matrix.feature }}
          artifact_prefix: web-alma9
  report:
    needs: [test-list, test-run]
    if: ${{ !cancelled() && needs.test-list.outputs.has_features == 'true' }}
    steps:
      - uses: centreon/github-actions/cypress-e2e/report@cypress-e2e/v1
        with:
          artifact_prefix: web-alma9
          run_result: ${{ needs.test-run.result }}
```

## Actions

| Action                  | What it does                                                                                               |
| ----------------------- | ---------------------------------------------------------------------------------------------------------- |
| `cypress-e2e/test-list` | List the features to run: every feature matching the tags, or an AI selection on pull requests             |
| `cypress-e2e/run`       | Run one feature under a timeout, collect its retries and reports, upload results, reports and Xray reports |
| `cypress-e2e/report`    | Merge the reports of a run, summarize its failures and its retried tests                                   |

The inputs and their defaults are documented in each `action.yml`.

## `cypress-e2e/run`

The calling job prepares the suite first: checkout, Node and pnpm, the dependencies, the
Cypress binary (`pulp/cypress-binary`), the registry login and the images the tests
start. The action then runs `pnpm run cypress:run` in `working_directory`:

- `--browser` is `browser`, Electron by default;
- the Cucumber tags, when `test_tags` is set, are passed with both `--env` and
  `--expose`; without them the default of the suite's script applies;
- Cypress is stopped after `timeout_minutes`, and the next steps still run: a hung
  feature uploads its reports like a failing one.

The `CYPRESS_*` variables the tests read (images, stability, ...) are set by the caller
in the `env` of the step:

```yaml
- uses: centreon/github-actions/cypress-e2e/run@cypress-e2e/v1
  with:
    working_directory: centreon/tests/e2e
    feature: ${{ matrix.feature }}
    artifact_prefix: ${{ inputs.name }}-${{ inputs.os }}
    test_tags: ${{ inputs.test_tags }}
  env:
    CYPRESS_DATABASE_IMAGE: ${{ inputs.database_image }}
    CYPRESS_WEB_IMAGE_OS: ${{ inputs.os }}
    CYPRESS_WEB_IMAGE_VERSION: ${{ steps.image_tag.outputs.tag }}
```

After the run, the action:

1. warns about each retried test and moves `results/retries.json` to
   `results/reports/<feature>-retries.json`;
2. renames `results/cucumber-logs/report.json` and `cucumber-report.json` after the
   feature, so the reports of the matrix do not overwrite each other once merged;
3. fails if `results/containers-startup-failed` exists: a container startup failure in
   a `before()` hook can leave the spec reported as passing;
4. uploads, for one day:

| Artifact                                   | Content                        | When             |
| ------------------------------------------ | ------------------------------ | ---------------- |
| `<artifact_prefix>-test-results-<feature>` | `results/`                     | the run failed   |
| `<artifact_prefix>-test-reports-<feature>` | `results/reports/*.json`       | unless cancelled |
| `<artifact_prefix>-xray-reports-<feature>` | `results/cucumber-logs/*.json` | unless cancelled |

`<feature>` is the feature path with `/` replaced by `-`, also given as the
`feature_slug` output.

## `cypress-e2e/test-list`

Lists, with the Ruby `cucumber` (installed by the action), the features of
`<module_name>/<feature_directory>` that match `tags`, `not @ignore` by default. The
`specs` output is a JSON array of their paths under `feature_directory`, without
`.feature`: the matrix values `cypress-e2e/run` takes.

With `use_ai: "true"`, on a pull request, GitHub Models picks the features from the files
the pull request changes under `module_name`, with the prompt of the action or
`prompt_file`. The answer is used only if it is a non-empty list of existing features;
otherwise every matching feature runs (`decision` is `AI` or `FULL`). `github_token` then
needs access to GitHub Models.

## `cypress-e2e/report`

Downloads the `<artifact_prefix>-test-reports-*` artifacts of the run, merges them with
`mochawesome-merge`, and writes to the job summary:

- the failed tests with their errors, when `run_result` is `failure`;
- the retried tests, also given as a warning holding their JSON for metrics.
