# Common set-up for testing devenv scripts: each test runs in its own git repository, exported as DEVENV_ROOT, with isolated git configuration

bats_load_library bats-support
bats_load_library bats-assert

common_setup() {
  export GIT_CONFIG_GLOBAL="$BATS_TEST_TMPDIR/gitconfig" GIT_CONFIG_NOSYSTEM=1
  git config --global user.name Test
  git config --global user.email test@example.com
  git config --global init.defaultBranch main
  git config --global advice.detachedHead false

  STUBS="$BATS_TEST_TMPDIR/stubs"
  mkdir -p "$STUBS"
  PATH="$STUBS:$PATH"

  export DEVENV_ROOT="$BATS_TEST_TMPDIR/repository"
  git init --quiet "$DEVENV_ROOT"
  cd "$DEVENV_ROOT" || return
  git commit --quiet --allow-empty --message initial
}

# Replace a command with a script recording its arguments in $STUBS/<command>.calls, one call per line, and running the optional body
stub() {
  local name=$1 body=${2:-}
  printf '#!/usr/bin/env bash\necho "$*" >>"%s"\n%s\n' "$STUBS/$name.calls" "$body" >"$STUBS/$name"
  chmod +x "$STUBS/$name"
  touch "$STUBS/$name.calls"
}

# Add the files given as <path> <content> pairs to the repository and commit them
commit_files() {
  while (($#)); do
    mkdir -p "$(dirname "$1")"
    printf '%s\n' "$2" >"$1"
    git add "$1"
    shift 2
  done
  git commit --quiet --message files
}

# Create an annotated tag for each version on a new commit
tag_versions() {
  for version; do
    git commit --quiet --allow-empty --message "$version"
    git tag --annotate "$version" --message "$version"
  done
}

# Run shellcheck on the bodies of the given devenv scripts
assert_shellcheck() {
  local script
  for script; do
    run shellcheck --shell=bash "$(sed -nE 's#.* (/nix/store/[^ ]+-script) .*#\1#p' "$(command -v "$script")")"
    assert_success
  done
}

# Print the `run` script of the step with the given id in a workflow or composite action file, without the indentation of its block
step_script() {
  awk -v id="$2" '
    !found && $0 ~ "^ *(- )?id: " id "$" { found = 1; next }
    found && !indent && /^ *run: \|$/ { match($0, /^ */); indent = RLENGTH; next }
    indent {
      if ($0 !~ /^ *$/ && match($0, /^ */) && RLENGTH <= indent) exit
      print substr($0, indent + 3)
    }' "$1"
}

# Serve the given releases from a local repository instead of the dcp.sdlc GitHub repository
publish_releases() {
  local upstream="$BATS_TEST_TMPDIR/upstream"
  git init --quiet --bare "$upstream"
  git config --global url."$upstream".insteadOf "https://github.com/$DCP_SDLC_REPOSITORY"
  (
    git clone --quiet "$upstream" "$BATS_TEST_TMPDIR/releases"
    cd "$BATS_TEST_TMPDIR/releases" || exit
    if (($#)); then
      tag_versions "$@"
      git push --quiet origin --tags
    fi
  )
}

# Print a devenv.yaml with devenvbase pinned to the given ref path, e.g. /v1.0.0, or unpinned without one
devenv_yaml() {
  cat <<EOF
inputs:
  $DCP_SDLC_DEVENVBASE:
    url: github:$DCP_SDLC_REPOSITORY$1?dir=$DCP_SDLC_DEVENVBASE
    flake: false
EOF
}

# Print a workflow referencing a dcp.sdlc reusable workflow and action at the given ref
workflow() {
  cat <<EOF
jobs:
  ci:
    uses: $DCP_SDLC_REPOSITORY/.github/workflows/container-image-ci.yaml@$1
  check:
    steps:
      - uses: actions/checkout@v5
      - uses: $DCP_SDLC_REPOSITORY/.github/actions/initialise_devenv@$1
EOF
}
