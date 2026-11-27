# `programs.doppler`, shared by the Home Manager and NixOS modules. Each of them puts
# `finalPackages`, `variables` and the shell code where its side keeps such things.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib) mkOption types;
  cfg = config.programs.doppler;
  dopplerLib = import ../lib {
    inherit pkgs;
    doppler = cfg.package;
  };

  nullOr =
    type: description:
    mkOption {
      type = types.nullOr type;
      default = null;
      inherit description;
    };

  syncedFile = types.submodule {
    options = {
      preset = nullOr (types.enum [
        "pi"
        "codex"
      ]) "Settings for a known tool; the options below override it.";
      secret = nullOr types.str "Secret that holds the file.";
      file = nullOr types.str "The login file; a leading `~/` is the home directory.";
      envelope = nullOr types.str "Key the file is stored under in the secret.";
      timeKey = nullOr types.str "Key whose later value marks the newer copy (default: `expires`).";
      perEntry = nullOr types.bool "Whether the file is an object of credentials, each merged on its own (the default), or one credential.";
      lockDir = nullOr types.str "Lock directory the program takes on the file (default: `<file>.lock`).";
      lockFile = nullOr types.str "File the program locks with `flock` instead.";
      ephemeral = nullOr types.bool "Whether to delete the file once its last user exits and Doppler holds all of it.";
      syncInterval = nullOr types.ints.unsigned "Seconds between reads of the secret while the program runs (default: 30); 0 syncs only before and after it.";
      flags = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Further `doppler-auth-sync` options.";
      };
    };
  };

  launcher = types.submodule (
    { name, config, ... }:
    {
      options = {
        name = mkOption {
          type = types.str;
          default = name;
          description = "Name of the command.";
        };
        program = mkOption {
          type = types.either types.package types.str;
          example = lib.literalExpression "pkgs.gh";
          description = "The program to run: a package (its main program) or a path.";
        };
        project = nullOr types.str "Doppler project.";
        config = nullOr types.str "Doppler config: the launcher gets this config's secrets and no other.";
        secrets = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "Pass only these secrets; all of the config's when empty.";
        };
        syncedFile = nullOr syncedFile ''
          A login file of the program to share across machines through one secret of the
          config (`doppler-auth-sync --help`). `project` and `config` may then come from
          the preset.
        '';
        install = mkOption {
          type = types.bool;
          default = true;
          description = "Whether to put the launcher on PATH. Turn it off when another option takes `package`.";
        };
        package = mkOption {
          type = types.package;
          readOnly = true;
          description = "The launcher, e.g. for another module's `package` option.";
        };
      };

      config.package =
        if config.syncedFile == null then
          dopplerLib.withSecrets {
            inherit (config)
              name
              project
              config
              program
              secrets
              ;
          }
        else
          dopplerLib.withSyncedFile (
            {
              inherit (config)
                name
                project
                config
                program
                secrets
                ;
            }
            // config.syncedFile
          );
    }
  );
in
{
  options.programs.doppler = {
    enable = lib.mkEnableOption "the Doppler CLI with its launchers and shell integration";
    package = lib.mkPackageOption pkgs "doppler" { };

    project = nullOr types.str "Default project for bare `doppler` commands (`DOPPLER_PROJECT`).";
    config = nullOr types.str "Default config for bare `doppler` commands (`DOPPLER_CONFIG`).";

    tools.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Whether to put `doppler-auth-sync` and `doppler-env` on PATH.";
    };

    launchers = mkOption {
      type = types.attrsOf launcher;
      default = { };
      example = lib.literalExpression ''
        {
          gh = { project = "tools"; config = "gh"; program = pkgs.gh; };
          pi = { program = pkgs.pi-coding-agent; syncedFile.preset = "pi"; };
        }
      '';
      description = ''
        Commands that run with the secrets of one Doppler config each. Without a Doppler
        login a launcher runs its program without secrets.
      '';
    };

    shell = {
      enable = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Whether every interactive bash and zsh loads the secrets of one config. This
          asks Doppler at each shell start and hands the secrets to every command run
          from it; prefer `launchers` or `direnv` where they are enough.
        '';
      };
      project = nullOr types.str "Project to load (default: `project`).";
      config = nullOr types.str "Config to load (default: `config`).";
      secrets = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Load only these secrets; all of the config's when empty.";
      };
      hook = mkOption {
        type = types.lines;
        internal = true;
        readOnly = true;
      };
    };

    direnv = {
      enable = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Whether to give direnv `use doppler [PROJECT [CONFIG [SECRET...]]]`, which loads
          a config's secrets in a project's `.envrc`.
        '';
      };
      stdlib = mkOption {
        type = types.lines;
        internal = true;
        readOnly = true;
      };
    };

    finalPackages = mkOption {
      type = types.listOf types.package;
      internal = true;
      readOnly = true;
    };
    variables = mkOption {
      type = types.attrsOf types.str;
      internal = true;
      readOnly = true;
    };
  };

  config = {
    # `dopplerLib.withSecrets`, `.withSyncedFile`, `.shellHook` and `.tools` as a module
    # argument, built with `programs.doppler.package`.
    _module.args.dopplerLib = dopplerLib;

    assertions = lib.mapAttrsToList (name: launcher: {
      assertion =
        (launcher.project != null && launcher.config != null)
        || (launcher.syncedFile != null && launcher.syncedFile.preset != null);
      message = "programs.doppler.launchers.${name} needs `project` and `config` (or `syncedFile.preset`).";
    }) cfg.launchers;

    programs.doppler = {
      finalPackages = [
        cfg.package
      ]
      ++ lib.optional cfg.tools.enable dopplerLib.tools
      ++ lib.mapAttrsToList (_: launcher: launcher.package) (
        lib.filterAttrs (_: launcher: launcher.install) cfg.launchers
      );
      variables =
        lib.optionalAttrs (cfg.project != null) { DOPPLER_PROJECT = cfg.project; }
        // lib.optionalAttrs (cfg.config != null) { DOPPLER_CONFIG = cfg.config; };
      shell.hook = dopplerLib.shellHook {
        project = if cfg.shell.project != null then cfg.shell.project else cfg.project;
        config = if cfg.shell.config != null then cfg.shell.config else cfg.config;
        inherit (cfg.shell) secrets;
      };
      direnv.stdlib = ''
        use_doppler() {
          local flags=()
          [[ -z ''${1:-} ]] || flags+=(--project "$1")
          [[ -z ''${2:-} ]] || flags+=(--config "$2")
          local secret
          for secret in "''${@:3}"; do flags+=(--only-secrets "$secret"); done
          eval "$(${dopplerLib.tools}/bin/doppler-env --name "use doppler" "''${flags[@]}")"
        }
      '';
    };
  };
}
