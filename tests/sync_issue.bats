#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
  SCRIPT="$BATS_TEST_TMPDIR/sync_issue.sh"
  step_script "$BATS_TEST_DIRNAME/../.github/actions/sync_issue/action.yml" sync >"$SCRIPT"

  # Lists the open issues of GH_ISSUES through the --jq filter, fails listing with GH_LIST_FAILS, and creates issue 42
  # shellcheck disable=SC2016 # expanded by the stub
  stub gh '
case "$1 $2" in
  "issue list")
    [ -z "${GH_LIST_FAILS:-}" ] || exit 1
    while (($#)); do
      if [ "$1" = --jq ]; then printf "%s" "$GH_ISSUES" | jq -r "$2"; fi
      shift
    done ;;
  "issue create") echo "https://github.com/example/repository/issues/42" ;;
esac'
  export GH_ISSUES='[{"number":3,"title":"Subject A"},{"number":5,"title":"Subject B"},{"number":7,"title":"Subject A"}]'

  export OPEN=true TITLE="Subject A" MATCH_TITLE=false BODY="Body text" BODY_FILE="" CLOSE_COMMENT="" \
    LABEL="example label" LABEL_DESCRIPTION="Example description" LABEL_COLOR=0e8a16 \
    GITHUB_OUTPUT="$BATS_TEST_TMPDIR/github_output" RUNNER_TEMP="$BATS_TEST_TMPDIR"
  touch "$GITHUB_OUTPUT"
}

# Print the calls of the GitHub CLI stub which change issues
issue_changes() {
  grep -E '^issue (create|edit|close)' "$STUBS/gh.calls" || true
}

@test "the script passes shellcheck" {
  run shellcheck --shell=bash "$SCRIPT"
  assert_success
}

@test "open and match_title must be 'true' or 'false'" {
  OPEN=yes run bash "$SCRIPT"
  assert_failure
  assert_output --partial "Input open must be 'true' or 'false', not 'yes'"
  MATCH_TITLE=1 run bash "$SCRIPT"
  assert_failure
  assert_output --partial "Input match_title must be 'true' or 'false', not '1'"
  assert_equal "$(cat "$STUBS/gh.calls")" ""
}

@test "title is required to open an issue or to match by title" {
  TITLE="" run bash "$SCRIPT"
  assert_failure
  assert_output --partial "Input title is required"
  TITLE="" OPEN=false MATCH_TITLE=true run bash "$SCRIPT"
  assert_failure
  TITLE="" OPEN=false run bash "$SCRIPT"
  assert_success
}

@test "the label is created or updated" {
  run bash "$SCRIPT"
  assert_success
  run head -n 1 "$STUBS/gh.calls"
  assert_output "label create example label --description Example description --color 0e8a16 --force"
}

@test "creates the issue with the body when none is open" {
  GH_ISSUES='[]' run bash "$SCRIPT"
  assert_success
  assert_equal "$(issue_changes)" "issue create --title Subject A --body-file $RUNNER_TEMP/sync_issue_body.md --label example label"
  assert_equal "$(cat "$RUNNER_TEMP/sync_issue_body.md")" "Body text"
  assert_equal "$(cat "$GITHUB_OUTPUT")" "number=42"
}

@test "updates the first open issue and closes the others as superseded, matching by label" {
  run bash "$SCRIPT"
  assert_success
  assert_equal "$(issue_changes)" "issue edit 3 --title Subject A --body-file $RUNNER_TEMP/sync_issue_body.md
issue close 5 --comment Superseded by #3.
issue close 7 --comment Superseded by #3."
  assert_equal "$(cat "$GITHUB_OUTPUT")" "number=3"
}

@test "matching by title leaves issues with other titles open" {
  MATCH_TITLE=true run bash "$SCRIPT"
  assert_success
  assert_equal "$(issue_changes)" "issue edit 3 --title Subject A --body-file $RUNNER_TEMP/sync_issue_body.md
issue close 7 --comment Superseded by #3."
}

@test "matching by title creates an issue when only other titles are open" {
  MATCH_TITLE=true TITLE="Subject C" run bash "$SCRIPT"
  assert_success
  assert_equal "$(issue_changes)" "issue create --title Subject C --body-file $RUNNER_TEMP/sync_issue_body.md --label example label"
}

@test "body_file takes precedence over body" {
  printf 'From the file\n' >"$BATS_TEST_TMPDIR/body.md"
  GH_ISSUES='[]' BODY_FILE="$BATS_TEST_TMPDIR/body.md" run bash "$SCRIPT"
  assert_success
  assert_equal "$(issue_changes)" "issue create --title Subject A --body-file $BATS_TEST_TMPDIR/body.md --label example label"
  assert [ ! -e "$RUNNER_TEMP/sync_issue_body.md" ]
}

@test "closes the matching issues with the comment" {
  OPEN=false MATCH_TITLE=true CLOSE_COMMENT="All clear." run bash "$SCRIPT"
  assert_success
  assert_equal "$(issue_changes)" "issue close 3 --comment All clear.
issue close 7 --comment All clear."
  assert_equal "$(cat "$GITHUB_OUTPUT")" ""
}

@test "closes the matching issues without a comment when none is given" {
  OPEN=false run bash "$SCRIPT"
  assert_success
  assert_equal "$(issue_changes)" "issue close 3
issue close 5
issue close 7"
}

@test "a failed listing of open issues fails without creating a duplicate issue" {
  GH_LIST_FAILS=1 run bash "$SCRIPT"
  assert_failure
  assert_equal "$(issue_changes)" ""
}
