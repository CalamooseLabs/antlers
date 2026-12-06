#!/usr/bin/env bash
# multichat.sh — what only the multichat plugin does, on top of contract.sh:
# the settings.json it renders (form fields, the free-form `config` merged
# over them with every secret-bearing key dropped), secrets as environment
# variables that exist only when the secret is set, state written through the
# symlinked state directory, the refusal of an EventSub that is only partly
# configured, a `twitch.eventsub` block in `config` that never replaces the
# form's channel, the Twitch refresh-token seed, through the same cases as the
# `twitch-seed` check of multichat's own flake, and two things the manifest's
# texts promise: which fields a first install sees, and that a key set with
# `multichat set-youtube-key` outranks the secret.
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
status() { curl --silent --fail "$BASE/api/status" | jq -e "$@" >/dev/null || fail "/api/status is not as expected: $*"; }
# logged <count> <fixed text>: that many lines of the plugin's output hold it.
logged() { [ "$(grep -cF -- "$2" "$CONTRACT_DIR/log" || true)" = "$1" ] || fail "expected $1 line(s) of the log to hold: $2"; }
has_env() { [ "$(contract_env "$1" || true)" = "$2" ] || fail "the server's $1 is not what the contract says"; }
no_env() { ! contract_env "$1" >/dev/null || fail "the server has $1 in its environment"; }

# ---- the first view ----
# mailroom's dashboard folds away what the manifest marks `advanced`. What is
# left is what a first install needs: the channels, the three EventSub fields
# and the three secrets that go with them. The pairing tokens, the control
# access and the free-form JSON are for a particular set-up.
jq -e '
  [.settings[] | select(.advanced | not) | .key]
    == ["twitchChannels", "youtubeChannels", "twitchClientId", "twitchLogin", "twitchBroadcasterId"]
  and [.secrets[] | select(.advanced | not) | .key]
    == ["youtube-api-key", "twitch-client-secret", "twitch-refresh-token"]' "$MANIFEST" >/dev/null \
  || fail "the fields that are not advanced are not the ones a first install needs"
say "ok   multichat: the first view holds the channels, the EventSub fields and their secrets"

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
  | .twitchClientId = "client-id" | .twitchLogin = "formlogin" | .twitchBroadcasterId = "42"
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
  and .twitch.eventsub == {clientId: "client-id", channels: [{login: "formlogin", broadcasterId: "42"}]}
  and .youtube == {channels: [{handle: "@examplehandle"}, {channelId: "UCexample"}], dailyQuota: 8000}
  and .giveaway.enabled == true
  and .integrations == {subscribers: [{name: "chat-cards", adapter: "chat-cards", baseUrl: "http://127.0.0.1:8787",
                                       events: ["giveaway.turn.start"], packSize: 5}]}
  and .channelPoints == {enabled: false}'
[ "$(stat -c %a "$RUNTIME/settings.json")" = 600 ] || fail "settings.json is readable by others"
# (The fixture's config names a channel of its own under twitch.eventsub: the
# form's is the one in settings.json, and the log says the block was left out.)
logged 1 'config: the twitch.eventsub block is not used'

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

# ---- EventSub: all of it, or none of it ----
contract_fresh "EventSub from the form fields"
contract_settings '.twitchClientId = " client-id " | .twitchLogin = "ExampleLogin" | .twitchBroadcasterId = " 42 "'
contract_start
contract_wait_healthy
rendered '.twitch.eventsub == {clientId: "client-id", channels: [{login: "ExampleLogin", broadcasterId: "42"}]}'
contract_stop

# refused <scenario> <settings filter> <pattern> [secret keys...]: that start
# is turned down (exit status 78, one line) before anything is written.
refused() {
  local name="$1" filter="$2" pattern="$3" key
  shift 3
  contract_fresh "$name"
  contract_settings "$filter"
  for key in "$@"; do contract_secret "$key" "value-of-$key"; done
  contract_refuses "$pattern"
  [ ! -e "$RUNTIME/settings.json" ] || fail "settings.json was rendered for a start that was refused"
  [ -z "$(ls -A "$CONTRACT_DIR/state-real")" ] || fail "something was written into the state directory by a start that was refused"
  ! grep -q 'value-of-' "$CONTRACT_DIR/log" || fail "the refusal prints a secret"
}
# One or two of the three fields: the line names the ones that are missing.
refused "EventSub: the client id alone" '.twitchClientId = "client-id"' \
  'EventSub is half configured: twitchLogin and twitchBroadcasterId are not set'
refused "EventSub: no broadcaster id" '.twitchClientId = "client-id" | .twitchLogin = "examplelogin"' \
  'EventSub is half configured: twitchBroadcasterId is not set'
refused "EventSub: the broadcaster id alone" '.twitchBroadcasterId = "42"' \
  'EventSub is half configured: twitchClientId and twitchLogin are not set'
refused "EventSub: a field of blanks is not set" \
  '.twitchClientId = "client-id" | .twitchLogin = " \t" | .twitchBroadcasterId = "42"' \
  'EventSub is half configured: twitchLogin is not set'
# A Twitch secret while all three fields are empty.
refused "EventSub: the client secret without the fields" . \
  'the secret twitch-client-secret is saved but twitchClientId, twitchLogin and twitchBroadcasterId are empty' \
  twitch-client-secret
refused "EventSub: the refresh token without the fields" . \
  'the secret twitch-refresh-token is saved but twitchClientId, twitchLogin and twitchBroadcasterId are empty' \
  twitch-refresh-token
refused "EventSub: both Twitch secrets without the fields" . \
  'the secrets twitch-client-secret and twitch-refresh-token are saved but' \
  twitch-client-secret twitch-refresh-token
# A broadcaster id that could name a file outside the state directory.
refused "EventSub: a broadcaster id that is a path" \
  '.twitchClientId = "client-id" | .twitchLogin = "examplelogin" | .twitchBroadcasterId = "../../escape"' \
  'twitchBroadcasterId is not a Twitch user id' \
  twitch-refresh-token
[ -z "$(find "$CONTRACT_DIR" -name '*escape*')" ] || fail "a file was written outside the state directory"
# A block in `config` does not complete the set, and a refusal stays one line.
refused "EventSub: half configured, with a block in config" \
  '.twitchClientId = "client-id" | .config = {twitch: {eventsub: {clientId: "other", channels: [{login: "second", broadcasterId: "99"}]}}}' \
  'EventSub is half configured: twitchLogin and twitchBroadcasterId are not set'
# A secret of blanks is no secret: nothing to refuse.
contract_fresh "EventSub: blank Twitch secrets without the fields"
contract_secret twitch-client-secret $' \n'
contract_secret twitch-refresh-token $'\n'
contract_start
contract_wait_healthy
no_env TWITCH_CLIENT_SECRET
rendered '.twitch | has("eventsub") | not'
logged 0 'config: the twitch.eventsub block'
contract_stop
say "ok   multichat: EventSub runs from all three fields, and a part of the set is refused (9 cases, exit status 78, one line each)"

# ---- EventSub and `config` ----
# EventSub listens on the ONE channel the form names, under the form's client
# id. A twitch.eventsub block in `config` must not take that channel's place:
# jq's `*` replaces a list, a channel that came from `config` has no token
# (its refreshToken is dropped with the other secrets, and the one
# twitch-refresh-token secret seeds the form's broadcaster id), and the
# plugin would read "running" and show no alert. The block is left out, the
# log says so once, and everything else of `config.twitch` is still merged.
contract_fresh "EventSub: config names another channel"
contract_settings '
  .twitchClientId = "cid" | .twitchLogin = "first" | .twitchBroadcasterId = "42"
  | .config = {twitch: {channels: ["fromconfig"],
                        eventsub: {clientId: "other-client", clientSecret: "PLANTED-client-secret",
                                   channels: [{login: "second", broadcasterId: "99", refreshToken: "PLANTED-refresh-token"}]}}}'
contract_secret twitch-client-secret "value-of-twitch-client-secret"
contract_secret twitch-refresh-token "SEED-FIRST"
contract_start
contract_wait_healthy
rendered '.twitch == {channels: ["fromconfig"], eventsub: {clientId: "cid", channels: [{login: "first", broadcasterId: "42"}]}}'
! grep -q PLANTED "$RUNTIME/settings.json" || fail "a secret from config.twitch.eventsub reached settings.json"
# The seed belongs to the channel that is listened on, and multichat has a
# token to start that channel from.
[ "$(cat "$CONTRACT_DIR/state-real/twitch-refresh-42")" = SEED-FIRST ] || fail "the seed was not installed for the form's channel"
has_env MULTICHAT_TWITCH_SEED_42 SEED-FIRST
no_env MULTICHAT_TWITCH_SEED_99
status '.twitch.eventsub.state == "on"
  and (.twitch.eventsub.channels | length) == 1
  and (.twitch.eventsub.channels[0] | .login == "first" and .broadcasterId == "42" and .token != "none")'
logged 1 'config: the twitch.eventsub block is not used. EventSub listens on the one channel'
! grep -q 'no refresh token' "$CONTRACT_DIR/log" || fail "multichat was handed a channel it has no refresh token for"
contract_stop

# Whatever `config` puts where `twitch` belongs, the form's block is what
# settings.json holds.
contract_fresh "EventSub: config.twitch is not an object"
contract_settings '
  .twitchClientId = "cid" | .twitchLogin = "first" | .twitchBroadcasterId = "42" | .config = {twitch: "not an object"}'
contract_start
contract_wait_healthy
rendered '.twitch.eventsub == {clientId: "cid", channels: [{login: "first", broadcasterId: "42"}]}'
logged 0 'config: the twitch.eventsub block'
contract_stop

# With the three fields empty a block in `config` switches nothing on (no
# client secret can reach it: that secret is refused while the fields are
# empty). It is left out as well, and the log says why there are no alerts.
contract_fresh "EventSub: only config names a channel"
contract_settings '.config = {twitch: {eventsub: {clientId: "other-client", channels: [{login: "second", broadcasterId: "99"}]}}}'
contract_start
contract_wait_healthy
rendered '.twitch == {channels: []}'
status '.twitch.eventsub.state == "off"'
logged 1 'config: the twitch.eventsub block is not used. EventSub is switched on by the settings'
[ -z "$(find "$CONTRACT_DIR/state-real" -maxdepth 1 -name 'twitch-refresh*')" ] || fail "a refresh token was written for a channel the form does not name"
contract_stop
say "ok   multichat: a twitch.eventsub block in config never replaces the form's channel or client id (3 cases, one log line)"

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
contract_settings '.twitchClientId = "client-id" | .twitchLogin = "demo" | .twitchBroadcasterId = "42"'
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
rm "$token.seed"
# (Not there in a run without MULTICHAT_UPSTREAM_START.)
rm -f "$theirs/state/twitch-refresh-42.seed"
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

# ---- a key set with `multichat set-youtube-key` outranks the secret ----
# The secret's help text says so. multichat keeps a key it was handed at run
# time in its state directory and reads that before YOUTUBE_API_KEY, so a key
# saved in the dashboard afterwards is not the one in use. This pins the
# order the text describes: if multichat changes it, the text is wrong.
contract_fresh "a runtime YouTube key and the secret"
# (multichat takes up a key only with a YouTube channel to watch.)
contract_settings '.youtubeChannels = ["UCcontractchannel"]'
contract_secret youtube-api-key "contract-secret-key-a"
contract_start
contract_wait_healthy
status '.youtube.key.source == "environment"'
curl --silent --fail --output /dev/null -X POST -H 'content-type: text/plain' \
  --data 'contract-runtime-key' "$BASE/api/youtube-key" || fail "POST /api/youtube-key failed"
contract_stop
contract_again
contract_secret youtube-api-key "contract-secret-key-b"
contract_start
contract_wait_healthy
has_env YOUTUBE_API_KEY "contract-secret-key-b"
status '.youtube.key.source == "persisted"'
contract_stop
say "ok   multichat: a key set with set-youtube-key is used before the youtube-api-key secret, as its help text says"
