{
  config,
  lib,
  ...
}:

let
  python = config.languages.python;
  # Relative to the repository when inside it, so that the link survives moving the repository
  venv = lib.removePrefix "${config.devenv.root}/" config.env.UV_PROJECT_ENVIRONMENT;
in
{
  # Baseline for projects enabling Python; requires the `nixpkgs-python` input in the project's devenv.yaml
  languages.python = lib.mkIf python.enable {
    version = lib.mkDefault "3.14.8";
    uv = {
      enable = lib.mkDefault true;
      sync.enable = lib.mkDefault true;
    };
  };

  # Editors, e.g. VS Code's Python extension, find the project's venv as `.venv` in the repository; a real `.venv` is left alone
  enterShell = lib.mkIf (python.enable && python.uv.enable) ''
    if [ -L "${config.devenv.root}/.venv" ] || [ ! -e "${config.devenv.root}/.venv" ]; then
      ln -sfn "${venv}" "${config.devenv.root}/.venv"
    fi
  '';
}
