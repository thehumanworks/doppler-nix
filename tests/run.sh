#!/usr/bin/env bash
# The behaviour of the scripts, launchers and shell hooks, against tests/fake-doppler.sh.
# tests/default.nix sets TOOLS, LAUNCHER_* and HOOK_*.
# The probes and hooks below are code for another shell, with its variables and its ~;
# the LAUNCHER_* and HOOK_* variables come from the environment.
# shellcheck disable=SC2016,SC2088,SC2154
set -euo pipefail

T=$(mktemp -d)
export HOME=$T/home FAKE_DOPPLER=$T/doppler OUT=$T/out
unset PI_CODING_AGENT_DIR CODEX_HOME DOPPLER_TOKEN DOPPLER_PROJECT DOPPLER_CONFIG
failures=0

reset() { # a fresh home and fake Doppler; app/dev has two secrets
  rm -rf "$T"
  mkdir -p "$HOME" "$FAKE_DOPPLER"
  : >"$OUT"
  put app dev '{"API_KEY": "key-1", "OTHER": "other-1"}'
  put agents pi '{}'
  put agents codex '{}'
  unset FAKE_DOPPLER_NO_LOGIN FAKE_DOPPLER_DOWN PROBE
}
put() { printf '%s\n' "$3" >"$FAKE_DOPPLER/$1.$2.json"; }
secret() { jq -r --arg n "$3" '.[$n] // empty' "$FAKE_DOPPLER/$1.$2.json"; }
is() { # NAME ACTUAL EXPECTED
  if [[ $2 == "$3" ]]; then
    echo "ok    $1"
  else
    echo "FAIL  $1: got '$2', expected '$3'"
    failures=$((failures + 1))
  fi
}
has() { # NAME TEXT PATTERN
  if [[ $2 == *"$3"* ]]; then
    echo "ok    $1"
  else
    echo "FAIL  $1: '$3' not in '$2'"
    failures=$((failures + 1))
  fi
}
compact() { jq -cS . "$1" 2>/dev/null || echo "(none)"; }
# An interactive bash without a terminal says so twice; that is not a result.
interactive() { bash --norc -i "$@" 2> >(grep -v -e 'terminal process group' -e 'no job control' >&2); }

echo "== withSecrets"
reset
PROBE='echo "$API_KEY/$OTHER/$DOPPLER_CONFIG" >"$OUT"' "$LAUNCHER_all" arg
is "all secrets reach the program" "$(cat "$OUT")" "key-1/other-1/dev"
PROBE='echo "$API_KEY/${OTHER-unset}/$1" >"$OUT"' "$LAUNCHER_some" arg
is "only the listed secrets, arguments kept" "$(cat "$OUT")" "key-1/unset/arg"
PROBE='exit 7' "$LAUNCHER_all" && code=0 || code=$?
is "the program's exit status" "$code" 7
err=$(FAKE_DOPPLER_NO_LOGIN=1 PROBE='echo "${API_KEY-unset}" >"$OUT"' "$LAUNCHER_all" 2>&1)
is "no login: the program runs without secrets" "$(cat "$OUT")" "unset"
has "no login: says so" "$err" "all: no Doppler login; starting without app/dev secrets"

echo "== doppler-env and shellHook"
reset
nasty='it'\''s "$(touch '"$T"'/pwned)" `id` $HOME
line two'
NASTY=$nasty jq -n '{API_KEY: "key-1", NASTY: env.NASTY, "not-a-name": "x", "A;touch pwned": "x"}' >"$FAKE_DOPPLER/app.dev.json"
for shell in bash zsh; do
  got=$($shell -c 'source "$HOOK_all"; printf "%s|%s|%s" "$API_KEY" "$DOPPLER_PROJECT" "$NASTY"')
  is "$shell: secrets are exported unchanged" "$got" "key-1|app|$nasty"
done
is "values are not evaluated" "$([[ -e $T/pwned || -e pwned ]] && echo ran || echo no)" no
is "names that are not identifiers are skipped" "$("$TOOLS/bin/doppler-env" -p app -c dev | grep -c -e not-a-name -e "A;touch" || true)" 0
got=$(bash -c 'source "$HOOK_some"; echo "$API_KEY/${NASTY-unset}/${DOPPLER_PROJECT-unset}"')
is "only the listed secrets" "$got" "key-1/unset/unset"
got=$(DOPPLER_PROJECT=app DOPPLER_CONFIG=dev bash -c 'eval "$("$TOOLS/bin/doppler-env")"; echo "$API_KEY"')
is "doppler's default project and config" "$got" "key-1"
err=$(FAKE_DOPPLER_NO_LOGIN=1 bash -c 'source "$HOOK_all"; echo "${API_KEY-unset}"' 2>&1)
is "no login: the shell starts without secrets" "$err" "doppler: no Doppler login; continuing without app/dev secrets
unset"
err=$(FAKE_DOPPLER_DOWN=1 bash -c 'source "$HOOK_all"; echo "${API_KEY-unset}"' 2>&1)
has "Doppler down: the shell starts without secrets" "$err" "doppler: could not read app/dev from Doppler; continuing without its secrets
unset"
is "no secret in any argv" "$(grep -c -e key-1 -e "line two" "$FAKE_DOPPLER/log" || true)" 0

echo "== withSyncedFile: pi (per provider, removed on exit)"
reset
put agents pi '{"PI_AUTH_JSON": "{\"openai\": {\"access\": \"a1\", \"expires\": 100}}", "PI_KEY": "k"}'
PROBE='echo "$(jq -c . ~/.pi/agent/auth.json)/$PI_KEY/${PI_AUTH_JSON-unset}/${DOPPLER_AUTH_SYNC_STAGE-unset}" >"$OUT"
  jq ".openai = {access: \"a2\", expires: 200} | .anthropic = {key: \"sk\"}" ~/.pi/agent/auth.json >"$HOME/new" && mv "$HOME/new" ~/.pi/agent/auth.json' \
  "$LAUNCHER_pi" 2>"$T/err"
is "the file is there for the program, the secret is not in its environment" "$(cat "$OUT")" \
  '{"openai":{"access":"a1","expires":100}}/k/unset/unset'
is "newer credentials are written back, wrapped" "$(secret agents pi PI_AUTH_JSON | jq -cS 'del(.meta)')" \
  '{"piAuthJson":{"anthropic":{"key":"sk"},"openai":{"access":"a2","expires":200}}}'
is "the file is removed" "$(compact ~/.pi/agent/auth.json)" "(none)"
has "says what it wrote" "$(cat "$T/err")" "pi: wrote newer credentials back to PI_AUTH_JSON"

# Another machine refreshed openai meanwhile: its later expiry wins, the local key stays.
put agents pi '{"PI_AUTH_JSON": "{\"piAuthJson\": {\"openai\": {\"access\": \"a3\", \"expires\": 300}, \"anthropic\": {\"key\": \"sk\"}}}"}'
mkdir -p ~/.pi/agent
echo '{"openai": {"access": "a2", "expires": 200}, "anthropic": {"key": "sk"}}' >~/.pi/agent/auth.json
PROBE='jq -c .openai.access ~/.pi/agent/auth.json >"$OUT"' "$LAUNCHER_pi" 2>/dev/null
is "a later expiry in Doppler replaces the local one" "$(cat "$OUT")" '"a3"'

PROBE='rm "$FAKE_DOPPLER/agents.pi.json"; echo "{\"openai\": {\"access\": \"a4\", \"expires\": 400}}" >~/.pi/agent/auth.json' \
  "$LAUNCHER_pi" 2>"$T/err" || true
is "Doppler down at exit: the file stays" "$(jq -c .openai.access ~/.pi/agent/auth.json)" '"a4"'

echo "== withSyncedFile: codex (one login, kept)"
reset
put agents codex '{"CODEX_AUTH_JSON": "{\"tokens\": {\"id\": \"t1\"}, \"last_refresh\": \"2026-01-01T00:00:00Z\"}"}'
PROBE='jq -c .tokens.id ~/.codex/auth.json >"$OUT"
  echo "{\"tokens\": {\"id\": \"t2\"}, \"last_refresh\": \"2026-02-01T00:00:00.5Z\"}" >~/.codex/auth.json' \
  "$LAUNCHER_codex" 2>/dev/null
is "the pasted file is taken as it is" "$(cat "$OUT")" '"t1"'
is "the refreshed login is written back" "$(secret agents codex CODEX_AUTH_JSON | jq -c .codexAuthJson.tokens.id)" '"t2"'
is "the file is kept" "$(jq -c .tokens.id ~/.codex/auth.json)" '"t2"'

echo "== withSyncedFile: own settings"
reset
PROBE='echo "$API_KEY/${OTHER-unset}/${PATH%%:*}" >"$OUT"; mkdir -p ~/.tool; echo "{\"main\": {\"key\": \"k1\"}}" >~/.tool/auth.json' \
  PATH="/caller/bin:$PATH" "$LAUNCHER_tool" 2>/dev/null
is "listed secrets and the caller's PATH reach the program" "$(cat "$OUT")" "key-1/unset//caller/bin"
is "a secret that did not exist is created" "$(secret app dev TOOL_AUTH | jq -c .toolAuth)" '{"main":{"key":"k1"}}'
is "~/ is the home directory; the file is kept" "$(compact ~/.tool/auth.json)" '{"main":{"key":"k1"}}'
FAKE_DOPPLER_NO_LOGIN=1 PROBE='echo "${API_KEY-unset}" >"$OUT"' "$LAUNCHER_tool" 2>/dev/null
is "no login: the program runs" "$(cat "$OUT")" "unset"

echo "== doppler-auth-sync while the command runs"
reset
live=("$TOOLS/bin/doppler-auth-sync" --preset pi --sync-interval 1)
pi_secret() { secret agents pi PI_AUTH_JSON | jq -c ".piAuthJson$1"; }
# Waits up to 10 s for a command to print the expected text; prints what it last printed.
until_is() { # EXPECTED COMMAND...
  local got i
  for ((i = 0; i < 50; i++)); do
    got=$("${@:2}" 2>/dev/null) && [[ $got == "$1" ]] && break
    sleep 0.2
  done
  printf '%s' "$got"
}
export -f secret pi_secret until_is
put agents pi '{"PI_AUTH_JSON": "{\"piAuthJson\": {\"openai\": {\"access\": \"a1\", \"expires\": 100}, \"other\": {\"access\": \"o1\", \"expires\": 100}}}"}'
"${live[@]}" -- bash -c '
  f=~/.pi/agent/auth.json
  jq ".openai = {access: \"a2\", expires: 200}" $f >$f.new && mv $f.new $f
  until_is "\"a2\"" pi_secret .openai.access >"$OUT"; echo >>"$OUT"
  store=$FAKE_DOPPLER/agents.pi.json
  jq ".PI_AUTH_JSON |= (fromjson | .piAuthJson.other = {access: \"o3\", expires: 300} | tojson)" $store >$store.new
  mv $store.new $store
  until_is "\"o3\"" jq -c .other.access $f >>"$OUT"; echo >>"$OUT"
  jq "del(.openai)" $f >$f.new && mv $f.new $f
  sleep 2.5
  jq -c keys $f >>"$OUT"
  echo "the command ends" >&2' 2>"$T/err"
is "a change to the file reaches Doppler while the command runs" "$(sed -n 1p "$OUT")" '"a2"'
is "a newer credential in Doppler reaches the file while it runs" "$(sed -n 2p "$OUT")" '"o3"'
is "a credential the command removed stays out of the file while it runs" "$(sed -n 3p "$OUT")" '["other"]'
is "and Doppler keeps it" "$(pi_secret .openai.access)" '"a2"'
is "messages wait until the command exits" "$(head -n 1 "$T/err")" "the command ends"
has "and say what was written back" "$(cat "$T/err")" "pi: wrote newer credentials back to PI_AUTH_JSON during the run"

# A key written back during the run, then changed in Doppler: the exit write-back knows the
# file's copy is the one already synced, and keeps Doppler's.
put agents pi '{"PI_AUTH_JSON": "{\"piAuthJson\": {\"anthropic\": {\"key\": \"k1\"}}}"}'
"${live[@]}" -- bash -c '
  f=~/.pi/agent/auth.json
  echo "{\"anthropic\": {\"key\": \"k2\"}}" >$f
  until_is "\"k2\"" pi_secret .anthropic.key >/dev/null
  store=$FAKE_DOPPLER/agents.pi.json
  jq ".PI_AUTH_JSON |= (fromjson | .piAuthJson.anthropic.key = \"k3\" | tojson)" $store >$store.new
  mv $store.new $store' 2>/dev/null
is "a key changed in Doppler after the last sync is not undone at exit" "$(pi_secret .anthropic.key)" '"k3"'

# Doppler unreachable for a while: the change is written back once it is back.
put agents pi '{"PI_AUTH_JSON": "{\"piAuthJson\": {\"openai\": {\"access\": \"a1\", \"expires\": 100}}}"}'
"${live[@]}" -- bash -c '
  f=~/.pi/agent/auth.json store=$FAKE_DOPPLER/agents.pi.json
  mv $store $store.away
  echo "{\"openai\": {\"access\": \"a2\", \"expires\": 200}}" >$f
  sleep 2.5
  mv $store.away $store
  until_is "\"a2\"" pi_secret .openai.access >"$OUT"' 2>"$T/err"
is "Doppler unreachable for a while: the change is written back once it is back" "$(cat "$OUT")" '"a2"'
has "and the run says it could not reach it" "$(cat "$T/err")" "pi: could not read PI_AUTH_JSON from Doppler during the run"

marker=marker-$RANDOM$RANDOM
"${live[@]}" -- bash -c 'sleep 1.5; :' "$marker" 2>/dev/null
is "no sync outlives the run" "$(pgrep -c -f -- "$marker" || true)" 0

put agents pi '{"PI_AUTH_JSON": "{\"piAuthJson\": {\"openai\": {\"access\": \"a1\", \"expires\": 100}}}"}'
"$TOOLS/bin/doppler-auth-sync" --preset pi --sync-interval 0 -- bash -c '
  f=~/.pi/agent/auth.json
  echo "{\"openai\": {\"access\": \"a2\", \"expires\": 200}}" >$f
  sleep 2.5
  pi_secret .openai.access >"$OUT"' 2>/dev/null
is "--sync-interval 0: nothing is written back during the run" "$(cat "$OUT")" '"a1"'
is "only at exit" "$(pi_secret .openai.access)" '"a2"'
err=$("$TOOLS/bin/doppler-auth-sync" --preset pi --sync-interval 1.5 -- true 2>&1) && code=0 || code=$?
is "a fractional --sync-interval is refused" "$code/$err" "2/doppler-auth-sync: --sync-interval takes a whole number of seconds"

echo "== doppler-auth-sync --pull and --push"
reset
sync=("$TOOLS/bin/doppler-auth-sync" -p app -c dev -s TOOL_AUTH -f "$HOME/.tool/auth.json" -e toolAuth)
put app dev '{"TOOL_AUTH": "{\"toolAuth\": {\"main\": {\"key\": \"k1\"}}}"}'
is "--pull prints the path" "$("${sync[@]}" --pull)" "$HOME/.tool/auth.json"
is "--pull writes the file" "$(compact ~/.tool/auth.json)" '{"main":{"key":"k1"}}'
base=$(cat ~/.tool/auth.json)
put app dev '{"TOOL_AUTH": "{\"toolAuth\": {\"main\": {\"key\": \"k2\"}}}"}'
DOPPLER_AUTH_SYNC_BASE=$base "${sync[@]}" --push 2>/dev/null
is "--push with a base: an unchanged local copy does not undo Doppler's" "$(secret app dev TOOL_AUTH | jq -c .toolAuth.main.key)" '"k2"'
echo '{"main": {"key": "k3"}}' >~/.tool/auth.json
DOPPLER_AUTH_SYNC_BASE=$base "${sync[@]}" --push 2>/dev/null
is "--push with a base: a changed local copy wins" "$(secret app dev TOOL_AUTH | jq -c .toolAuth.main.key)" '"k3"'
put app dev '{"TOOL_AUTH": "{\"toolAuth\": {\"main\": {\"key\": \"k4\"}}}"}'
"${sync[@]}" --push --remove-on-exit 2>/dev/null
is "--push without a base: the local copy wins" "$(secret app dev TOOL_AUTH | jq -c .toolAuth.main.key)" '"k3"'
is "--push --remove-on-exit removes the file" "$(compact ~/.tool/auth.json)" "(none)"
err=$("${sync[@]}" --pull -- true 2>&1) && code=0 || code=$?
is "--pull with a command is refused" "$code/$err" "2/doppler-auth-sync: --pull takes no command"
is "--pull without a login does nothing" "$(FAKE_DOPPLER_NO_LOGIN=1 "${sync[@]}" --pull 2>/dev/null)" ""

echo "== shellHook files"
reset
put app dev '{"TOOL_AUTH": "{\"toolAuth\": {\"main\": {\"key\": \"k1\"}}}"}'
# The inner shell exits first: the outer one still uses the file, so it stays until that exits.
interactive -c 'trap "echo \"the shell'"'"'s own trap\" >>\"\$OUT\"" EXIT
  source "$HOOK_files"
  jq -c .main.key ~/.tool/auth.json >"$OUT"
  bash --norc -i -c "source \"\$HOOK_files\"; echo \"{\\\"main\\\": {\\\"key\\\": \\\"k2\\\"}}\" >~/.tool/auth.json" 2>/dev/null
  jq -c .main.key ~/.tool/auth.json >>"$OUT"' 2>"$T/err"
is "the file is there in the shell and survives an inner shell; the shell's own exit trap still runs" \
  "$(tr '\n' ' ' <"$OUT")" '"k1" "k2" the shell'"'"'s own trap '
is "it is written back" "$(secret app dev TOOL_AUTH | jq -c .toolAuth.main.key)" '"k2"'
is "it is removed when the last shell exits" "$(compact ~/.tool/auth.json)" "(none)"
err=$(bash -c 'source "$HOOK_files"; jq -c .main.key ~/.tool/auth.json' 2>&1)
has "a non-interactive shell gets the file and is told it stays" "$err" "auth.json is not written back or removed when this shell ends"
is "and it stays" "$(compact ~/.tool/auth.json)" '{"main":{"key":"k2"}}'

echo
if ((failures)); then
  echo "$failures failed"
  exit 1
fi
echo "all passed"
