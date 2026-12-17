#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
  SCRIPT="$BATS_TEST_TMPDIR/apply.sh"
  step_script "$BATS_TEST_DIRNAME/../.github/workflows/dcp-sdlc-upgrade.yaml" apply >"$SCRIPT"
  commit_files devenv.yaml "$(devenv_yaml /v1.0.0)" devenv.lock "locked" .github/workflows/cicd.yaml "$(workflow v1.0.0)" README.md "Readme"
  export PATCH="$BATS_TEST_TMPDIR/patch" DRY_RUN=false REPOSITORY=example/repository GITHUB_STEP_SUMMARY="$BATS_TEST_TMPDIR/summary"
  touch "$GITHUB_STEP_SUMMARY"
}

# Write the working tree's changes to the patch and discard them
save_patch() {
  # Only new files, as adding all would also stage deletions, which git diff then omits
  git ls-files -z --others --exclude-standard | xargs -0 -r git add --intent-to-add --
  git diff --binary >"$PATCH"
  git reset --quiet --hard
  git clean --quiet --force -d
}

@test "the script passes shellcheck" {
  run shellcheck --shell=bash "$SCRIPT"
  assert_success
}

@test "applies the changes of an upgrade" {
  devenv_yaml /v2.0.0 >devenv.yaml
  printf 'locked again\n' >devenv.lock
  workflow v2.0.0 >.github/workflows/cicd.yaml
  save_patch
  run bash "$SCRIPT"
  assert_success
  assert_equal "$(cat devenv.yaml)" "$(devenv_yaml /v2.0.0)"
  assert_equal "$(cat devenv.lock)" "locked again"
  assert_equal "$(cat .github/workflows/cicd.yaml)" "$(workflow v2.0.0)"
  assert_equal "$(cat "$GITHUB_STEP_SUMMARY")" ""
}

@test "an empty patch changes nothing" {
  touch "$PATCH"
  run bash "$SCRIPT"
  assert_success
  assert_equal "$(git status --porcelain)" ""
}

@test "refuses changes to other files" {
  printf 'locked again\n' >devenv.lock
  printf 'Changed\n' >README.md
  save_patch
  run bash "$SCRIPT"
  assert_failure
  assert_output "::error::The upgrade changes README.md; only devenv.yaml, devenv.lock and .github/workflows/ may change"
  assert_equal "$(git status --porcelain)" ""
}

@test "refuses to create, delete or change the mode of files" {
  printf 'name: New\n' >.github/workflows/new.yaml
  save_patch
  run bash "$SCRIPT"
  assert_failure
  assert_output "::error::The upgrade creates, deletes, renames or changes the mode of files:%0A create mode 100644 .github/workflows/new.yaml"
  rm devenv.lock
  save_patch
  run bash "$SCRIPT"
  assert_failure
  assert_output --partial "delete mode 100644 devenv.lock"
  chmod +x devenv.yaml
  save_patch
  run bash "$SCRIPT"
  assert_failure
  assert_output --partial "mode change 100644 => 100755 devenv.yaml"
  assert_equal "$(git status --porcelain)" ""
}

@test "refuses changes outside of the workflows directory" {
  sed 's#^+++ b/.github/workflows/cicd.yaml#+++ b/.github/workflows/../../README.md#' >"$PATCH" < <(
    workflow v2.0.0 >.github/workflows/cicd.yaml
    git diff
    git checkout --quiet .github/workflows/cicd.yaml
  )
  run bash "$SCRIPT"
  assert_failure
  assert_output "::error::The upgrade changes .github/workflows/../../README.md, outside of .github/workflows/"
  assert_equal "$(git status --porcelain)" ""
}

@test "a dry run reports the changes in the job summary" {
  printf 'locked again\n' >devenv.lock
  save_patch
  DRY_RUN=true run bash "$SCRIPT"
  assert_success
  run cat "$GITHUB_STEP_SUMMARY"
  assert_line --index 0 "### example/repository"
  assert_line '````diff'
  assert_line "+locked again"
}

@test "a dry run without changes reports none" {
  touch "$PATCH"
  DRY_RUN=true run bash "$SCRIPT"
  assert_success
  assert_equal "$(cat "$GITHUB_STEP_SUMMARY")" "### example/repository

No changes."
}
