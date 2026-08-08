{
  programs.direnv = {
    enable = true;
    enableFishIntegration = true;
    nix-direnv.enable = true;
    settings.global.warn_timeout = "15s";
  };
  environment.sessionVariables = {
    DIRENV_LOG_FORMAT = "";
  };
}
