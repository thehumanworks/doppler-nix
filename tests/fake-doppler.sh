# shellcheck shell=bash
# A stand-in for the doppler CLI, for the tests: only the calls this repository makes.
# Each config is a JSON object in $FAKE_DOPPLER/<project>.<config>.json; every call is
# logged to $FAKE_DOPPLER/log (arguments only, so a secret in argv would show up there).
# FAKE_DOPPLER_NO_LOGIN: no token. FAKE_DOPPLER_DOWN: reads and writes fail.
: "${FAKE_DOPPLER:?}"
printf '%s\n' "$*" >>"$FAKE_DOPPLER/log"

project=${DOPPLER_PROJECT:-} config=${DOPPLER_CONFIG:-} strict=1
only=() words=() cmd=()
while (($#)); do
  case $1 in
  -p | --project) project=$2 && shift 2 ;;
  -c | --config) config=$2 && shift 2 ;;
  --only-secrets) only+=("$2") && shift 2 ;;
  --format) shift 2 ;;
  --no-exit-on-missing-only-secrets) strict= && shift ;;
  --) shift && cmd=("$@") && break ;;
  --*) shift ;;
  *) words+=("$1") && shift ;;
  esac
done
store=$FAKE_DOPPLER/$project.$config.json

down() {
  if [[ -n ${FAKE_DOPPLER_DOWN:-} || ! -e $store ]]; then
    echo "Doppler Error: cannot reach $project/$config" >&2
    exit 1
  fi
}

case "${words[*]}" in
"configure get token")
  [[ -n ${FAKE_DOPPLER_NO_LOGIN:-} ]] || echo token
  ;;
run)
  down
  for name in ${only[@]+"${only[@]}"}; do
    if [[ -n $strict ]] && ! jq -e --arg n "$name" 'has($n)' "$store" >/dev/null; then
      echo "Doppler Error: the following secrets you are trying to include do not exist in your config: $name" >&2
      exit 1
    fi
  done
  exports=$(jq -r --arg p "$project" --arg c "$config" '
    ($ARGS.positional) as $only
    | (if ($only | length) == 0 then . + {DOPPLER_PROJECT: $p, DOPPLER_CONFIG: $c}
       else with_entries(select(.key as $k | any($only[]; . == $k))) end)
    | to_entries[] | "export \(.key)=\(.value | @sh)"
  ' "$store" --args ${only[@]+"${only[@]}"})
  eval "$exports"
  exec "${cmd[@]}"
  ;;
"secrets download")
  down
  jq -c --arg p "$project" --arg c "$config" '. + {DOPPLER_PROJECT: $p, DOPPLER_CONFIG: $c}' "$store"
  ;;
"secrets get "*)
  down
  jq -rj --arg n "${words[2]}" '.[$n] // empty' "$store"
  ;;
"secrets set "*)
  down
  value=$(cat)
  VALUE=$value jq --arg n "${words[2]}" '.[$n] = env.VALUE' "$store" >"$store.new"
  mv "$store.new" "$store"
  echo "a table that shows the secret"
  ;;
*)
  echo "fake doppler: unexpected call: ${words[*]}" >&2
  exit 64
  ;;
esac
