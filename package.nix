{
  lib,
  runCommand,
  makeWrapper,
  shellcheck,
  coreutils,
  doppler,
  gnugrep,
  jq,
  util-linux,
}:

# The scripts in ./scripts with their tools on PATH. They also run as they are, outside
# Nix; this only pins what they call.
runCommand "doppler-nix"
  {
    nativeBuildInputs = [
      makeWrapper
      shellcheck
    ];
    meta = {
      description = "Doppler secrets for commands, shells and synced login files";
      mainProgram = "doppler-auth-sync";
      platforms = lib.platforms.linux;
    };
  }
  ''
    install -Dm755 ${./scripts/doppler-auth-sync} $out/libexec/doppler-auth-sync
    install -Dm755 ${./scripts/doppler-env} $out/libexec/doppler-env
    install -Dm644 ${./scripts/sync-files.bash} $out/share/doppler-nix/sync-files.bash
    patchShebangs $out/libexec
    shellcheck $out/libexec/doppler-auth-sync $out/libexec/doppler-env $out/share/doppler-nix/sync-files.bash

    # The command doppler-auth-sync runs gets the caller's PATH back
    # (DOPPLER_AUTH_SYNC_PATH), not these tools.
    makeWrapper $out/libexec/doppler-auth-sync $out/bin/doppler-auth-sync \
      --run 'export DOPPLER_AUTH_SYNC_PATH="''${DOPPLER_AUTH_SYNC_PATH-$PATH}"' \
      --prefix PATH : ${
        lib.makeBinPath [
          doppler
          coreutils
          gnugrep
          jq
          util-linux
        ]
      }
    makeWrapper $out/libexec/doppler-env $out/bin/doppler-env \
      --prefix PATH : ${
        lib.makeBinPath [
          doppler
          jq
        ]
      }
    substituteInPlace $out/share/doppler-nix/sync-files.bash \
      --replace-fail '__doppler_sync=doppler-auth-sync' "__doppler_sync=$out/bin/doppler-auth-sync" \
      --replace-fail '__doppler_flock=flock' '__doppler_flock=${lib.getExe' util-linux "flock"}'
  ''
