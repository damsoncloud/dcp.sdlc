{ pkgs, ... }:

let
  actionReference = "damsoncloud/dcp\\.sdlc/\\.github/actions/[^@[:space:]]+@";
in
{
  packages = [
    # keep-sorted start
    (pkgs.bats.withLibraries (p: [
      p.bats-assert
      p.bats-support
    ]))
    pkgs.jq
    pkgs.openssl
    pkgs.shellcheck
    # keep-sorted end
  ];

  enterTest = "bats tests";

  # Only for tests/container-image.bats, which stubs podman and trivy
  dcp.containerImage = {
    enable = true;
    smokeTest = "true";
    run.passEnv = [ "DRY_RUN" ];
  };

  # Only for tests/terraform-module.bats, which tests the terraform_docs script; this repository has no Terraform module to document or test
  dcp.terraformModule = {
    enable = true;
    docs.enable = false;
    test.enable = false;
  };

  scripts.release_tag = {
    description = "Tag HEAD with the latest release bumped by <major|minor|patch>, move the floating major tag to it and print the release tag";
    exec = ''
      set -euo pipefail
      cd "$DEVENV_ROOT"
      version=$(version_bump "''${1:-}")
      major="v''${version%%.*}"
      # Reusable workflows reference this repository's actions by the floating major tag, which must match the release
      if git grep -qE '${actionReference}' -- .github/workflows && git grep -E '${actionReference}' -- .github/workflows | grep -vqE "@$major\b"; then
        echo "Workflows must reference this repository's actions with @$major before releasing v$version" >&2
        exit 1
      fi
      git tag --annotate "v$version" --message "Release v$version" >&2
      git tag --force --annotate "$major" --message "Latest $major release: v$version" >&2
      echo "v$version"
    '';
  };
}
