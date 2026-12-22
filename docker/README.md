# docker

Actions to build a Docker image once, as a candidate, and give it its validated tags
only after the tests passed, by digest and without a rebuild. A workflow computes the
tags, pushes the candidate, tests it, promotes it, then deletes the candidate tag:

```yaml
jobs:
  dockerize:
    outputs:
      tag: ${{ steps.tags.outputs.tag }}
      push_tag: ${{ steps.tags.outputs.push_tag }}
      candidate: ${{ steps.tags.outputs.candidate }}
      guard_ref: ${{ steps.tags.outputs.guard_ref }}
      additional_tag: ${{ steps.tags.outputs.additional_tag }}
      version_tag: ${{ steps.tags.outputs.version_tag }}
      line_tag: ${{ steps.tags.outputs.line_tag }}
      digest: ${{ steps.build.outputs.digest }}
    steps:
      - id: tags
        uses: centreon/github-actions/docker/compute-docker-candidate-tag@docker/v1
        with:
          ref: ${{ github.head_ref || github.ref_name }}
          ref_type: ${{ github.ref_type }}
          major_version: "26.10"
          minor_version: "0"
      # registry login, buildx, then the build pushes <image>:<push_tag>
      - id: build
        uses: docker/build-push-action@<sha> # vX.Y.Z
        with:
          tags: ${{ vars.REGISTRY }}/my-image:${{ steps.tags.outputs.push_tag }}
          push: true

  # the tests of the candidate, by its push_tag or its digest

  promote:
    needs: [dockerize, tests]
    if: needs.dockerize.outputs.candidate == 'true'
    steps:
      # registry login and buildx
      - uses: centreon/github-actions/docker/promote-docker-candidate@docker/v1
        with:
          image: ${{ vars.REGISTRY }}/my-image
          digest: ${{ needs.dockerize.outputs.digest }}
          tags: |
            ${{ needs.dockerize.outputs.tag }}
            ${{ needs.dockerize.outputs.additional_tag }}
            ${{ needs.dockerize.outputs.version_tag }}
            ${{ needs.dockerize.outputs.line_tag }}
          guard_ref: ${{ needs.dockerize.outputs.guard_ref }}
          guard_paths: |
            my-image/*
          sha: ${{ github.sha }}
          github_token: ${{ secrets.GITHUB_TOKEN }}

  cleanup:
    needs: [dockerize, promote]
    if: ${{ !cancelled() && startsWith(needs.dockerize.outputs.push_tag, 'ci-') }}
    steps:
      - uses: centreon/github-actions/docker/delete-harbor-tag@docker/v1
        with:
          registry_url: ${{ vars.REGISTRY }}
          username: ${{ secrets.REGISTRY_USERNAME }}
          password: ${{ secrets.REGISTRY_TOKEN }}
          image_name: my-image
          tag: ${{ needs.dockerize.outputs.push_tag }}
          digest: ${{ needs.dockerize.outputs.digest }}
```

## Actions

| Action                                | What it does                                                                           |
| ------------------------------------- | -------------------------------------------------------------------------------------- |
| `docker/compute-docker-candidate-tag` | Compute the tag a build pushes and the tags its promotion applies                      |
| `docker/promote-docker-candidate`     | Apply the validated tags to the candidate by digest, then check each of them           |
| `docker/delete-harbor-tag`            | Delete one tag of a Harbor repository, not its artifact; a missing tag is not an error |

The inputs and outputs are documented in each `action.yml`.

## Tag rules

`compute-docker-candidate-tag` reads the raw ref and its type. On run `<run_id>`, attempt
`<attempt>`, with `major_version` 26.10 and `minor_version` 3:

| Ref                                                                  | `push_tag`              | `tag`             | Other tags                                                                | `guard_ref` |
| -------------------------------------------------------------------- | ----------------------- | ----------------- | ------------------------------------------------------------------------- | ----------- |
| `develop`                                                            | `ci-<run_id>-<attempt>` | `develop-26.10`   | `additional_tag`: `develop`                                               | the branch  |
| `dev-26.10.x`                                                        | `ci-<run_id>-<attempt>` | `26.10`           |                                                                           | the branch  |
| `release-26.10-next`, `hotfix-26.10-next`                            | `ci-<run_id>-<attempt>` | the branch        | `version_tag`: `26.10.3`                                                  | the branch  |
| tag `testing-<cloud\|onprem>-<release\|hotfix>-<YYYYMMDD>-26.10-<n>` | `ci-<run_id>-<attempt>` | the tag           | `version_tag`: `26.10.3`, `line_tag`: `release-26.10-next` (or `hotfix-`) | empty       |
| any other ref                                                        | `tag`                   | the sanitized ref |                                                                           | empty       |

- `candidate` is `true` when `push_tag` is a `ci-*` candidate. The candidate tag is
  computed from the run, so a re-run of the failed jobs keeps it.
- Sanitizing replaces every run of characters other than letters, digits, `_`, `.` and
  `-` by `-`, drops the leading `.` and `-`, squeezes the dashes and keeps 128
  characters. A ref that gives nothing fails.
- Any other ref whose tag looks like a validated or candidate one is rejected, so a
  branch never overwrites them: `develop`, `develop-X.Y`, `X.Y`, `X.Y.Z`,
  `release-X.Y-next`, `hotfix-X.Y-next`, `testing-cloud-*`, `testing-onprem-*`, `ci-*`.

## Promotion

`promote-docker-candidate` needs a registry login and buildx in the job. It copies the
index of `image@digest` to every tag of `tags` with one
`docker buildx imagetools create`, then fails unless each tag resolves to `digest`.
Empty entries of `tags` are ignored; no tag at all is not an error. The `promoted`
output tells whether a tag was applied.

When `guard_ref` is set, a race guard first compares `sha` with that branch through
the GitHub API (`github_token`, `contents: read`):

- `sha` is still its head: the tags are promoted;
- the branch moved, but no newer commit touches a `guard_paths` glob (one per line,
  matched like a `case` pattern, `*` crossing `/`): the tags are promoted;
- a newer commit touches one, the branch moved by 300 files or more, or `sha` is no
  longer on the branch: the tags are left to the newer run.

With an empty `guard_paths`, no newer commit blocks the promotion: set it whenever
`guard_ref` is set.

## Harbor cleanup

`delete-harbor-tag` deletes the candidate tag once the image is promoted or rejected.
It deletes the tag through the Harbor API, never the artifact, which would drop the
other tags of the same digest. `registry_url` is `host/project`, optionally followed by
a subpath that prefixes `image_name`; a scheme is accepted. `digest` selects the
artifact, the tag is used when it is empty. HTTP 404 means the tag is already gone; any
other answer than 200 fails the step with the body of the response.
