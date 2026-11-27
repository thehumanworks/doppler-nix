# `mkLib { pkgs, doppler ? pkgs.doppler }`: the helpers behind the modules, for project
# flakes too. See the README for each one.
{
  pkgs,
  doppler ? pkgs.doppler,
}:

let
  inherit (pkgs) lib;

  tools = pkgs.callPackage ../package.nix { inherit doppler; };
  dopplerExe = lib.getExe doppler;

  # A program is a package (its main program) or a path.
  exe = program: if lib.isDerivation program then lib.getExe program else toString program;

  flag =
    name: value:
    lib.optionals (value != null) [
      "--${name}"
      value
    ];
  switch =
    value: on: off:
    lib.optional (value != null) (if value then on else off);

  # The options of `doppler-auth-sync` for one synced file.
  syncFlags =
    {
      preset ? null,
      project ? null,
      config ? null,
      secret ? null,
      file ? null,
      envelope ? null,
      timeKey ? null,
      perEntry ? null,
      lockDir ? null,
      lockFile ? null,
      ephemeral ? null,
      syncInterval ? null,
      secrets ? [ ],
      flags ? [ ],
    }:
    flag "preset" preset
    ++ flag "project" project
    ++ flag "config" config
    ++ flag "secret" secret
    ++ flag "file" file
    ++ flag "envelope" envelope
    ++ flag "time-key" timeKey
    ++ switch perEntry "--per-entry" "--whole-file"
    ++ flag "lock-dir" lockDir
    ++ flag "lock-file" lockFile
    ++ switch ephemeral "--remove-on-exit" "--keep-on-exit"
    ++ flag "sync-interval" (if syncInterval == null then null else toString syncInterval)
    ++ lib.concatMap (flag "only-secrets") secrets
    ++ flags;
in
{
  # `bin/doppler-auth-sync`, `bin/doppler-env` and `share/doppler-nix/sync-files.bash`.
  inherit tools;

  # A launcher `name` that runs `program` with the secrets of one Doppler config (all of
  # them, or only `secrets`). Without a Doppler login it runs `program` without them, so
  # a tool's own stored login still works.
  withSecrets =
    {
      name,
      project,
      config,
      program,
      secrets ? [ ],
    }:
    pkgs.writeShellApplication {
      inherit name;
      text = ''
        doppler=${lib.escapeShellArg dopplerExe}
        if [[ -z "''${DOPPLER_TOKEN:-}" && -z "$("$doppler" configure get token --plain 2>/dev/null)" ]]; then
          echo ${lib.escapeShellArg "${name}: no Doppler login; starting without ${project}/${config} secrets"} >&2
          exec ${lib.escapeShellArg (exe program)} "$@"
        fi
        exec "$doppler" run ${
          lib.escapeShellArgs (
            flag "project" project ++ flag "config" config ++ lib.concatMap (flag "only-secrets") secrets
          )
        } -- ${lib.escapeShellArg (exe program)} "$@"
      '';
    };

  # A launcher `name` that runs `program` under `doppler-auth-sync`: with the secrets of
  # one Doppler config, and with a login file that is merged with one secret of that
  # config before and after each run. Besides `name` and `program` it takes a `preset`
  # ("pi", "codex") and/or the settings of the file: `project`, `config`, `secret`,
  # `file`, `envelope`, `timeKey`, `perEntry`, `lockDir`, `lockFile`, `ephemeral` (remove
  # the file when its last user exits), `syncInterval` (seconds between Doppler reads while
  # `program` runs; 0 syncs only before and after), `secrets` (pass only these to
  # `program`) and raw `flags`. See `doppler-auth-sync --help`.
  withSyncedFile =
    {
      name,
      program,
      ...
    }@args:
    pkgs.writeShellApplication {
      inherit name;
      # doppler-auth-sync expands a leading `~/` itself.
      excludeShellChecks = [ "SC2088" ];
      text = ''
        exec ${lib.getExe tools} ${
          lib.escapeShellArgs (
            flag "name" name
            ++ syncFlags (
              removeAttrs args [
                "name"
                "program"
              ]
            )
          )
        } -- ${lib.escapeShellArg (exe program)} "$@"
      '';
    };

  # Shell code (bash or zsh) that loads the secrets of one Doppler config into the
  # current shell, for `mkShell { shellHook = ...; }`, devenv's `enterShell` or an rc
  # file. `secrets` limits them to the listed names; `env = false` loads none. `files`
  # (bash only) is a list of synced files, each with the settings `withSyncedFile` takes;
  # one without a preset uses this `project` and `config`.
  shellHook =
    {
      name ? "doppler",
      project ? null,
      config ? null,
      secrets ? [ ],
      env ? true,
      files ? [ ],
    }:
    lib.optionalString env ''
      eval "$(${tools}/bin/doppler-env ${
        lib.escapeShellArgs (
          flag "name" name
          ++ flag "project" project
          ++ flag "config" config
          ++ lib.concatMap (flag "only-secrets") secrets
        )
      })"
    ''
    + lib.optionalString (files != [ ]) ''
      source ${tools}/share/doppler-nix/sync-files.bash
      ${lib.concatMapStringsSep "\n" (
        file:
        "doppler_sync_file ${
          lib.escapeShellArgs (
            flag "name" name
            ++ syncFlags (lib.optionalAttrs ((file.preset or null) == null) { inherit project config; } // file)
          )
        }"
      ) files}
    '';
}
