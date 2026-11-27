# shellcheck shell=bash
# Synced files for an interactive bash that cannot be wrapped in doppler-auth-sync (a dev
# shell). Source this file, then call `doppler_sync_file` once per file with the options
# of doppler-auth-sync (no command):
#
#   source sync-files.bash
#   doppler_sync_file --preset pi
#
# Each call merges newer Doppler credentials into the file. When the shell exits, newer
# local ones are written back and --remove-on-exit applies, as after a wrapped command.
# A shell that never runs its EXIT trap in this process (direnv, `nix develop -c`) only
# gets the first step and is told so.
__doppler_sync=doppler-auth-sync
__doppler_flock=flock
__doppler_sync_bases=()
__doppler_sync_fds=()

doppler_sync_file() {
  local file fd i=${#__doppler_sync_bases[@]}
  file=$("$__doppler_sync" "$@" --pull) || return 0
  [[ -n $file ]] || return 0
  if [[ $- != *i* || -n ${DIRENV_IN_ENVRC:-} ]]; then
    printf 'doppler: %s is not written back or removed when this shell ends; run doppler-auth-sync ... --push for that\n' "$file" >&2
    return 0
  fi
  __doppler_sync_bases[i]=$(cat -- "$file" 2>/dev/null) || true
  printf -v "__doppler_sync_flags_$i" '%q ' "$@"
  # Count as a user of the file, as a wrapped command does, so another shell or run that
  # exits first does not remove it.
  __doppler_sync_fds[i]=
  if exec {fd}<"$(dirname -- "$file")"; then
    if "$__doppler_flock" -s "$fd"; then
      __doppler_sync_fds[i]=$fd
    else
      exec {fd}<&-
    fi
  fi
  # Keep an EXIT trap the shell already had: it runs after the write-back.
  if [[ -z ${__doppler_sync_trap+x} ]]; then
    __doppler_sync_trap=$(trap -p EXIT)
    trap __doppler_sync_exit EXIT
  fi
}

__doppler_sync_exit() {
  local i fd flags
  for i in "${!__doppler_sync_bases[@]}"; do
    fd=${__doppler_sync_fds[i]:-}
    [[ -z $fd ]] || exec {fd}<&-
    flags=__doppler_sync_flags_$i
    eval "set -- ${!flags}"
    DOPPLER_AUTH_SYNC_BASE=${__doppler_sync_bases[i]} "$__doppler_sync" "$@" --push || true
  done
  if [[ -n $__doppler_sync_trap ]]; then
    eval "set -- $__doppler_sync_trap" # trap -- COMMAND EXIT
    eval "$3"
  fi
}
