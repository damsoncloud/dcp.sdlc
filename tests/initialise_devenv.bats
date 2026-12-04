#!/usr/bin/env bats

setup() {
  load test_helper
  ACTION="$BATS_TEST_DIRNAME/../.github/actions/initialise_devenv/action.yml"
}

default_devenv_version() {
  awk '/^  devenv_version:/ { input = 1 } input && /^    default:/ { gsub(/["'\'']/, "", $2); print $2; exit }' "$ACTION"
}

@test "the default devenv_version is installed from its store path on X64 runners" {
  local version pattern
  version=$(default_devenv_version)
  assert [ -n "$version" ]
  pattern="^ +${version}-X64\) installable=/nix/store/[0-9a-z]{32}-devenv-wrapped-${version#v} ;;$"
  run grep -E "${pattern//./\\.}" "$ACTION"
  assert_success
}
