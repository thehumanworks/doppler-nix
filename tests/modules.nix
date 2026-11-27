# What the Home Manager and NixOS modules promise, checked by evaluating them.
{
  pkgs,
  self,
  nixpkgs,
  home-manager,
}:

let
  inherit (pkgs) lib;
  inherit (pkgs.stdenv.hostPlatform) system;
  tools = self.packages.${system}.doppler-nix;

  settings = {
    enable = true;
    project = "global";
    config = "dev";
    launchers = {
      gh = {
        project = "tools";
        config = "gh";
        program = pkgs.hello;
        secrets = [ "GH_TOKEN" ];
      };
      pi = {
        program = "/bin/pi";
        syncedFile.preset = "pi";
        install = false;
      };
    };
    shell = {
      enable = true;
      config = "shell";
    };
    direnv.enable = true;
  };

  mkHome =
    doppler:
    (home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      modules = [
        self.homeManagerModules.default
        (
          { dopplerLib, ... }:
          {
            home = {
              username = "doppler-test";
              homeDirectory = "/home/doppler-test";
              stateVersion = "26.05";
              file."from-lib".source = dopplerLib.withSecrets {
                name = "from-lib";
                project = "a";
                config = "b";
                program = pkgs.hello;
              };
            };
            programs = {
              inherit doppler;
              bash.enable = true;
              zsh.enable = true;
              direnv.enable = true;
            };
          }
        )
      ];
    }).config;

  mkSystem =
    doppler:
    (nixpkgs.lib.nixosSystem {
      modules = [
        self.nixosModules.default
        {
          nixpkgs.pkgs = pkgs;
          boot.loader.grub.enable = false;
          fileSystems."/" = {
            device = "/dev/disk/by-label/test-root";
            fsType = "ext4";
          };
          system.stateVersion = "26.05";
          programs = {
            inherit doppler;
            zsh.enable = true;
            direnv.enable = true;
          };
        }
      ];
    }).config;

  home = mkHome settings;
  homeOff = mkHome (settings // { enable = false; });
  nixos = mkSystem settings;
  nixosOff = mkSystem (settings // { enable = false; });

  names = map lib.getName;
  rejects =
    doppler:
    !(builtins.tryEval (builtins.deepSeq (mkHome doppler).home.activationPackage.drvPath true)).success;

  # Both modules share their options, so the same promises hold on each side.
  common = packages: variables: {
    installsDopplerToolsAndLaunchers = lib.all (name: lib.elem name (names packages)) [
      "doppler"
      "doppler-nix"
      "gh"
    ];
    launcherCanStayOffPath = !(lib.elem "pi" (names packages));
    exportsDefaults =
      lib.filterAttrs (name: _: lib.hasPrefix "DOPPLER_" name) variables == {
        DOPPLER_PROJECT = "global";
        DOPPLER_CONFIG = "dev";
      };
  };
  hookLoads = lib.hasInfix "doppler-env --name doppler --project global --config shell";
  report = {
    homeManager = common home.home.packages home.home.sessionVariables // {
      bashLoadsTheShellConfig = hookLoads home.programs.bash.initExtra;
      zshLoadsTheShellConfig = hookLoads home.programs.zsh.initContent;
      direnvGetsUseDoppler = lib.hasInfix "use_doppler()" home.programs.direnv.stdlib;
      builds = builtins.isString home.home.activationPackage.drvPath;
      disabledInstallsNothing = !(lib.elem "doppler" (names homeOff.home.packages));
      disabledExportsNothing = !(homeOff.home.sessionVariables ? DOPPLER_PROJECT);
      disabledLeavesShellsAlone = !(hookLoads homeOff.programs.bash.initExtra);
      launcherWithoutConfigRejected = rejects {
        enable = true;
        launchers.bad.program = "/bin/true";
      };
    };
    nixos = common nixos.environment.systemPackages nixos.environment.variables // {
      bashLoadsTheShellConfig = hookLoads nixos.programs.bash.interactiveShellInit;
      zshLoadsTheShellConfig = hookLoads nixos.programs.zsh.interactiveShellInit;
      direnvGetsUseDoppler = lib.hasInfix "use_doppler()" nixos.programs.direnv.direnvrcExtra;
      builds = builtins.isString nixos.system.build.toplevel.drvPath;
      disabledInstallsNothing = !(lib.elem "doppler" (names nixosOff.environment.systemPackages));
      disabledExportsNothing = !(nixosOff.environment.variables ? DOPPLER_PROJECT);
    };
    overlay.suppliesThePackage =
      (import nixpkgs {
        inherit system;
        overlays = [ self.overlays.default ];
      }).doppler-nix.drvPath == tools.drvPath;
  };
  failures = lib.concatLists (
    lib.mapAttrsToList (
      group: cases:
      lib.mapAttrsToList (name: _: "${group}.${name}") (lib.filterAttrs (_: value: !value) cases)
    ) report
  );
in
assert lib.assertMsg (
  failures == [ ]
) "doppler-nix module checks failed: ${lib.concatStringsSep ", " failures}";
# The launchers are built (writeShellApplication runs shellcheck on them) and read.
pkgs.runCommand "doppler-nix-module-checks"
  {
    reportJSON = builtins.toJSON report;
    passAsFile = [ "reportJSON" ];
    gh = lib.getExe home.programs.doppler.launchers.gh.package;
    pi = lib.getExe nixos.programs.doppler.launchers.pi.package;
    fromLib = "${home.home.file."from-lib".source}/bin/from-lib";
    hello = lib.getExe pkgs.hello;
  }
  ''
    grep -F -- "--project tools --config gh --only-secrets GH_TOKEN -- $hello" "$gh"
    grep -F -- "doppler-auth-sync --name pi --preset pi -- /bin/pi" "$pi"
    grep -F -- "--project a --config b -- $hello" "$fromLib"
    cp "$reportJSONPath" "$out"
  ''
