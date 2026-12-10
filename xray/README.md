# xray

Actions to import test results into [Xray Cloud](https://docs.getxray.app/) and keep its
Tests in line with the test code: Test Plan lookup or creation, JUnit merge, Test
Execution fields, enrichment of the imported Tests, and sync of the e2e scenarios.

```yaml
- uses: centreon/github-actions/xray/auth@xray/v1
```

The Node scripts use only Node built-in modules and the global `fetch`. Every action that
runs one installs Node 24 with `actions/setup-node` first, so it also works in a container
or on a self-hosted runner without Node; later steps of the job get that Node too. The Xray and Jira credentials are always
passed as inputs, from the secrets of the calling repository.

## Actions

| Action                       | What it does                                                                                             |
| ---------------------------- | -------------------------------------------------------------------------------------------------------- |
| `xray/auth`                  | Authenticate to Xray Cloud; output `xray_token` (masked)                                                 |
| `xray/test-plan-summary`     | Name the Test Plan of a run (`RELEASE OSS 27.01`); outputs `summary` and `run_type`                      |
| `xray/prepare-graphql-vars`  | Build the variables of a Test Plan operation; output `graphql_vars`                                      |
| `xray/graphql`               | Run `get-test-plan` or `create-test-plan`; output `response`                                             |
| `xray/normalize-environment` | Map component, OS, database, browser and test types to their Xray names; outputs `xray_normalized_*`     |
| `xray/merge-junit`           | Merge the JUnit reports of a directory into one file, with stable testcase names and classnames          |
| `xray/test-execution-fields` | Write the Jira fields of the Test Execution created by a multipart import                                |
| `xray/enrich-tests`          | Set component, labels and Test Type on the Tests of a Test Execution, Test Plan or JQL, and resolve them |
| `xray/provision-tests`       | Create a Test for each untagged e2e scenario and write its `@<KEY>` tag back                             |
| `xray/sync-gherkin`          | Rewrite the Gherkin definition of the Tests whose tagged scenario changed                                |

The inputs and their defaults are documented in each `action.yml`.

## Typical flows

Get or create the Test Plan of a run:

```yaml
- id: auth
  uses: centreon/github-actions/xray/auth@xray/v1
  with:
    client_id: ${{ secrets.XRAY_CLIENT_ID }}
    client_secret: ${{ secrets.XRAY_CLIENT_SECRET }}
- id: summary
  uses: centreon/github-actions/xray/test-plan-summary@xray/v1
  with:
    project_type: OSS
    major_version: "27.01"
- id: vars
  uses: centreon/github-actions/xray/prepare-graphql-vars@xray/v1
  with:
    project_key: MON
    issue_type: Test Plan
    summary: ${{ steps.summary.outputs.summary }}
- id: plan
  uses: centreon/github-actions/xray/graphql@xray/v1
  with:
    graphql_operation: get-test-plan
    variables: ${{ steps.vars.outputs.graphql_vars }}
    xray_token: ${{ steps.auth.outputs.xray_token }}
```

Import JUnit results: `normalize-environment`, `merge-junit`, `test-execution-fields`,
the multipart import of the two files, then `enrich-tests` on the created Test Execution.

## Behavior worth knowing

- **One run type.** `test-plan-summary` and `test-execution-fields` share
  `lib/run-type.js`: a scheduled run is `NIGHTLY`; `hotfix*` and `release*` branches, and
  the `testing-cloud-hotfix-*` and `testing-cloud-release-*` tags cloud releases are
  tested from, are `HOTFIX` and `RELEASE`; anything else is `COMMON`. Their `run_type`
  input forces it.
- **Stable Test identity.** Xray identifies an imported Test by `<classname>.<name>`.
  `merge-junit` with `classname_prefix` writes `<prefix>/<.bru file path>`, which does not
  change across Bruno versions, and names each testcase after its folder, request and
  assertion.
- **No duplicated Tests.** `provision-tests` never replays a Test creation (a 5xx may
  hide a write that happened) and writes each tag as soon as its Test exists.
  `merge-junit` never merges its own output again.
- **One reading of a scenario.** `provision-tests` and `sync-gherkin` share
  `lib/gherkin.js`: a Test is created with the definition the sync compares with
  (steps and Examples, comments dropped, doc string content kept).
- **Test Plan lookup.** `graphql` with `get-test-plan` returns only the plans whose
  summary is exactly the one asked, without its outer spaces as Jira stores it. It reads
  every plan the text search matches, 100 at a time, and fails when it cannot read them
  all, rather than let the caller create a duplicate.
- **Retries and timeouts.** Network errors, timeouts (60 s, `XRAY_HTTP_TIMEOUT_MS`),
  429 and 5xx are retried; client errors fail at once. A Jira transition is never
  replayed: after a failure the status is read again.
- **No default assignee or Test Plan.** `test-execution-fields` leaves the Test
  Execution unassigned unless `assignee_id` is given, and unlinked unless
  `test_plan_key` is.
- **Checked inputs.** Project keys, Test Plan and Test Execution references must be Jira
  keys (or issue ids); `jira_url` must be an https URL. The credentials are read from the
  environment, never from a command line.
- **What enrich-tests reports.** A test type that does not apply, or a status that
  stops short of the target, is a warning counted as "partially enriched"; a failed
  field update fails the job.
- **Components.** `normalize-environment` knows the components of `centreon/centreon`
  and `centreon/centreon-modules`; an unknown one becomes `UNKNOWN_COMPONENT`. Add a new
  component to `mapping-normalize.sh`.

## Tests

```shell
npx bats xray/tests
```

The shell scripts run against a `curl` stand-in, the Node client against a local HTTP
stand-in (`tests/stub-server.js`, reached through `XRAY_GRAPHQL_URL`).
