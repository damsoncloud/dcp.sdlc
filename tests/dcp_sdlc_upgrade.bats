#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
  SCRIPT="$BATS_TEST_TMPDIR/dcp_sdlc_upgrade.sh"
  step_script "$BATS_TEST_DIRNAME/../.github/actions/dcp_sdlc_upgrade/action.yml" upgrade >"$SCRIPT"
  # The step runs in the repository, and its scripts are found relative to the action
  export GITHUB_ACTION_PATH="$BATS_TEST_DIRNAME/../.github/actions/dcp_sdlc_upgrade" \
    GITHUB_OUTPUT="$BATS_TEST_TMPDIR/github_output" VERSION=""
  touch "$GITHUB_OUTPUT"
  # Changes devenv.lock like `devenv update`
  # shellcheck disable=SC2016 # expanded by the stub
  stub devenv '[ "$1" = update ] && echo updated >>devenv.lock'
  commit_files devenv.yaml "$(devenv_yaml /v1.0.0)" devenv.lock "locked" .github/workflows/cicd.yaml "$(workflow v1.0.0)"
}

@test "the script passes shellcheck" {
  run shellcheck --shell=bash "$SCRIPT"
  assert_success
}

@test "the action defaults to the devenv repository and devenvbase names" {
  run cat "$BATS_TEST_DIRNAME/../.github/actions/dcp_sdlc_upgrade/action.yml"
  assert_line "    default: $DCP_SDLC_REPOSITORY"
  assert_line "        DCP_SDLC_DEVENVBASE: $DCP_SDLC_DEVENVBASE"
}

@test "pins the repository to the release and updates all devenv inputs" {
  VERSION=v2.0.0 run bash "$SCRIPT"
  assert_success
  assert_equal "$(cat devenv.yaml)" "$(devenv_yaml /v2.0.0)"
  assert_equal "$(cat .github/workflows/cicd.yaml)" "$(workflow v2.0.0)"
  assert_equal "$(cat "$STUBS/devenv.calls")" "update"
  assert_equal "$(cat "$GITHUB_OUTPUT")" "current=v1.0.0
version=v2.0.0
changed=true"
}

@test "defaults to the latest release" {
  publish_releases v1.0.0 v2.0.0
  run bash "$SCRIPT"
  assert_success
  assert_equal "$(cat devenv.yaml)" "$(devenv_yaml /v2.0.0)"
  run sed -n 2p "$GITHUB_OUTPUT"
  assert_output version=v2.0.0
}

@test "reports no changes when up to date" {
  stub devenv
  VERSION=v1.0.0 run bash "$SCRIPT"
  assert_success
  run tail -n 1 "$GITHUB_OUTPUT"
  assert_output changed=false
}

@test "upgrades the repository at the working directory, not the one of DEVENV_ROOT" {
  local repository=$DEVENV_ROOT
  cd "$BATS_TEST_TMPDIR" || return
  DEVENV_ROOT="$BATS_TEST_TMPDIR/elsewhere" VERSION=v2.0.0 run bash -c "cd '$repository' && bash '$SCRIPT'"
  assert_success
  assert_equal "$(cat "$repository/devenv.yaml")" "$(devenv_yaml /v2.0.0)"
}
