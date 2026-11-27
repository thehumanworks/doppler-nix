{ config, lib, ... }:

let
  cfg = config.programs.doppler;
in
{
  imports = [ ./options.nix ];

  config = lib.mkIf cfg.enable {
    environment = {
      systemPackages = cfg.finalPackages;
      inherit (cfg) variables;
    };

    programs = {
      bash.interactiveShellInit = lib.mkIf cfg.shell.enable cfg.shell.hook;
      zsh.interactiveShellInit = lib.mkIf cfg.shell.enable cfg.shell.hook;
      direnv.direnvrcExtra = lib.mkIf cfg.direnv.enable cfg.direnv.stdlib;
    };
  };
}
