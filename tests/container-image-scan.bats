#!/usr/bin/env bats

# Tests the step of the container image scan workflow which writes the body of the vulnerability issue for the sync_issue action

setup() {
  load test_helper
  common_setup
  SCRIPT="$BATS_TEST_TMPDIR/issue.sh"
  step_script "$BATS_TEST_DIRNAME/../.github/workflows/container-image-scan.yaml" issue >"$SCRIPT"
  export SCAN=failure PUBLISHED_IMAGE="ghcr.io/example/repository:latest" RUN_URL="https://github.com/example/repository/actions/runs/1" \
    TABLE_REPORT="$BATS_TEST_TMPDIR/trivy.txt" ISSUE_BODY_FILE="$BATS_TEST_TMPDIR/vulnerabilities.md" GITHUB_OUTPUT="$BATS_TEST_TMPDIR/github_output"
  touch "$GITHUB_OUTPUT"
}

@test "the script passes shellcheck" {
  run shellcheck --shell=bash "$SCRIPT"
  assert_success
}

@test "a passed scan closes the issue" {
  SCAN=success run bash "$SCRIPT"
  assert_success
  assert_equal "$(cat "$GITHUB_OUTPUT")" "title=Fixable vulnerabilities in ghcr.io/example/repository
open=false"
}

@test "the issue title names the image without its tag, also in a registry with a port" {
  PUBLISHED_IMAGE="registry.example.com:5000/repository:v1.2.3" SCAN=success run bash "$SCRIPT"
  assert_success
  run head -n 1 "$GITHUB_OUTPUT"
  assert_output "title=Fixable vulnerabilities in registry.example.com:5000/repository"
}

@test "a scan failed before Trivy scanned the image leaves the issue unchanged" {
  touch "$TABLE_REPORT"
  run bash "$SCRIPT"
  assert_success
  assert_output "The scan failed before Trivy scanned the image; the issue is left unchanged"
  run grep -c '^open=' "$GITHUB_OUTPUT"
  assert_output 0
  assert [ ! -e "$ISSUE_BODY_FILE" ]
}

@test "a scan with vulnerabilities opens the issue with the table, which the shell does not expand" {
  # shellcheck disable=SC2016 # the table must keep the expansions literally
  printf '│ $HOME │ `id` │ $(id) │\nEOF\n' >"$TABLE_REPORT"
  run bash "$SCRIPT"
  assert_success
  assert_equal "$(cat "$GITHUB_OUTPUT")" "title=Fixable vulnerabilities in ghcr.io/example/repository
open=true"
  # shellcheck disable=SC2016
  assert_equal "$(cat "$ISSUE_BODY_FILE")" 'The [scan](https://github.com/example/repository/actions/runs/1) of `ghcr.io/example/repository:latest` finds fixable vulnerabilities which fail it. Rebuild and release the image with fixed
dependencies or base image; the issue closes once a scan passes.

```text
│ $HOME │ `id` │ $(id) │
EOF
```'
}

@test "a table longer than the issue body limit is truncated" {
  head -c 70000 /dev/zero | tr '\0' x >"$TABLE_REPORT"
  run bash "$SCRIPT"
  assert_success
  run grep '^x' "$ISSUE_BODY_FILE"
  assert_output "$(head -c 60000 /dev/zero | tr '\0' x)"
  run grep -c '^\.\.\.truncated, see the run for the full table$' "$ISSUE_BODY_FILE"
  assert_output 1
}

@test "the scan writes a SARIF report only when it is uploaded, and the table either way" {
  step_script "$BATS_TEST_DIRNAME/../.github/workflows/container-image-scan.yaml" scan >"$BATS_TEST_TMPDIR/scan.sh"
  stub podman
  stub image_scan 'echo "│ table │"'
  export GCP_ACCESS_TOKEN=""
  SARIF_FILE="" run bash -e "$BATS_TEST_TMPDIR/scan.sh"
  assert_success
  SARIF_FILE="trivy.sarif" run bash -e "$BATS_TEST_TMPDIR/scan.sh"
  assert_success
  assert_equal "$(cat "$STUBS/image_scan.calls")" "
trivy.sarif"
  assert_equal "$(cat "$TABLE_REPORT")" "│ table │"
  assert_equal "$(cat "$STUBS/podman.calls")" "pull ghcr.io/example/repository:latest
pull ghcr.io/example/repository:latest"
}

@test "the scan fails when image_scan fails, despite the table being piped" {
  step_script "$BATS_TEST_DIRNAME/../.github/workflows/container-image-scan.yaml" scan >"$BATS_TEST_TMPDIR/scan.sh"
  stub podman
  stub image_scan 'echo "│ table │"; exit 1'
  GCP_ACCESS_TOKEN="" SARIF_FILE="" run bash -e "$BATS_TEST_TMPDIR/scan.sh"
  assert_failure
}
