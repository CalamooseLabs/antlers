#!/usr/bin/env bash
# cobblemon-overlay.sh — what only the cobblemon-overlay plugin does, on top of
# contract.sh: the config.json it renders, an ingest that is shown and then
# persisted into the symlinked state directory, the sprites served from the
# package, and the two tokens.
#
#   cobblemon-overlay.sh <plugin store path>
#
# Loopback only; the app never calls out.
# shellcheck disable=SC2016  # jq filters are single-quoted so that jq, not the shell, reads their $variables
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=contract.sh
source "$here/contract.sh"
contract_init "$@"

snapshot="$here/fixtures/cobblemon-snapshot.json"
config() { jq -e "$@" "$RUNTIME/config.json" >/dev/null || fail "config.json is not as expected: $*"; }
# ingest [curl arguments...]: the HTTP status of pushing the snapshot.
ingest() {
  curl --silent --output /dev/null --write-out '%{http_code}' -X POST \
    -H 'content-type: application/json' --data-binary "@$snapshot" "$@" "$BASE/ingest"
}

# ---- no token: ingest, state, sprites ----
contract_fresh "open ingest"
contract_start
contract_wait_healthy
config --arg state "$STATE" --argjson port "$CONTRACT_PORT" '
  .port == $port and .hostname == "127.0.0.1" and .stateDir == $state
  and (.spriteDir | test("^/nix/store/[0-9a-z]{32}-cobblemon-overlay-sprites$"))
  and .staleAfterSec == 15 and .eventLogSize == 500 and .effectsEnabled == true and .effectLeaseSec == 30
  and .effectTtlSec == 600 and .effectAcceptWindowSec == 45 and .maxOpenEffects == 100
  and (has("tokenFile") | not) and (has("effectsTokenFile") | not)'
! contract_env COBBLEMON_OVERLAY_TOKEN_FILE >/dev/null || fail "a token file is named without the secret"
! contract_env COBBLEMON_OVERLAY_EFFECTS_TOKEN_FILE >/dev/null || fail "an effects token file is named without the secret"
[ "$(ingest)" = 200 ] || fail "POST /ingest was not accepted"
curl --silent --fail "$BASE/api/state.json" | jq -e '.player == "ContractPlayer" and .live == true' >/dev/null \
  || fail "the ingested snapshot is not in /api/state.json"
curl --silent --fail "$BASE/healthz" | jq -e '.ok == true and .live == true' >/dev/null || fail "/healthz does not report the push"
# Sprites: the trimmed icons of the package, the plain and the shiny set.
sprites="$(jq -r .spriteDir "$RUNTIME/config.json")"
curl --silent --fail --output "$CONTRACT_DIR/bulbasaur.png" "$BASE/sprites/bulbasaur.png" || fail "GET /sprites/bulbasaur.png failed"
cmp -s "$CONTRACT_DIR/bulbasaur.png" "$sprites/bulbasaur.png" || fail "the served sprite is not the package's bulbasaur.png"
curl --silent --fail --output "$CONTRACT_DIR/shiny.png" "$BASE/sprites/bulbasaur.png?shiny=1" || fail "GET the shiny sprite failed"
cmp -s "$CONTRACT_DIR/shiny.png" "$sprites/shiny/bulbasaur.png" || fail "the served shiny sprite is not the package's"
contract_get /sprites/no-such-pokemon.png 404
contract_get "/sprites/..%2F..%2Fetc%2Fpasswd" 404
# multichat's side of the effect queue answers on loopback.
curl --silent --fail "$BASE/effects/health" | jq -e '.enabled == true' >/dev/null || fail "GET /effects/health failed"
contract_stop
[ "$CONTRACT_STATUS" = 0 ] || fail "the app handles SIGTERM itself (status 0), got $CONTRACT_STATUS"
jq -e '.' "$CONTRACT_DIR/state-real/state.json" >/dev/null || fail "state.json was not flushed into the state directory at SIGTERM"
say "ok   cobblemon-overlay: ingest is shown, persisted through the symlink, and sprites come from the package"

# ---- both tokens ----
contract_fresh "both tokens"
contract_secret token "contract-ingest-token"
contract_secret effects-token "contract-effects-token"
contract_start COBBLEMON_OVERLAY_CONFIG=/nonexistent/config.json
contract_wait_healthy
[ "$(contract_env COBBLEMON_OVERLAY_TOKEN_FILE)" = "$CONTRACT_DIR/secrets/token" ] || fail "the ingest token file is not the secret's file"
[ "$(contract_env COBBLEMON_OVERLAY_EFFECTS_TOKEN_FILE)" = "$CONTRACT_DIR/secrets/effects-token" ] || fail "the effects token file is not the secret's file"
[ "$(contract_env COBBLEMON_OVERLAY_CONFIG)" = "$RUNTIME/config.json" ] || fail "the caller's COBBLEMON_OVERLAY_CONFIG won"
! tr '\0' '\n' <"/proc/$CONTRACT_PID/environ" | grep -q 'contract-ingest-token\|contract-effects-token' \
  || fail "a token's value is in the server's environment"
! grep -rq 'contract-ingest-token\|contract-effects-token' "$RUNTIME" || fail "a token's value was written into the runtime directory"
[ "$(ingest)" = 401 ] || fail "POST /ingest without the token was not refused"
[ "$(ingest -H 'Authorization: Bearer contract-ingest-token')" = 200 ] || fail "POST /ingest with the token was refused"
contract_get /effects/health 401
[ "$(curl --silent --output /dev/null --write-out '%{http_code}' -H 'Authorization: Bearer contract-effects-token' "$BASE/effects/health")" = 200 ] \
  || fail "GET /effects/health with the effects token was refused"
contract_stop
say "ok   cobblemon-overlay: the tokens are read from the secrets' files and enforced"

# ---- settings ----
contract_fresh "settings changed"
contract_settings '.staleAfterSec = 30 | .eventLogSize = 10 | .effectsEnabled = false | .maxOpenEffects = 5.0'
contract_start
contract_wait_healthy
config '.staleAfterSec == 30 and .eventLogSize == 10 and .effectsEnabled == false and .maxOpenEffects == 5'
curl --silent --fail "$BASE/effects/health" | jq -e '.enabled == false' >/dev/null || fail "effectsEnabled = false did not reach the app"
contract_stop
contract_fresh "a size with a fraction"
contract_settings '.eventLogSize = 12.5'
contract_refuses 'setting eventLogSize must be a whole number'
contract_fresh "a time to live outside the manifest's range"
contract_settings '.effectTtlSec = 5'
contract_refuses 'setting effectTtlSec must be a number of at least 30 and at most 3600'
say "ok   cobblemon-overlay: settings reach the app, and ones it cannot take are refused with exit status 78"
