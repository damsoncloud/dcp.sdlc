#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
  SCRIPT="$BATS_TEST_TMPDIR/dcp_sdlc_targets.sh"
  step_script "$BATS_TEST_DIRNAME/../.github/actions/dcp_sdlc_targets/action.yml" targets >"$SCRIPT"
  publish_releases v1.0.0 v2.0.0

  # Lists GH_REPOSITORIES through the --jq filter, serves the head commit of each repository's default branch, <name>-sha, empty for GH_EMPTY, and
  # its devenv.yaml at that commit from GH_FILES, failing for GH_FAILING
  # shellcheck disable=SC2016 # expanded by the stub
  stub gh '
case "$1 $2" in
  "api repos/"*)
    name=${2#repos/example/}
    name=${name%%/*}
    if [ "$name" = "${GH_EMPTY:-}" ]; then echo "gh: Git Repository is empty. (HTTP 409)" >&2; exit 1; fi
    [ "$2" = "repos/example/$name/git/ref/heads/main" ] && [ "$3 $4" = "--jq .object.sha" ] && echo "$name-sha" ;;
  "api --paginate")
    while (($#)); do
      if [ "$1" = --jq ]; then printf "%s" "$GH_REPOSITORIES" | jq -c "$2"; fi
      shift
    done ;;
  "api --header")
    name=${4#repos/example/}
    name=${name%%/*}
    [ "$4" = "repos/example/$name/contents/devenv.yaml?ref=$name-sha" ] || exit 1
    if [ "$name" = "${GH_FAILING:-}" ]; then echo "gh: Server Error (HTTP 500)" >&2; exit 1; fi
    if [ ! -f "$GH_FILES/$name" ]; then echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi
    cat "$GH_FILES/$name" ;;
esac'
  export GH_FILES="$BATS_TEST_TMPDIR/files"
  mkdir -p "$GH_FILES"
  devenv_yaml /v1.0.0 >"$GH_FILES/outdated"
  devenv_yaml /v2.0.0 >"$GH_FILES/latest"
  devenv_yaml /v1.0.0 >"$GH_FILES/archived"
  devenv_yaml /v1.0.0 >"$GH_FILES/opted-out"
  printf 'inputs: {}\n' >"$GH_FILES/unpinned"
  GH_REPOSITORIES=$(jq -c '{repositories: [.[] | {name: .[0], full_name: "example/\(.[0])", archived: .[1], topics: .[2], default_branch: "main"}]}' <<'JSON'
[["outdated", false, ["terraform"]], ["latest", false, null], ["archived", true, []], ["opted-out", false, ["dcp-sdlc-no-auto-upgrade"]],
 ["no-devenv", false, []], ["unpinned", false, []]]
JSON
)
  export GH_REPOSITORIES GITHUB_ACTION_PATH="$BATS_TEST_DIRNAME/../.github/actions/dcp_sdlc_targets" \
    GITHUB_OUTPUT="$BATS_TEST_TMPDIR/github_output" GITHUB_STEP_SUMMARY="$BATS_TEST_TMPDIR/summary" \
    REPOSITORIES="" UPDATE_INPUTS=always OPT_OUT_TOPIC=dcp-sdlc-no-auto-upgrade
  touch "$GITHUB_OUTPUT" "$GITHUB_STEP_SUMMARY"
}

@test "the script passes shellcheck" {
  run shellcheck --shell=bash "$SCRIPT"
  assert_success
}

@test "the action defaults to the devenv repository and devenvbase names" {
  run cat "$BATS_TEST_DIRNAME/../.github/actions/dcp_sdlc_targets/action.yml"
  assert_line "    default: $DCP_SDLC_REPOSITORY"
  assert_line "        DCP_SDLC_DEVENVBASE: $DCP_SDLC_DEVENVBASE"
}

@test "selects every pinned repository and lists the others with the reason" {
  run bash "$SCRIPT"
  assert_success
  assert_equal "$(cat "$GITHUB_OUTPUT")" 'repositories=["latest","outdated"]
targets={"latest":{"base":"latest-sha","pinned":"v2.0.0"},"outdated":{"base":"outdated-sha","pinned":"v1.0.0"}}
count=2
version=v2.0.0'
  assert_equal "$(cat "$GITHUB_STEP_SUMMARY")" "### Repositories to upgrade to $DCP_SDLC_REPOSITORY v2.0.0

| Repository | Pinned release | Result |
| --- | --- | --- |
| archived |  | skipped: archived |
| latest | v2.0.0 | upgrade |
| no-devenv |  | skipped: no devenv.yaml |
| opted-out |  | skipped: opted out with topic \`dcp-sdlc-no-auto-upgrade\` |
| outdated | v1.0.0 | upgrade |
| unpinned |  | skipped: not pinned to $DCP_SDLC_REPOSITORY |"
}

@test "with_release selects only repositories pinned to an older release" {
  UPDATE_INPUTS=with_release run bash "$SCRIPT"
  assert_success
  run sed -n '1p;3p' "$GITHUB_OUTPUT"
  assert_output 'repositories=["outdated"]
count=1'
  run grep '^| latest ' "$GITHUB_STEP_SUMMARY"
  assert_output "| latest | v2.0.0 | skipped: pinned to the latest release |"
}

@test "the opt-out topic is configurable" {
  OPT_OUT_TOPIC=terraform run bash "$SCRIPT"
  assert_success
  run head -n 1 "$GITHUB_OUTPUT"
  assert_output 'repositories=["latest","opted-out"]'
}

@test "considers only the requested repositories" {
  REPOSITORIES=$'outdated,\narchived' run bash "$SCRIPT"
  assert_success
  run head -n 1 "$GITHUB_OUTPUT"
  assert_output 'repositories=["outdated"]'
  assert_equal "$(grep -c '^| [a-z]' "$GITHUB_STEP_SUMMARY")" 2
}

@test "selects nothing when no repository is pinned" {
  REPOSITORIES=unpinned run bash "$SCRIPT"
  assert_success
  run cat "$GITHUB_OUTPUT"
  assert_output 'repositories=[]
targets={}
count=0
version=v2.0.0'
}

@test "a requested repository missing from the installation fails after the others are selected" {
  REPOSITORIES="outdated missing" run bash "$SCRIPT"
  assert_failure
  assert_output "::error::Repositories which could not be checked: 1, see the job summary"
  run head -n 1 "$GITHUB_OUTPUT"
  assert_output 'repositories=["outdated"]'
  run grep '^| missing ' "$GITHUB_STEP_SUMMARY"
  assert_output "| missing | | **failed**: not in the installation |"
}

@test "a repository which cannot be read fails after the others are selected" {
  GH_FAILING=latest run bash "$SCRIPT"
  assert_failure
  run head -n 1 "$GITHUB_OUTPUT"
  assert_output 'repositories=["outdated"]'
  run grep '^| latest ' "$GITHUB_STEP_SUMMARY"
  assert_output "| latest |  | **failed**: gh: Server Error (HTTP 500) |"
}

@test "skips empty repositories" {
  GH_EMPTY=outdated run bash "$SCRIPT"
  assert_success
  run head -n 1 "$GITHUB_OUTPUT"
  assert_output 'repositories=["latest"]'
  run grep '^| outdated ' "$GITHUB_STEP_SUMMARY"
  assert_output "| outdated |  | skipped: empty |"
}

@test "update_inputs must be 'always' or 'with_release'" {
  UPDATE_INPUTS=never run bash "$SCRIPT"
  assert_failure
  assert_output "::error::Input update_inputs must be 'always' or 'with_release', not 'never'"
  assert_equal "$(cat "$STUBS/gh.calls")" ""
}
