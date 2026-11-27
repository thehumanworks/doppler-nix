{
  description = "Doppler secrets for commands, shells and synced login files: a library for project flakes, a Home Manager module and a NixOS module";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    # Only for the module checks.
    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      home-manager,
      ...
    }:
    let
      inherit (nixpkgs) lib;
      # The synced-file script needs flock and GNU tools; the rest would run elsewhere.
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = function: lib.genAttrs systems (system: function nixpkgs.legacyPackages.${system});
    in
    {
      # `doppler.lib.mkLib { inherit pkgs; }` gives `withSecrets`, `withSyncedFile`,
      # `shellHook` and `tools`.
      lib.mkLib = import ./lib;

      overlays.default = final: _prev: { doppler-nix = final.callPackage ./package.nix { }; };

      homeManagerModules = {
        doppler = import ./modules/home-manager.nix;
        default = self.homeManagerModules.doppler;
      };

      nixosModules = {
        doppler = import ./modules/nixos.nix;
        default = self.nixosModules.doppler;
      };

      packages = forAllSystems (pkgs: {
        doppler-nix = pkgs.callPackage ./package.nix { };
        default = self.packages.${pkgs.stdenv.hostPlatform.system}.doppler-nix;
      });

      formatter = forAllSystems (
        pkgs:
        pkgs.nixfmt-tree.override {
          # Also find the checkout root before this directory is a Git repository.
          settings.tree-root-file = "flake.nix";
        }
      );

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShellNoCC {
          packages = [
            pkgs.actionlint
            pkgs.deadnix
            pkgs.nixfmt
            pkgs.shellcheck
            pkgs.statix
          ];
        };
      });

      checks = forAllSystems (pkgs: {
        package = self.packages.${pkgs.stdenv.hostPlatform.system}.doppler-nix;
        behaviour = import ./tests { inherit pkgs self; };
        modules = import ./tests/modules.nix {
          inherit
            pkgs
            self
            nixpkgs
            home-manager
            ;
        };
        style =
          pkgs.runCommand "doppler-nix-style"
            {
              nativeBuildInputs = [
                pkgs.actionlint
                pkgs.deadnix
                pkgs.nixfmt
                pkgs.statix
              ];
              src = lib.fileset.toSource {
                root = ./.;
                fileset = lib.fileset.unions [
                  ./flake.nix
                  ./package.nix
                  ./lib
                  ./modules
                  ./tests
                  ./.github
                ];
              };
            }
            ''
              cd "$src"
              find . -name '*.nix' -print0 | xargs -0 nixfmt --check
              statix check .
              deadnix --fail .
              actionlint .github/workflows/*.yml
              touch "$out"
            '';
      });
    };
}
