# Damson Cloud Platform SDLC

Shared software development lifecycle (SDLC) components for Damson Cloud repositories: a reusable devenv base, a GitHub Actions composite action initialising
it, and reusable GitHub Actions workflows for container images and for keeping repositories up to date with this one.

## Contents

* [`devenvbase/`](devenvbase/README.md) - reusable base for devenv configurations: git hooks, Python baseline, Terraform module, container image and versioning scripts.
* [`.github/actions/initialise_devenv/`](.github/actions/initialise_devenv/action.yml) - composite action installing Nix and devenv, running `devenv test` and optionally
  authenticating to Google Cloud.
* [`.github/actions/dcp_sdlc_versions/`](.github/actions/dcp_sdlc_versions/action.yml) - composite action comparing the pinned and the latest dcp.sdlc release without Nix or
  devenv.
* [`.github/actions/github_app_token/`](.github/actions/github_app_token/action.yml) - composite action creating a GitHub App installation token with the App's private key in
  Cloud KMS, without Nix or devenv.
* [`.github/actions/dcp_sdlc_targets/`](.github/actions/dcp_sdlc_targets/action.yml), [`dcp_sdlc_upgrade/`](.github/actions/dcp_sdlc_upgrade/action.yml) and
  [`sync_pull_request/`](.github/actions/sync_pull_request/action.yml) - composite actions of the `dcp-sdlc-upgrade.yaml` workflow, selecting the repositories to upgrade,
  upgrading one and keeping its upgrade pull request.
* [`.github/workflows/`](.github/workflows/) - reusable workflows (`workflow_call`) and this repository's own CI and release workflows.

## Using dcp.sdlc in a repository

A repository pins every reference to this repository to the same release: the devenvbase input in `devenv.yaml` and all GitHub Actions references. The scripts
called by the reusable workflows come from devenvbase, so both must always move together.

```yaml
# devenv.yaml
inputs:
  devenvbase:
    url: github:damsoncloud/dcp.sdlc/v2.0.0?dir=devenvbase
    flake: false
```

```yaml
# .github/workflows/*.yaml
- uses: damsoncloud/dcp.sdlc/.github/actions/initialise_devenv@v2.0.0
```

New repositories get this set-up from the private [TEMPLATE](https://github.com/damsoncloud/TEMPLATE) repository.

### CI conventions

Each repository has a CI workflow in `.github/workflows/cicd.yaml`, triggered by pull requests and pushes to `main`. Its result is reported by a job named `ci`, the status check
required by the organisation's ruleset. Workflows calling reusable workflows add a `ci` job depending on them, as in the [example callers](#reusable-workflows), because checks of
reusable workflows are reported under the calling job's name.

Repositories splitting CI into workflows filtered by paths, e.g. `cicd.yaml` ignoring `packer/**` and `packer-cicd.yaml` running only for it, name the job of each such workflow
`ci`. A workflow skipped by its path filter reports no check, while every check named `ci` which reports must pass, so each pull request is gated by the workflows its changes
trigger. Together, the path filters must cover every change: a pull request triggering none of these workflows reports no `ci` and cannot be merged.

### Upgrades

Do not upgrade the references by hand or with Dependabot, which can only update the GitHub Actions references. Instead, run `dcp_sdlc_upgrade_pr [version]` in the repository's
devenv shell: it creates a branch, upgrades to the release, the latest by default, updates all devenv inputs, runs `devenv test` and opens a pull request.
`dcp_sdlc_upgrade [version]` only updates the references and the devenvbase lock.

The [`dcp-sdlc-upgrade.yaml`](.github/workflows/dcp-sdlc-upgrade.yaml) workflow automates the upgrade with a GitHub App, as `GITHUB_TOKEN` cannot push commits changing workflow
files. Run from one repository, it keeps one pull request, labelled `dcp.sdlc upgrade`, in each repository the App is installed on which is pinned to dcp.sdlc, upgrading it to the
latest release and updating all devenv inputs like `dcp_sdlc_upgrade_pr`. The pull request's CI validates the upgrade. A repository opts out with the `dcp-sdlc-no-auto-upgrade`
topic, and closing the pull request without merging skips that release.

The scheduled [`dcp-sdlc-check.yaml`](.github/workflows/dcp-sdlc-check.yaml) workflow of a repository instead tells when to upgrade. It validates the upgrade to the latest release
in the runner and keeps one open GitHub issue, labelled `dcp.sdlc upgrade`, with the result and the command above; the issue is closed once the repository is up to date.

Repositories with Dependabot ignore this repository:

```yaml
ignore:
  - dependency-name: damsoncloud/dcp.sdlc*
```

## Composite actions

[`initialise_devenv`](.github/actions/initialise_devenv/action.yml) prepares a GitHub Actions runner: it checks out the repository, installs Nix and devenv, configures the public
Cachix caches and runs `devenv test`. Optionally it frees disk space by deleting the runner's tool cache, caches the Nix store and Podman images and authenticates to Google Cloud
with Workload Identity Federation, after `devenv test`, so unit tests cannot depend on Google Cloud credentials. See the action's description and inputs for details.

Subsequent steps run commands in the devenv shell with `shell: devenv shell bash -- -e {0}`.

The action installs devenv from its store path in the devenv Cachix cache, which skips evaluating the devenv flake with its own nixpkgs, when the store path of the `devenv_version`
and the runner's architecture is listed in the installation step, otherwise from the flake. When upgrading the default `devenv_version`, add its store path, as the step's comment
describes.

The Nix store cache (`cache_nix_store: 'true'`) also holds the Nix user cache with flake sources, so a restored runner skips most downloads and builds of devenv and the devenv
shell. By default, it is saved only on the default branch, as a cache saved there is restorable on every branch, while one saved on another branch only there. Before saving,
garbage collection reduces the Nix store to `cache_nix_store_max_size`, 5G by default, collecting first the paths no root references, which include the build inputs of devenv;
raise it when the store size which the job's post step reports is larger, so that the restored runner does not download or build them again:

```yaml
- uses: damsoncloud/dcp.sdlc/.github/actions/initialise_devenv@v2.0.0
  with:
    cache_nix_store: 'true'
    github_access_token: ${{ github.token }}
```

[`sync_issue`](.github/actions/sync_issue/action.yml) keeps one open GitHub issue while a condition reported by a workflow holds, updating its title and body, and closes it
once the condition clears. Issues match by label, and optionally by exact title, so one label can carry an issue per subject. The `dcp-sdlc-check.yaml` and
`container-image-scan.yaml` workflows use it. See the action's description and inputs for details.

[`dcp_sdlc_versions`](.github/actions/dcp_sdlc_versions/action.yml) outputs the `current` and `latest` dcp.sdlc releases, whether the repository is `outdated` and the dcp.sdlc
`repository`, running the same [scripts](devenvbase/scripts/) as `dcp_sdlc_version` and `dcp_sdlc_latest` without installing Nix or devenv. Input `repository` defaults to
`damsoncloud/dcp.sdlc`.

[`github_app_token`](.github/actions/github_app_token/action.yml) creates an installation token of a GitHub App whose private key is imported into Cloud KMS, so the key is never a
secret of the calling repository. It authenticates to Google Cloud with Workload Identity Federation, signs the App's JSON Web Token with the `kms_key_version` and exchanges it for
a token restricted to the `repositories`, by default the current repository, and the `permissions`. Only `*` gives all repositories of the installation or all permissions of the
App, so an empty or unset value never widens the token. The key version needs an RSA PKCS#1 v1.5 SHA-256 signing algorithm, e.g. `RSA_SIGN_PKCS1_2048_SHA256`, and the
`gcp_service_account` the `roles/cloudkms.signer` role on the key. The job grants `id-token: write`. Unlike the token of `actions/create-github-app-token`, the token is not revoked
when the job ends: revoke it once it is no longer needed, as it is valid for an hour.

```yaml
- id: app-token
  uses: damsoncloud/dcp.sdlc/.github/actions/github_app_token@v2
  with:
    app_id: ${{ vars.APP_ID }}
    kms_key_version: ${{ vars.APP_KMS_KEY_VERSION }}
    gcp_workload_identity_provider: ${{ vars.GCP_WORKLOAD_IDENTITY_PROVIDER }}
    gcp_service_account: ${{ vars.GCP_SERVICE_ACCOUNT }}
    repositories: example-repository
    permissions: '{"contents": "write", "pull_requests": "write"}'
# ...
- if: ${{ always() && steps.app-token.outputs.token != '' }}
  name: Revoke the GitHub App token
  env:
    GH_TOKEN: ${{ steps.app-token.outputs.token }}
  run: gh api --method DELETE installation/token
```

[`dcp_sdlc_targets`](.github/actions/dcp_sdlc_targets/action.yml), [`dcp_sdlc_upgrade`](.github/actions/dcp_sdlc_upgrade/action.yml) and
[`sync_pull_request`](.github/actions/sync_pull_request/action.yml) are the steps of `dcp-sdlc-upgrade.yaml`. `dcp_sdlc_targets` selects the repositories of a GitHub App
installation pinned to dcp.sdlc through the GitHub API, without a checkout, and lists the skipped ones with the reason in the job summary. `dcp_sdlc_upgrade` pins a checked-out
repository to a release with the same [script](devenvbase/scripts/dcp_sdlc_pin.sh) as `dcp_sdlc_upgrade` and runs `devenv update` without entering the devenv shell.
`sync_pull_request` keeps one pull request from a branch with the changes of a checkout, like `sync_issue` keeps an issue: it commits them through the GraphQL API, so the commit is
signed by GitHub and attributed to the token's App, creates or updates the pull request, closes it without changes and does not open again one closed without merging. See the
actions' descriptions and inputs for details.

## Reusable workflows

The callers grant the listed permissions; reusable workflows cannot exceed them. `dcp-sdlc-check.yaml` and `dcp-sdlc-upgrade.yaml` restore the Nix store cache, without saving it,
unless input `cache_nix_store` is `false`. The other workflows pass inputs `cache_nix_store`, `cache_nix_store_max_size` and `cache_nix_store_save` to
[`initialise_devenv`](#composite-actions), with the same defaults.

* [`container-image-ci.yaml`](.github/workflows/container-image-ci.yaml) builds, smoke-tests and scans the container image, failing on vulnerabilities, and uploads the scan's SARIF
  report to GitHub code scanning unless input `upload_sarif` is `false`. It runs `devenv test` unless input `skip_devenv_test` is `true`. Permissions: `contents: read`, plus
  `security-events: write` with `upload_sarif`, and `actions: read` with it in private repositories.
* [`container-image-release.yaml`](.github/workflows/container-image-release.yaml) bumps the version from the latest `v*` tag, builds, smoke-tests and scans the image, pushes it to
  the registry, creates a GitHub release and opens a version bump pull request. Runs on the default branch only. Input `bump`: `major`, `minor` or `patch`. Permissions:
  `contents: write`, `pull-requests: write`, plus `packages: write` for GitHub Packages or `id-token: write` for Artifact Registry.
* [`container-image-scan.yaml`](.github/workflows/container-image-scan.yaml) scans a published image for vulnerabilities, failing on them, and uploads the scan's SARIF report to
  GitHub code scanning or, with input `upload_sarif` set to `false`, keeps one open `vulnerability scan` issue per image, whatever the scanned tag, with the fixable vulnerabilities
  which fail the scan, closed once the image is clean. Input `tag`, defaults to `latest`. Permissions: `contents: read`, plus `id-token: write` for Artifact Registry, and
  `security-events: write` with `upload_sarif`, `actions: read` with it in private repositories, or `issues: write` without it.
* [`github-release.yaml`](.github/workflows/github-release.yaml) bumps the version from the latest `v*` tag and creates a GitHub release with its `vX.Y.Z` tag, without a floating
  major tag. For repositories whose release is only the tag, e.g. Terraform modules, which the Terraform Registry publishes from their tags. Runs on the default branch only. Input
  `bump`: `major`, `minor` or `patch`. Permissions: `contents: write`.
* [`dcp-sdlc-check.yaml`](.github/workflows/dcp-sdlc-check.yaml) checks for a newer dcp.sdlc release, validates the upgrade without pushing it and keeps an upgrade issue up to
  date; it fails when the upgrade does not pass validation. Permissions: `contents: read`, `issues: write`.
* [`dcp-sdlc-upgrade.yaml`](.github/workflows/dcp-sdlc-upgrade.yaml) upgrades the repositories of a GitHub App installation pinned to dcp.sdlc, see [Upgrades](#upgrades). Job
  `targets` selects them, then for each repository, `checkout` checks it out with a read-only token, `upgrade` runs `dcp_sdlc_upgrade` without any token or `id-token: write`, as it
  runs the repository's code, and `publish` applies the changes, refusing any but content changes to `devenv.yaml`, `devenv.lock` and `.github/workflows/`, and runs
  `sync_pull_request` with a token restricted to the repository. A failed repository does not stop the others and fails the run. Inputs: the App's `app_id`, its key's
  `kms_key_version`, `gcp_workload_identity_provider` and `gcp_service_account` as for [`github_app_token`](#composite-actions); `repositories`, empty for all; `update_inputs`,
  `always` to update the devenv inputs monthly even without a new release, or `with_release`; `dry_run` to only report the changes; `opt_out_topic`, `branch`, `label` and
  `cache_nix_store`. The App needs `contents`, `pull_requests` and `workflows` write permissions. Permissions: `contents: read`, `id-token: write`. The calling repository must be
  private, as the run's artefacts, job summaries and logs contain the names and changes of the installation's private repositories.

The container image release and scan workflows use `ghcr.io/<owner>/<repository>` in GitHub Packages by default. For a private image in Artifact Registry, set `registry_image` to
the image path without a tag, and `gcp_workload_identity_provider` and `gcp_service_account` to the identity allowed to push and pull it.

Code scanning in private repositories needs [GitHub Code Security](https://docs.github.com/en/get-started/learning-about-github/about-github-advanced-security), paid per active
committer. Private repositories without it set `upload_sarif: false`: the CI workflow then fails on vulnerabilities with the Trivy table in its log, and the scheduled scan workflow
reports them in an issue.

The container image workflows require the devenvbase [`container-image` module](devenvbase/README.md#container-image-module). The release workflow opens its version bump pull
request with `GITHUB_TOKEN`, whose workflows run only once a maintainer approves them when reviewing.

Example callers:

```yaml
# .github/workflows/cicd.yaml
name: CI/CD pipeline

on:
  workflow_dispatch:
  pull_request:
  push:
    branches:
      - main

permissions:
  # `actions: read` is only required for SARIF uploads from private repositories
  actions: read
  contents: read
  security-events: write

jobs:
  container-image:
    uses: damsoncloud/dcp.sdlc/.github/workflows/container-image-ci.yaml@v2.0.0

  ci:
    if: always()
    needs: container-image
    runs-on: ubuntu-latest
    steps:
      - run: test "${{ needs.container-image.result }}" = success
```

```yaml
# .github/workflows/release.yaml
name: Release

on:
  workflow_dispatch:
    inputs:
      bump:
        description: Part of the semantic version to increase
        type: choice
        options:
          - patch
          - minor
          - major
        default: patch

permissions:
  contents: read

jobs:
  release:
    permissions:
      contents: write
      packages: write
      pull-requests: write
    uses: damsoncloud/dcp.sdlc/.github/workflows/container-image-release.yaml@v2.0.0
    with:
      bump: ${{ inputs.bump }}
```

Repositories released with `github-release.yaml` call it the same way, with `contents: write` as the only permission.

```yaml
# .github/workflows/scan.yaml
name: Vulnerability scan

on:
  schedule:
    - cron: '0 6 * * 1'
  workflow_dispatch:

permissions:
  # `actions: read` is only required for SARIF uploads from private repositories
  actions: read
  contents: read
  security-events: write

jobs:
  scan:
    uses: damsoncloud/dcp.sdlc/.github/workflows/container-image-scan.yaml@v2.0.0
```

A private repository without GitHub Code Security, whose image is published to Artifact Registry:

```yaml
# .github/workflows/scan.yaml
name: Vulnerability scan

on:
  schedule:
    - cron: '0 6 * * 1'
  workflow_dispatch:

permissions:
  contents: read
  id-token: write
  issues: write

jobs:
  scan:
    uses: damsoncloud/dcp.sdlc/.github/workflows/container-image-scan.yaml@v2.0.0
    with:
      upload_sarif: false
      registry_image: europe-west4-docker.pkg.dev/<project>/<repository>/<image>
      gcp_workload_identity_provider: projects/<number>/locations/global/workloadIdentityPools/<pool>/providers/<provider>
      gcp_service_account: <name>@<project>.iam.gserviceaccount.com
```

```yaml
# .github/workflows/dcp-sdlc-check.yaml
name: dcp.sdlc check

on:
  schedule:
    - cron: '0 5 * * 1'
  workflow_dispatch:

permissions:
  contents: read

jobs:
  check:
    permissions:
      contents: read
      issues: write
    uses: damsoncloud/dcp.sdlc/.github/workflows/dcp-sdlc-check.yaml@v2.0.0
```

```yaml
# .github/workflows/dcp-sdlc-upgrade.yaml
name: dcp.sdlc upgrade

on:
  schedule:
    - cron: '0 5 1 * *'
  workflow_dispatch:
    inputs:
      repositories:
        description: Repositories to upgrade, empty for all
        type: string
        default: ''
      dry_run:
        description: Only report the changes
        type: boolean
        default: false

permissions:
  contents: read
  id-token: write

# A run waits for the previous one instead of racing it on the upgrade branches
concurrency:
  group: dcp-sdlc-upgrade
  cancel-in-progress: false

jobs:
  upgrade:
    uses: damsoncloud/dcp.sdlc/.github/workflows/dcp-sdlc-upgrade.yaml@v2.13.0
    with:
      app_id: ${{ vars.APP_ID }}
      kms_key_version: ${{ vars.APP_KMS_KEY_VERSION }}
      gcp_workload_identity_provider: ${{ vars.GCP_WORKLOAD_IDENTITY_PROVIDER }}
      gcp_service_account: ${{ vars.GCP_SERVICE_ACCOUNT }}
      repositories: ${{ inputs.repositories }}
      dry_run: ${{ inputs.dry_run || false }}
```

## Releases

Releases follow [semantic versioning](https://semver.org/). The [`release.yaml`](.github/workflows/release.yaml) workflow, dispatched manually on `main` with the part
of the version to increase, tags `main` as `vX.Y.Z`, moves the floating major tag `vX` to it and creates a GitHub release.

The reusable workflows reference this repository's composite actions by the floating major tag, e.g. `initialise_devenv@v2`, because `GITHUB_TOKEN` cannot push commits
changing workflow files. Before a major release, change these references to the new major in a pull request; the release refuses to proceed otherwise.

## Contributing

Use the devenv environment for building, testing and running code. It ensures use of tools specific to this particular project.

* `devenv shell` starts the shell.
* `devenv test` runs the git hooks and the [bats](https://bats-core.readthedocs.io) tests of the devenv scripts and of the shell scripts of actions and workflow steps in
  [`tests/`](tests/); `bats tests` runs only the latter.

Each test runs a script in a temporary git repository with isolated git configuration. Commands with side effects outside the repository, e.g. `devenv` or `gh`,
are replaced with stubs recording their arguments, see [`tests/test_helper.bash`](tests/test_helper.bash). The tests cover the scripts as configured in this
repository's shell, which enables the container image module only for them, so branches depending on other module options, e.g. uv, are not tested. The tests of actions
and workflow steps extract the `run` script of a step by its `id` with `step_script` and run it with the environment the step would receive; the expressions around it, e.g.
`if` conditions and inputs, are only checked by actionlint.

This repository imports `./devenvbase` directly, so its shell and CI always use the working copy of devenvbase. Its
[`cicd.yaml`](.github/workflows/cicd.yaml) workflow runs `devenv test` with the working copy of the composite action.
