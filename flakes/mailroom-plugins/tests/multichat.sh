#!/usr/bin/env bash
# multichat.sh — what only the multichat plugin does, on top of contract.sh:
# the settings.json it renders (form fields, the free-form `config` merged
# over them with every secret-bearing key dropped), secrets as environment
# variables that exist only when the secret is set, state written through the
# symlinked state directory, and the Twitch refresh-token seed, through the
# same cases as the `twitch-seed` check of multichat's own flake.
#
#   multichat.sh <plugin store path>
#
# Loopback only. With a Twitch or YouTube channel configured the app tries to
# reach the service and keeps retrying in the background; the cases below
# assert nothing that depends on an answer.
# shellcheck disable=SC2016  # jq filters are single-quoted so that jq, not the shell, reads their $variables
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=contract.sh
source "$here/contract.sh"
contract_init "$@"

rendered() { jq -e "$@" "$RUNTIME/settings.json" >/dev/null || fail "settings.json is not as expected: $*"; }
has_env() { [ "$(contract_env "$1" || true)" = "$2" ] || fail "the server's $1 is not what the contract says"; }
no_env() { ! contract_env "$1" >/dev/null || fail "the server has $1 in its environment"; }

SECRET_VARS=(
  YOUTUBE_API_KEY:youtube-api-key
  TWITCH_CLIENT_SECRET:twitch-client-secret
  MULTICHAT_CONTROL_TOKEN:control-token
  MULTICHAT_CALLBACK_TOKEN:callback-token
  MULTICHAT_EFFECTS_TOKEN:effects-token
  MULTICHAT_INTEGRATION_TOKEN_CHAT_CARDS:chat-cards-token
)

# ---- no secret: none of the variables, whatever the caller's environment held ----
contract_fresh "no secret, stale values in the caller's environment"
contract_start YOUTUBE_API_KEY=stale TWITCH_CLIENT_SECRET= MULTICHAT_CONTROL_TOKEN=stale \
  MULTICHAT_CALLBACK_TOKEN=stale MULTICHAT_EFFECTS_TOKEN=stale MULTICHAT_INTEGRATION_TOKEN_CHAT_CARDS=stale \
  MULTICHAT_CONTROL_ACCESS=any TWITCH_CLIENT_ID=stale MULTICHAT_TWITCH_SEED_42=stale \
  MULTICHAT_INTEGRATION_TOKEN_OTHER=stale \
  STATE_DIRECTORY=/nonexistent HOME=/nonexistent PORT=1 HOST=192.0.2.1
contract_wait_healthy
for pair in "${SECRET_VARS[@]}"; do no_env "${pair%%:*}"; done
no_env MULTICHAT_CONTROL_ACCESS
no_env TWITCH_CLIENT_ID
no_env MULTICHAT_TWITCH_SEED_42
no_env MULTICHAT_INTEGRATION_TOKEN_OTHER
has_env PORT "$CONTRACT_PORT"
has_env HOST 127.0.0.1
has_env STATE_DIRECTORY "$STATE"
has_env HOME "$STATE"
has_env DENO_DIR "$CONTRACT_DIR/cache"
rendered --argjson port "$CONTRACT_PORT" '
  . == {server: {host: "127.0.0.1", port: $port, controlAccess: "loopback"}, twitch: {channels: []}, youtube: {channels: []}}'
contract_stop
say "ok   multichat: without secrets the server gets none of their variables"

# ---- every secret, and a config that tries to carry secrets ----
contract_fresh "every secret, secrets planted in config"
contract_settings '
  .twitchChannels = [" ExampleChannel ", ""]
  | .youtubeChannels = ["@examplehandle", " UCexample ", ""]
  | .controlAccess = "any"
  | .config = $config[0]' --slurpfile config "$here/fixtures/multichat-config.json"
for pair in "${SECRET_VARS[@]}"; do contract_secret "${pair#*:}" "value-of-${pair#*:}"; done
contract_start
contract_wait_healthy
for pair in "${SECRET_VARS[@]}"; do has_env "${pair%%:*}" "value-of-${pair#*:}"; done
! grep -q PLANTED "$RUNTIME/settings.json" || fail "a secret from config reached settings.json"
! grep -rq 'value-of-' "$RUNTIME" || fail "a secret's value was written into the runtime directory"
rendered --argjson port "$CONTRACT_PORT" '
  .server == {host: "127.0.0.1", port: $port, controlAccess: "lan"}
  and .twitch.channels == ["ExampleChannel"]
  and .twitch.eventsub == {channels: [{login: "examplechannel", broadcasterId: "42"}]}
  and .youtube == {channels: [{handle: "@examplehandle"}, {channelId: "UCexample"}], dailyQuota: 8000}
  and .giveaway.enabled == true
  and .integrations == {subscribers: [{name: "chat-cards", adapter: "chat-cards", baseUrl: "http://127.0.0.1:8787",
                                       events: ["giveaway.turn.start"], packSize: 5}]}
  and .channelPoints == {enabled: false}'
[ "$(stat -c %a "$RUNTIME/settings.json")" = 600 ] || fail "settings.json is readable by others"

# State goes through the symlink into the real directory, private files.
curl --silent --fail --output /dev/null -X POST -H 'content-type: application/json' \
  -d '{"action":"open"}' "$BASE/api/giveaway" || fail "POST /api/giveaway (open) failed"
curl --silent --fail --output /dev/null -X POST -H 'content-type: application/json' \
  -d '{"action":"demo"}' "$BASE/api/giveaway" || fail "POST /api/giveaway (demo) failed"
contract_stop
[ "$CONTRACT_STATUS" = 0 ] || fail "with a giveaway configured multichat handles SIGTERM itself (status 0), got $CONTRACT_STATUS"
[ -s "$CONTRACT_DIR/state-real/giveaway-pool" ] || fail "the giveaway pool was not written into the state directory"
[ "$(stat -c %a "$CONTRACT_DIR/state-real/giveaway-pool")" = 600 ] || fail "giveaway-pool is readable by others"
say "ok   multichat: secrets reach the server as variables only, config cannot carry one, state is written"

# ---- the EventSub form fields ----
contract_fresh "EventSub from the form fields"
contract_settings '.twitchClientId = " client-id " | .twitchLogin = "ExampleLogin" | .twitchBroadcasterId = " 42 "'
contract_start
contract_wait_healthy
rendered '.twitch.eventsub == {clientId: "client-id", channels: [{login: "ExampleLogin", broadcasterId: "42"}]}'
contract_stop
contract_fresh "EventSub fields half filled in"
contract_settings '.twitchClientId = "client-id"'
contract_start
contract_wait_healthy
rendered '.twitch | has("eventsub") | not'
grep -q 'not all set' "$CONTRACT_DIR/log" || fail "no line says why EventSub stays off"
contract_stop
say "ok   multichat: an EventSub channel is generated only from all three fields"

# ---- refusals ----
contract_fresh "config is not an object"
contract_settings '.config = ["a list"]'
contract_refuses 'setting config must be a JSON object'
contract_fresh "controlAccess outside its options"
contract_settings '.controlAccess = "everyone"'
contract_refuses 'setting controlAccess must be one of: loopback, lan, any'
say "ok   multichat: settings it cannot use are refused with exit status 78"

# ---- the Twitch refresh-token seed ----
# The case table of multichat's own `twitch-seed` check, run against the real
# app: `seed_run` is one start of the unit.
#
# With MULTICHAT_UPSTREAM_START set to the start script multichat's own NixOS
# module renders (for broadcaster id 42, with a stand-in for the app that
# records the seed it was handed: the flake check provides it), every case is
# ALSO run through that script in a directory of its own, and the plugin must
# have left the same token, the same hash and the same exported seed. The
# plugin's logic is a copy of that script's; this is what notices when the
# original changes.
contract_fresh "refresh-token seed"
contract_settings '.twitchBroadcasterId = "42"'
seed="$CONTRACT_DIR/secrets/twitch-refresh-token"
token="$CONTRACT_DIR/state-real/twitch-refresh-42"
upstream="${MULTICHAT_UPSTREAM_START:-}"
theirs="$CONTRACT_DIR/upstream"
mkdir -p "$theirs/credentials" "$theirs/state"
# The module's script reads every credential its configuration names.
printf 'client-secret\n' >"$theirs/credentials/twitch-client-secret"
exported=""
seed_run() {
  local file
  contract_again
  contract_start
  contract_wait_healthy
  exported="$(contract_env MULTICHAT_TWITCH_SEED_42 || true)"
  contract_stop
  [ -n "$upstream" ] || return 0
  rm -f -- "$theirs/state/exported"
  CREDENTIALS_DIRECTORY="$theirs/credentials" STATE_DIRECTORY="$theirs/state" "$upstream" \
    || fail "($1) multichat's own start script failed"
  for file in twitch-refresh-42 twitch-refresh-42.seed; do
    if [ -e "$theirs/state/$file" ] || [ -e "$CONTRACT_DIR/state-real/$file" ]; then
      cmp -s "$theirs/state/$file" "$CONTRACT_DIR/state-real/$file" \
        || fail "($1) $file is not what multichat's own start script wrote"
    fi
  done
  [ "$(cat "$theirs/state/exported" 2>/dev/null || true)" = "$exported" ] \
    || fail "($1) the app was handed '$exported', multichat's own start script hands over '$(cat "$theirs/state/exported" 2>/dev/null || true)'"
}
# write_seed <printf format>: the secret as saved, and the same credential for
# the module's script.
write_seed() {
  rm -f -- "$seed"
  # shellcheck disable=SC2059
  printf "$1" >"$seed"
  # shellcheck disable=SC2059
  printf "$1" >"$theirs/credentials/twitch-refresh-42"
}
# set_token <text>: what the app would have persisted ("" = a file a power cut
# left empty), in both state directories.
set_token() {
  local dir
  for dir in "$CONTRACT_DIR/state-real" "$theirs/state"; do
    if [ -n "$1" ]; then printf '%s\n' "$1" >"$dir/twitch-refresh-42"; else : >"$dir/twitch-refresh-42"; fi
  done
}
holds() { [ "$(cat "$token")" = "$1" ] || fail "($2) the token file holds '$(cat "$token")', expected '$1'"; }

# First start: seeded (0600), its hash recorded, the seed handed to the app.
write_seed 'SEED-1\n'
seed_run "first start"
holds SEED-1 "first start"
[ "$(stat -c %a "$token")" = 600 ] || fail "the seeded token is readable by others"
[ "$(stat -c %a "$token.seed")" = 600 ] || fail "the seed's hash is readable by others"
[ "$(cat "$token.seed")" = "$(printf 'SEED-1' | sha256sum | cut -d' ' -f1)" ] || fail "the recorded hash is not that of the token"
[ "$exported" = SEED-1 ] || fail "(first start) the app was handed '$exported' as its seed"

# The app rotated the token: an unchanged seed never overwrites it.
set_token ROTATED-1
seed_run "unchanged seed"
holds ROTATED-1 "unchanged seed"

# A power cut left the state file empty: seeded again.
set_token ""
seed_run "empty state file"
holds SEED-1 "empty state file"

# The seed was replaced (a new login): it takes effect once, not at every start after.
set_token ROTATED-2
write_seed 'SEED-2\n'
seed_run "replaced seed"
holds SEED-2 "replaced seed"
set_token ROTATED-3
seed_run "replaced seed, second start"
holds ROTATED-3 "replaced seed, second start"

# The first start over an existing token with no hash yet only records the hash.
rm "$token.seed" "$theirs/state/twitch-refresh-42.seed"
write_seed 'SEED-3\n'
seed_run "existing token, no hash yet"
holds ROTATED-3 "existing token, no hash yet"
[ -s "$token.seed" ] || fail "the hash was not recorded"
write_seed 'SEED-4\n'
seed_run "the next replacement"
holds SEED-4 "the next replacement"

# The same token without its trailing newline, or with other white space, is no replacement.
set_token ROTATED-4
write_seed 'SEED-4'
seed_run "same seed, no trailing newline"
holds ROTATED-4 "same seed, no trailing newline"
write_seed 'SEED-4\r\n\n'
seed_run "same seed, other white space"
holds ROTATED-4 "same seed, other white space"
[ "$exported" = SEED-4 ] || fail "the seed was handed over as '$exported', not trimmed"

# A blank seed is ignored: not installed, not handed over, not remembered.
for blank in '' '\n' ' \n\n'; do
  write_seed "$blank"
  seed_run "blank seed"
  holds ROTATED-4 "blank seed"
  [ -z "$exported" ] || fail "a blank seed was handed to the app"
done
write_seed 'SEED-4\n'
seed_run "the same seed back after a blank one"
holds ROTATED-4 "the same seed back after a blank one"

# Nothing half-written is left beside the token.
left="$(find "$CONTRACT_DIR/state-real" -maxdepth 1 -name 'twitch-refresh-*' -printf '%f\n' | sort | tr '\n' ' ')"
[ "$left" = "twitch-refresh-42 twitch-refresh-42.seed " ] || fail "left beside the token: $left"
if [ -n "$upstream" ]; then
  say "ok   multichat: the refresh-token seed is installed exactly as multichat's own start script installs it (13 cases, side by side)"
else
  say "ok   multichat: the refresh-token seed follows multichat's rules (13 cases; MULTICHAT_UPSTREAM_START not set: not compared with its start script)"
fi

# Without a broadcaster id, or with one that is no id, the seed stays where it is.
contract_fresh "seed without a broadcaster id"
contract_secret twitch-refresh-token SEED-1
contract_start
contract_wait_healthy
grep -q 'twitchBroadcasterId is empty' "$CONTRACT_DIR/log" || fail "no line says why the seed was not installed"
contract_stop
[ -z "$(ls -A "$CONTRACT_DIR/state-real")" ] || fail "something was written without a broadcaster id"
contract_fresh "seed with a broadcaster id that is a path"
contract_settings '.twitchBroadcasterId = "../../escape"'
contract_secret twitch-refresh-token SEED-1
contract_start
contract_wait_healthy
grep -q 'not a Twitch user id' "$CONTRACT_DIR/log" || fail "no line says why the seed was not installed"
contract_stop
[ -z "$(find "$CONTRACT_DIR" -name '*escape*')" ] || fail "a file was written outside the state directory"
say "ok   multichat: without a usable broadcaster id the seed is left alone"
