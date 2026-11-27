# Runs the scripts, the launchers and the shell hooks against tests/fake-doppler.sh.
{ pkgs, self }:

let
  fake = pkgs.writeShellApplication {
    name = "doppler";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = builtins.readFile ./fake-doppler.sh;
  };
  dopplerLib = self.lib.mkLib {
    inherit pkgs;
    doppler = fake;
  };

  # Runs the bash in $PROBE, as the program a launcher wraps.
  probe = pkgs.writeShellScriptBin "probe" ''eval "''${PROBE:-:}"'';

  app = {
    project = "app";
    config = "dev";
  };
  tool = {
    secret = "TOOL_AUTH";
    file = "~/.tool/auth.json";
    envelope = "toolAuth";
  };
  launchers = lib.mapAttrs (name: launcher: launcher.make (launcher.args // { inherit name; })) {
    all = {
      make = dopplerLib.withSecrets;
      args = app // {
        program = probe;
      };
    };
    some = {
      make = dopplerLib.withSecrets;
      args = app // {
        program = lib.getExe probe;
        secrets = [ "API_KEY" ];
      };
    };
    pi = {
      make = dopplerLib.withSyncedFile;
      args = {
        preset = "pi";
        program = probe;
      };
    };
    codex = {
      make = dopplerLib.withSyncedFile;
      args = {
        preset = "codex";
        program = probe;
      };
    };
    tool = {
      make = dopplerLib.withSyncedFile;
      args =
        app
        // tool
        // {
          program = probe;
          ephemeral = false;
          secrets = [ "API_KEY" ];
        };
    };
  };
  hooks = {
    all = dopplerLib.shellHook app;
    some = dopplerLib.shellHook (app // { secrets = [ "API_KEY" ]; });
    files = dopplerLib.shellHook (
      app
      // {
        env = false;
        files = [ (tool // { ephemeral = true; }) ];
      }
    );
  };

  inherit (pkgs) lib;
  exports =
    prefix: values:
    lib.concatStrings (lib.mapAttrsToList (name: value: "export ${prefix}_${name}=${value}\n") values);
in
pkgs.runCommand "doppler-nix-tests"
  {
    nativeBuildInputs = [
      pkgs.bashInteractive
      pkgs.jq
      pkgs.procps
      pkgs.shellcheck
      pkgs.zsh
    ];
  }
  ''
    shellcheck ${./run.sh} ${./fake-doppler.sh}
    export TOOLS=${dopplerLib.tools}
    ${exports "LAUNCHER" (lib.mapAttrs (_: lib.getExe) launchers)}
    ${exports "HOOK" (lib.mapAttrs (name: pkgs.writeText "hook-${name}") hooks)}
    bash ${./run.sh}
    touch "$out"
  ''
