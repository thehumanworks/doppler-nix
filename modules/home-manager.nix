{ config, lib, ... }:

let
  cfg = config.programs.doppler;
in
{
  imports = [ ./options.nix ];

  config = lib.mkIf cfg.enable {
    home = {
      packages = cfg.finalPackages;
      sessionVariables = cfg.variables;
    };

    programs = {
      bash.initExtra = lib.mkIf cfg.shell.enable cfg.shell.hook;
      zsh.initContent = lib.mkIf cfg.shell.enable cfg.shell.hook;
      direnv.stdlib = lib.mkIf cfg.direnv.enable cfg.direnv.stdlib;
    };
  };
}
