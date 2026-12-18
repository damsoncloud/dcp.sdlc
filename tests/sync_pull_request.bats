#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
  SCRIPT="$BATS_TEST_TMPDIR/sync_pull_request.sh"
  step_script "$BATS_TEST_DIRNAME/../.github/actions/sync_pull_request/action.yml" sync >"$SCRIPT"

  # Serves the open and closed pull requests of GH_OPEN_PULLS and GH_CLOSED_PULLS through the --jq filter, the branch's commit GH_BRANCH_COMMIT,
  # failing like gh with GH_BRANCH_ERROR and GH_BRANCH_STATUS when empty, and its tree GH_BRANCH_TREE, creates commit c0ffee and pull request 42,
  # and keeps the GraphQL request and the body
  # shellcheck disable=SC2016 # expanded by the stub
  stub gh '
args="$*"
previous=""
for arg; do
  case $previous in
    --jq) filter=$arg ;;
    --input) cp "$arg" "$STUBS/graphql.json" ;;
  esac
  case $arg in body=@*) cp "${arg#body=@}" "$STUBS/body.md" ;; esac
  previous=$arg
done
case $args in
  *"pulls -f state=open"*) printf "%s" "$GH_OPEN_PULLS" | jq -r "$filter" ;;
  *"pulls -f state=closed"*) printf "%s" "$GH_CLOSED_PULLS" | jq -r "$filter" ;;
  *git/ref/heads/*)
    if [ -z "$GH_BRANCH_COMMIT" ]; then
      echo "{\"message\":\"$GH_BRANCH_ERROR\",\"status\":\"$GH_BRANCH_STATUS\"}"
      echo "gh: $GH_BRANCH_ERROR (HTTP $GH_BRANCH_STATUS)" >&2
      exit 1
    fi
    echo "$GH_BRANCH_COMMIT" ;;
  *git/commits/*) echo "$GH_BRANCH_TREE" ;;
  "api graphql"*) echo c0ffee ;;
  "api --method PATCH repos/example/repository/pulls/"*" -f title="*)
    number=${args#*pulls/}
    echo "${number%% *} https://github.com/example/repository/pull/${number%% *}" ;;
  "api --method POST repos/example/repository/pulls "*) echo "42 https://github.com/example/repository/pull/42" ;;
  "api repos/example/repository --jq .default_branch") echo main ;;
esac'

  export STUBS
  commit_files devenv.lock "locked" obsolete.txt "obsolete"
  export HEAD_COMMIT
  HEAD_COMMIT=$(git rev-parse HEAD)
  export REPOSITORY=example/repository BRANCH=chore/upgrade BASE="" TITLE=Upgrade BODY="Body text" BODY_FILE="" COMMIT_MESSAGE="" LABEL="" \
    CLOSE_COMMENT="" REOPEN_CLOSED=false GH_OPEN_PULLS='[]' GH_CLOSED_PULLS='[]' GH_BRANCH_COMMIT="" GH_BRANCH_TREE="" \
    GH_BRANCH_ERROR="Not Found" GH_BRANCH_STATUS=404 \
    GITHUB_RUN_ID=100 GITHUB_RUN_ATTEMPT=2 RUNNER_TEMP="$BATS_TEST_TMPDIR" GITHUB_OUTPUT="$BATS_TEST_TMPDIR/github_output"
  touch "$GITHUB_OUTPUT"
}

# Change, delete and add files in the working tree
change_files() {
  printf 'locked again\n' >devenv.lock
  rm obsolete.txt
  mkdir -p .github/workflows
  printf 'name: CI\n' >.github/workflows/cicd.yaml
}

# Print the calls of the GitHub CLI stub which change the repository
changes() {
  grep -E -e '--method (POST|PATCH|DELETE)|^api graphql' "$STUBS/gh.calls" || true
}

@test "the script passes shellcheck" {
  run shellcheck --shell=bash "$SCRIPT"
  assert_success
}

@test "reopen_closed must be 'true' or 'false', and branch and title are required" {
  REOPEN_CLOSED=yes run bash "$SCRIPT"
  assert_failure
  assert_output "::error::Input reopen_closed must be 'true' or 'false', not 'yes'"
  BRANCH="" run bash "$SCRIPT"
  assert_failure
  assert_output "::error::Inputs branch and title are required"
  TITLE="" run bash "$SCRIPT"
  assert_failure
  assert_equal "$(cat "$STUBS/gh.calls")" ""
}

@test "commits the changes on top of the checked-out commit and creates the pull request" {
  change_files
  run bash "$SCRIPT"
  assert_success
  assert_equal "$(changes)" "api --method POST repos/example/repository/git/refs -f ref=refs/heads/chore/upgrade-sync-100-2 -f sha=$HEAD_COMMIT
api graphql --input $RUNNER_TEMP/sync_pull_request_request.json --jq .data.createCommitOnBranch.commit.oid
api --method POST repos/example/repository/git/refs -f ref=refs/heads/chore/upgrade -f sha=c0ffee
api --method POST repos/example/repository/pulls -f title=Upgrade -f head=chore/upgrade -f base=main -F body=@$RUNNER_TEMP/sync_pull_request_body.md --jq \"\\(.number) \\(.html_url)\"
api --method DELETE repos/example/repository/git/refs/heads/chore/upgrade-sync-100-2"
  assert_equal "$(cat "$GITHUB_OUTPUT")" "result=created
number=42
url=https://github.com/example/repository/pull/42"
  assert_equal "$(cat "$STUBS/body.md")" "Body text"
}

@test "the commit holds the changed, added and deleted files" {
  change_files
  run bash "$SCRIPT"
  assert_success
  run jq -c '.variables.input | {branch, expectedHeadOid, message, deletions: .fileChanges.deletions,
    additions: [.fileChanges.additions[] | {path, contents: (.contents | @base64d)}]}' "$STUBS/graphql.json"
  assert_output '{"branch":{"repositoryNameWithOwner":"example/repository","branchName":"chore/upgrade-sync-100-2"},"expectedHeadOid":"'"$HEAD_COMMIT"'",'\
'"message":{"headline":"Upgrade"},"deletions":[{"path":"obsolete.txt"}],'\
'"additions":[{"path":".github/workflows/cicd.yaml","contents":"name: CI\n"},{"path":"devenv.lock","contents":"locked again\n"}]}'
}

@test "force-updates the branch and updates the open pull request" {
  change_files
  GH_OPEN_PULLS='[{"number":7,"html_url":"https://github.com/example/repository/pull/7"}]' GH_BRANCH_COMMIT=beef GH_BRANCH_TREE=other \
    run bash "$SCRIPT"
  assert_success
  run changes
  assert_line "api --method PATCH repos/example/repository/git/refs/heads/chore/upgrade -f sha=c0ffee -F force=true"
  assert_line --partial "api --method PATCH repos/example/repository/pulls/7 -f title=Upgrade -F body=@"
  refute_line --partial "api --method POST repos/example/repository/pulls "
  assert_equal "$(cat "$GITHUB_OUTPUT")" "result=updated
number=7
url=https://github.com/example/repository/pull/7"
}

@test "does not commit when the branch already has the same content" {
  change_files
  git add --all
  GH_BRANCH_TREE=$(git write-tree)
  git reset --quiet
  GH_OPEN_PULLS='[{"number":7,"html_url":"https://github.com/example/repository/pull/7"}]' GH_BRANCH_COMMIT=beef run bash "$SCRIPT"
  assert_success
  assert_equal "$(changes)" "api --method PATCH repos/example/repository/pulls/7 -f title=Upgrade -F body=@$RUNNER_TEMP/sync_pull_request_body.md --jq \"\\(.number) \\(.html_url)\""
  run head -n 1 "$GITHUB_OUTPUT"
  assert_output result=unchanged
}

@test "does not open a pull request again with the title of one closed without merging" {
  change_files
  GH_CLOSED_PULLS='[{"number":3,"html_url":"https://github.com/example/repository/pull/3","title":"Upgrade","merged_at":"2026-01-01T00:00:00Z"},
    {"number":5,"html_url":"https://github.com/example/repository/pull/5","title":"Upgrade","merged_at":null},
    {"number":4,"html_url":"https://github.com/example/repository/pull/4","title":"Older upgrade","merged_at":null}]' run bash "$SCRIPT"
  assert_success
  assert_output "::notice::Pull request #5 with the title 'Upgrade' was closed without merging, so it is not opened again"
  assert_equal "$(changes)" ""
  assert_equal "$(cat "$GITHUB_OUTPUT")" "result=skipped
number=5
url=https://github.com/example/repository/pull/5"
}

@test "opens a pull request again with reopen_closed or when only merged or other titles were closed" {
  change_files
  GH_CLOSED_PULLS='[{"number":5,"html_url":"https://github.com/example/repository/pull/5","title":"Upgrade","merged_at":null}]' REOPEN_CLOSED=true \
    run bash "$SCRIPT"
  assert_success
  run head -n 1 "$GITHUB_OUTPUT"
  assert_output result=created
  : >"$GITHUB_OUTPUT"
  GH_CLOSED_PULLS='[{"number":3,"html_url":"https://github.com/example/repository/pull/3","title":"Upgrade","merged_at":"2026-01-01T00:00:00Z"},
    {"number":4,"html_url":"https://github.com/example/repository/pull/4","title":"Older upgrade","merged_at":null}]' run bash "$SCRIPT"
  assert_success
  run head -n 1 "$GITHUB_OUTPUT"
  assert_output result=created
}

@test "closes the open pull request with the comment and deletes the branch without changes" {
  GH_OPEN_PULLS='[{"number":7,"html_url":"https://github.com/example/repository/pull/7"}]' CLOSE_COMMENT="Up to date." run bash "$SCRIPT"
  assert_success
  assert_equal "$(changes)" "api --method POST repos/example/repository/issues/7/comments -f body=Up to date.
api --method PATCH repos/example/repository/pulls/7 -f state=closed
api --method DELETE repos/example/repository/git/refs/heads/chore/upgrade"
  assert_equal "$(cat "$GITHUB_OUTPUT")" "result=closed
number=7
url=https://github.com/example/repository/pull/7"
}

@test "only deletes the branch without changes and an open pull request" {
  run bash "$SCRIPT"
  assert_success
  assert_equal "$(changes)" "api --method DELETE repos/example/repository/git/refs/heads/chore/upgrade"
  assert_equal "$(cat "$GITHUB_OUTPUT")" "result=none
number=
url="
}

@test "uses the base, commit message, body file and label" {
  change_files
  printf 'From the file\n' >"$BATS_TEST_TMPDIR/body.md"
  BASE=develop COMMIT_MESSAGE="chore: commit" BODY_FILE="$BATS_TEST_TMPDIR/body.md" LABEL="example label" run bash "$SCRIPT"
  assert_success
  run changes
  assert_line --partial "-f base=develop -F body=@$BATS_TEST_TMPDIR/body.md"
  assert_line "api --method POST repos/example/repository/issues/42/labels -f labels[]=example label"
  assert_equal "$(jq -r .variables.input.message.headline "$STUBS/graphql.json")" "chore: commit"
  refute grep -q "repos/example/repository --jq .default_branch" "$STUBS/gh.calls"
}

@test "refuses to commit a symbolic link and deletes the temporary branch" {
  ln -s /etc/hostname devenv.yaml
  run bash "$SCRIPT"
  assert_failure
  assert_output "::error::Cannot commit the symbolic link devenv.yaml through the GitHub API"
  run tail -n 1 "$STUBS/gh.calls"
  assert_output "api --method DELETE repos/example/repository/git/refs/heads/chore/upgrade-sync-100-2"
  refute grep -q "^api graphql" "$STUBS/gh.calls"
}

@test "fails when the branch cannot be read for another reason than a missing branch" {
  change_files
  GH_BRANCH_ERROR="Server Error" GH_BRANCH_STATUS=500 run bash "$SCRIPT"
  assert_failure
  assert_output "::error::gh: Server Error (HTTP 500)"
  refute grep -q -e "--method POST" "$STUBS/gh.calls"
}
