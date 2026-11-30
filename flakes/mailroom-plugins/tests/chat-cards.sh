#!/usr/bin/env bash
# chat-cards.sh — what only the chat-cards plugin does, on top of contract.sh:
# it refuses to start without a CardSight key unless mock mode is on, settings
# become `--flag=value` arguments, secrets become `--...-file` flags that name
# the secret's file (never its value), and the session lands in the state
# directory.
#
#   chat-cards.sh <plugin store path>
#
# Loopback only. Outside mock mode chat-cards checks its key against the
# CardSight API in the background, after the port is bound; nothing here waits
# for that answer.
# shellcheck disable=SC2016  # jq filters are single-quoted so that jq, not the shell, reads their $variables
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=contract.sh
source "$here/contract.sh"
contract_init "$@"

# The server's argv, one argument per line.
argv() { tr '\0' '\n' <"/proc/$CONTRACT_PID/cmdline"; }
has_arg() { argv | grep -qxF -- "$1" || fail "the server was not started with $1 (argv: $(argv | tr '\n' ' '))"; }
no_arg() { ! argv | grep -q -- "^$1" || fail "the server was started with $1"; }
health() { curl --silent --fail "$BASE/healthz" | jq -e "$@" >/dev/null || fail "/healthz is not as expected: $*"; }

# ---- neither a key nor mock mode: one line, exit status 78 ----
contract_fresh "no key, mock off"
contract_refuses 'there is no CardSight API key'
# A key that is only white space is no key, and neither is one the caller's
# environment or a stray credentials directory holds.
contract_fresh "a blank key, mock off"
contract_secret api-key $' \n'
mkdir "$CONTRACT_DIR/credentials"
printf 'stray-credential' >"$CONTRACT_DIR/credentials/api-key"
contract_refuses 'there is no CardSight API key' \
  CARDSIGHTAI_API_KEY=stale-key CHAT_CARDS_API_KEY_FILE="$CONTRACT_DIR/credentials/api-key" \
  CREDENTIALS_DIRECTORY="$CONTRACT_DIR/credentials"
say "ok   chat-cards: refuses to start without a key unless mock mode is on"

# ---- mock mode, the defaults ----
contract_fresh "mock mode, default settings"
contract_settings '.mock = true'
mkdir "$CONTRACT_DIR/credentials"
printf 'stray-credential' >"$CONTRACT_DIR/credentials/token"
contract_start CARDSIGHTAI_API_KEY=stale-key CHAT_CARDS_PORT=1 CHAT_CARDS_SEGMENT=stale \
  CREDENTIALS_DIRECTORY="$CONTRACT_DIR/credentials"
contract_wait_healthy
health '.ok == true and .mock == true'
# chat-cards would take a credential named "token" as its access token and
# put every page behind it.
contract_get /overlay
! contract_env CREDENTIALS_DIRECTORY >/dev/null || fail "the caller's CREDENTIALS_DIRECTORY reached the server"
has_arg --mock
has_arg "--host=127.0.0.1"
has_arg "--port=$CONTRACT_PORT"
has_arg "--state-dir=$STATE"
has_arg --segment=pokemon
has_arg --pack-size=5
has_arg --pricing-period=1y
has_arg --pricing-listing-type=auction
has_arg --pricing-limit=50
has_arg --pricing-statistic=median
has_arg --report-url=http://127.0.0.1:8081/api/turn-report
no_arg --no-pricing-fallbacks
no_arg --keep-unmatched
no_arg --api-key
no_arg --token-file
! contract_env CARDSIGHTAI_API_KEY >/dev/null || fail "the caller's CARDSIGHTAI_API_KEY reached the server"
! contract_env CHAT_CARDS_SEGMENT >/dev/null || fail "the caller's CHAT_CARDS_SEGMENT reached the server"
# The session is written into the state directory, through the symlink.
curl --silent --fail --output /dev/null -X POST -H 'content-type: application/json' \
  -d '{"size": 3, "winner": "contract"}' "$BASE/api/pack" || fail "POST /api/pack failed"
contract_stop
[ -s "$CONTRACT_DIR/state-real/session.json" ] || fail "session.json was not written into the state directory"
say "ok   chat-cards: mock mode starts with the manifest's defaults as flags and keeps its session"

# ---- every setting changed ----
contract_fresh "mock mode, every setting changed"
contract_settings '
  .mock = true | .segment = "" | .packSize = 7.0 | .reportUrl = "" | .rateLimit = 0
  | .pricingPeriod = "" | .pricingListingType = "both" | .pricingLimit = 20
  | .pricingStatistic = "latest" | .pricingFallbacks = false | .bulkValue = 0.25 | .keepUnmatched = true'
contract_start
contract_wait_healthy
has_arg --segment=
has_arg --pack-size=7
has_arg --rate-limit=0
has_arg --pricing-listing-type=both
has_arg --pricing-limit=20
has_arg --pricing-statistic=latest
has_arg --bulk-value=0.25
has_arg --no-pricing-fallbacks
has_arg --keep-unmatched
no_arg --report-url
no_arg --pricing-period
contract_stop
# A value that starts with "-" stays the value of its flag.
contract_fresh "a setting that looks like a flag"
contract_settings '.mock = true | .segment = "--mock" | .reportUrl = "--token-file=/etc/passwd"'
contract_start
contract_wait_healthy
has_arg --segment=--mock
has_arg --report-url=--token-file=/etc/passwd
no_arg --token-file
contract_stop
say "ok   chat-cards: settings travel as single --flag=value arguments"

# ---- a real start: a key, no mock ----
contract_fresh "a key, mock off"
contract_secret api-key "contract-cardsight-key"
contract_secret pricecharting-token "contract-pricecharting-token"
contract_secret report-token "contract-report-token"
contract_start
contract_wait_healthy
health '.ok == true and .mock == false and .cardsight_key == true'
no_arg --mock
has_arg "--api-key-file=$CONTRACT_DIR/secrets/api-key"
has_arg "--pricecharting-token-file=$CONTRACT_DIR/secrets/pricecharting-token"
has_arg "--report-token-file=$CONTRACT_DIR/secrets/report-token"
no_arg --token-file
! argv | grep -q 'contract-cardsight-key\|contract-pricecharting-token\|contract-report-token' \
  || fail "a secret's value is on the server's command line"
! tr '\0' '\n' <"/proc/$CONTRACT_PID/environ" | grep -q 'contract-cardsight-key\|contract-pricecharting-token\|contract-report-token' \
  || fail "a secret's value is in the server's environment"
contract_stop
say "ok   chat-cards: with a key it starts for real, and secrets are named by file only"

# ---- numbers that are not whole ----
contract_fresh "a pack size with a fraction"
contract_settings '.mock = true | .packSize = 2.5'
contract_refuses 'setting packSize must be a whole number'
contract_fresh "a pack size outside the manifest's range"
contract_settings '.mock = true | .packSize = 0'
contract_refuses 'setting packSize must be a number of at least 1 and at most 50'
say "ok   chat-cards: numbers the server cannot take are refused with exit status 78"
