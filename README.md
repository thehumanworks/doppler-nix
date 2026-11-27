# doppler-nix

[Doppler](https://www.doppler.com) secrets for Nix: a library for project flakes, a Home
Manager module and a NixOS module.

- **Commands**: a launcher runs one program with the secrets of one Doppler config.
- **Shells**: a dev shell, a `.envrc` or every interactive shell loads a config's secrets.
- **Synced files**: a tool's login file (an `auth.json`) is shared across machines through
  one secret, kept on disk or removed when the last user of it exits.

Secrets are read from Doppler when the command or shell starts. None is ever written to
the Nix store. Doppler auth is yours to choose (`doppler login` or `DOPPLER_TOKEN`);
without it everything still starts, without secrets, and says so.

Linux only (`x86_64-linux`, `aarch64-linux`).

## In a project flake

```nix
{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
  inputs.doppler = {
    url = "github:thehumanworks/doppler-nix";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { nixpkgs, doppler, ... }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      dopplerLib = doppler.lib.mkLib { inherit pkgs; };
    in
    {
      # A command with secrets: `nix run .#migrate`
      packages.x86_64-linux.migrate = dopplerLib.withSecrets {
        name = "migrate";
        project = "backend";
        config = "dev";
        program = pkgs.dbmate;          # a package, or a path such as ./scripts/migrate
        secrets = [ "DATABASE_URL" ];   # leave out for all of the config's secrets
      };

      # A shell with secrets: `nix develop`, or `use flake` with direnv
      devShells.x86_64-linux.default = pkgs.mkShell {
        packages = [ pkgs.nodejs ];
        shellHook = dopplerLib.shellHook {
          project = "backend";
          config = "dev";
          # A file the tools in the shell log in with, shared through the secret
          # CLI_AUTH_JSON of backend/dev and removed when the last shell exits.
          files = [
            {
              secret = "CLI_AUTH_JSON";
              file = "~/.config/some-cli/auth.json";
              envelope = "auth";
              ephemeral = true;
            }
          ];
        };
      };
    };
}
```

`mkLib { pkgs, doppler ? pkgs.doppler }` returns:

| Name | What it gives |
| --- | --- |
| `withSecrets { name, project, config, program, secrets ? [ ] }` | A launcher package `name`: `doppler run` around `program`. |
| `withSyncedFile { name, program, preset ? null, ... }` | A launcher that also syncs a login file around each run (see [Synced files](#synced-files)). |
| `shellHook { project ? null, config ? null, secrets ? [ ], env ? true, files ? [ ], name ? "doppler" }` | Shell code for `shellHook`, devenv's `enterShell` or an rc file. Without `project`/`config`, doppler's own defaults apply. `env = false` loads no variables (files only). |
| `tools` | The package with `doppler-auth-sync`, `doppler-env` and `share/doppler-nix/sync-files.bash`. |

The variables part of `shellHook` works in bash and zsh; `files` needs bash.

## Home Manager

```nix
{
  inputs.doppler = {
    url = "github:thehumanworks/doppler-nix";
    inputs.nixpkgs.follows = "nixpkgs";
    inputs.home-manager.follows = "home-manager";
  };
}
```

```nix
{ config, pkgs, ... }:
{
  imports = [ inputs.doppler.homeManagerModules.default ];

  programs.doppler = {
    enable = true;

    # Defaults for bare `doppler` commands (DOPPLER_PROJECT, DOPPLER_CONFIG).
    project = "global";
    config = "dev";

    # One command, one Doppler config: the config is the boundary of what it gets.
    launchers = {
      modal = {
        project = "tools";
        config = "modal";
        program = pkgs.modal;
      };
      # A launcher another module installs: keep it off PATH here, hand over the package.
      pi = {
        program = pkgs.pi-coding-agent;
        syncedFile.preset = "pi";
        install = false;
      };
    };

    # `use doppler [PROJECT [CONFIG [SECRET...]]]` in any project's .envrc.
    direnv.enable = true;

    # Every interactive bash and zsh loads one config (off by default; see below).
    shell = {
      enable = false;
      project = "global";
      config = "shell";
      secrets = [ ];
    };
  };

  programs.pi-coding-agent.package = config.programs.doppler.launchers.pi.package;
}
```

The module also passes the library to your modules as the argument `dopplerLib` (built
with `programs.doppler.package`), for launchers made in place:

```nix
{ dopplerLib, pkgs, ... }:
{
  programs.claude-code.package = dopplerLib.withSecrets {
    name = "claude";
    project = "agents";
    config = "claude-code";
    program = pkgs.claude-code;
  };
}
```

| Option | Default | Meaning |
| --- | --- | --- |
| `enable` | `false` | Install `doppler`, the tools and the launchers. |
| `package` | `pkgs.doppler` | The Doppler CLI everything calls. |
| `project`, `config` | `null` | `DOPPLER_PROJECT` / `DOPPLER_CONFIG` for the session. |
| `tools.enable` | `true` | Put `doppler-auth-sync` and `doppler-env` on PATH. |
| `launchers.<name>` | `{ }` | `program`, `project`, `config`, `secrets`, `syncedFile`, `install`, `name`; `package` is the result. |
| `direnv.enable` | `false` | Add `use doppler` to direnv. |
| `shell.enable`, `.project`, `.config`, `.secrets` | off | Load a config in every interactive bash and zsh. |

`shell.enable` asks Doppler at every shell start and hands the secrets to every command
run from that shell. A launcher or `use doppler` gives them to less.

## NixOS

```nix
{
  imports = [ inputs.doppler.nixosModules.default ];
  programs.doppler = {
    enable = true;
    launchers.backup = {
      project = "ops";
      config = "backup";
      program = pkgs.restic;
      install = false;
    };
  };

  # A service with secrets: the unit needs a Doppler service token, and a HOME for
  # the doppler CLI to keep its state in.
  systemd.services.backup.serviceConfig = {
    ExecStart = "${lib.getExe config.programs.doppler.launchers.backup.package} backup /srv";
    EnvironmentFile = "/etc/doppler/backup.token"; # DOPPLER_TOKEN=dp.st....
    StateDirectory = "backup";
    Environment = "HOME=%S/backup";
  };
}
```

The options are the same as in Home Manager, system-wide: packages go to
`environment.systemPackages`, the defaults to `environment.variables`, `shell` to the
interactive bash and zsh of every user, `direnv` to `programs.direnv.direnvrcExtra`.

## Synced files

`doppler-auth-sync` runs a command with the secrets of one config and keeps the
command's login file in step with one secret of that config:

1. Before the command starts, credentials that are newer in Doppler are merged into the
   file.
2. While it runs, a change to the file is written back within 2 seconds, and the secret
   is read every `syncInterval` seconds (30) for credentials newer than the file's. A
   refresh token that the provider replaces at each refresh (OpenAI's do) then stays
   current on every machine, including one that starts or refreshes while another runs.
   The run's messages wait until the command exits. A credential the command removes (a
   logout) stays out of the file, but Doppler keeps it.
3. After it exits (also after Ctrl-C), credentials that are newer locally are written
   back. The later `timeKey` wins; a credential without one (an API key) wins only if it
   changed since the last sync. A sync never deletes a credential, so a logout lasts only
   until the next run.
4. With `ephemeral`, the file is removed once Doppler holds all of it and no other run
   or shell on the machine still uses it.

Steps 2 and 3 apply only to what the launcher runs. A login made with the program itself
(the unwrapped binary, or a session started before the launcher was installed) is synced
by the next run if it carries a later `timeKey`, as an OAuth login does. An API key saved
that way is replaced by Doppler's copy instead. For pi, log in with
`pi auth login <provider>`: pi takes `pi login …` as a prompt.

The file must be a JSON object. `withSyncedFile`, `launchers.<name>.syncedFile` and the
entries of `shellHook`'s `files` take the same settings:

| Setting | `doppler-auth-sync` | Meaning |
| --- | --- | --- |
| `preset` | `--preset` | `"pi"` or `"codex"`: everything below, for that tool. |
| `project`, `config` | `-p`, `-c` | The Doppler config. |
| `secret` | `-s` | The secret that holds the file. |
| `file` | `-f` | The file; a leading `~/` is the home directory. |
| `envelope` | `-e` | The key the file is stored under in the secret. |
| `timeKey` | `-t` | The key whose later value marks the newer copy (default `expires`). |
| `perEntry` | `--per-entry` / `--whole-file` | An object of credentials, each merged on its own (default), or one credential. |
| `lockDir`, `lockFile` | `--lock-dir`, `--lock-file` | The lock the program itself takes on the file. |
| `ephemeral` | `--remove-on-exit` / `--keep-on-exit` | Remove the file at the end (default: keep). |
| `syncInterval` | `--sync-interval` | Seconds between reads of the secret while the command runs (default 30); `0` syncs only before and after. |
| `secrets` | `--only-secrets` | Pass only these secrets to the command. |
| `flags` | | Further options, as written. |

In a dev shell there is no command to wrap, so `shellHook` does step 1 when the shell
starts and steps 3 and 4 when it exits, and skips step 2. That needs an interactive bash
that runs its own exit trap: `nix develop`. Under direnv and `nix develop -c` only step 1
runs, and the hook says so; `doppler-auth-sync <settings> --push` does the rest by hand.
A launcher run inside the shell still does all four steps.

## Without Nix

The scripts in [`scripts/`](scripts) run as they are (bash 4.2+, jq 1.6+, the doppler
CLI; `doppler-auth-sync` also needs `flock` and GNU coreutils):

```sh
doppler-auth-sync --preset pi -- pi            # see --help
eval "$(doppler-env -p backend -c dev)"        # see --help
source scripts/sync-files.bash && doppler_sync_file --preset codex
```

## Development

```sh
nix fmt
nix flake check -L
```

`checks.behaviour` runs the scripts, launchers and shell hooks against a stand-in for
the doppler CLI (`tests/fake-doppler.sh`); `checks.modules` evaluates both modules.
Nothing in the checks talks to Doppler.
