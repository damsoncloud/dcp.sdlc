#!/usr/bin/env bash
# Pins the GitHub Actions references to DCP_SDLC_REPOSITORY in the workflows, and the DCP_SDLC_DEVENVBASE input of devenv.yaml, to the given release.
# Shared by the dcp_sdlc_upgrade devenv script and the dcp_sdlc_upgrade composite action.
set -euo pipefail

version=${1:?usage: dcp_sdlc_pin.sh <version>}

repository=${DCP_SDLC_REPOSITORY:?}
repository=${repository//./\\.}
devenvbase=${DCP_SDLC_DEVENVBASE:?}

cd "${DEVENV_ROOT:-.}"

mapfile -t files < <(git ls-files devenv.yaml '.github/workflows/*.yaml' '.github/workflows/*.yml')
if [ "${#files[@]}" -eq 0 ]; then
  exit 0
fi

sed -i -E \
  -e "s#(${repository}/\.github/[^@[:space:]]+)@[^[:space:]]+#\1@${version}#g" \
  -e "s#(github:${repository})(/[^?[:space:]]+)?\?dir=${devenvbase}#\1/${version}?dir=${devenvbase}#g" \
  "${files[@]}"
