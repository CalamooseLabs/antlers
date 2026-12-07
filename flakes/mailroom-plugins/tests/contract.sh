#!/usr/bin/env bash
# contract.sh — drives a mailroom plugin package through the plugin contract
# (API 1) on loopback, the way mailroom's unit would: no arguments, the
# MAILROOM_PLUGIN_* variables and nothing else in the environment, a settings
# file with the manifest's defaults, a secrets directory, a state directory
# that is a SYMLINK to the real one (systemd's DynamicUser layout), a free
# port.
#
#   contract.sh <plugin store path>
#
# runs the part every plugin must pass, once without any secret (and once
# without even the secrets directory), once with every secret of the manifest
# set, and once per secret with that one alone:
#   - the plugin starts and its health URL answers 200,
#   - every overlay path and every page of its manifest answers 200, as
#     mailroom hands the URL to OBS: no token, no header. A secret that puts
#     an overlay behind a token therefore fails here (the source would show
#     the refusal on program while the plugin reads "running"),
#   - SIGTERM ends it within 10 s with exit status 0 or 143 (an app that
#     installs no handler dies of the signal: also a clean end), and nothing
#     listens on its port afterwards,
# then what a Stop pressed right after Start needs, while the entry point is
# still the shell that prepares the server:
#   - its script sets no trap, and held in the middle of its start it neither
#     handles nor ignores SIGTERM and SIGHUP: bash acts on a signal it handles
#     only between two commands, and one that arrives while it starts the
#     server would be lost,
#   - SIGTERM in the first moments of a start, at several offsets: gone with
#     status 0 or 143 and without a line that blames the package,
# and then what every entry point must refuse (exit status 78, one line): a
# contract of another version, another plugin's id, a settings file that is not
# JSON, a setting whose value does not fit its declared type.
#
# A plugin's own test (multichat.sh, chat-cards.sh, cobblemon-overlay.sh)
# SOURCES this file for the functions below and adds what only that plugin
# does. The `mailroom-plugin-<id>-contract` checks of the root flake run both
# in the build sandbox, where loopback is the only network: a plugin that
# needs the Internet to START fails here.
#
# Needs bash, coreutils, grep, jq and curl on PATH, and Linux's /proc. The
# plugin itself is started with an empty PATH: it must bring its own tools.
#
# A plugin whose defaults alone do not start in every one of those scenarios
# has fixtures/<id>-contract-settings.json: a JSON object laid over the
# manifest's defaults in the generic run (chat-cards: mock mode, because it
# refuses to start without a key; multichat: the three EventSub fields,
# because it refuses a Twitch secret without them).
#
# Knobs (environment):
#   CONTRACT_SETTINGS       a JSON file to lay over the defaults instead of
#                           that fixture
#   CONTRACT_START_TIMEOUT  seconds to wait for the health URL (default 90)
#   CONTRACT_STOP_TIMEOUT   seconds SIGTERM may take (default 10)
# shellcheck disable=SC2016  # jq filters are single-quoted so that jq, not the shell, reads their $variables
set -euo pipefail

CONTRACT_HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONTRACT_START_TIMEOUT="${CONTRACT_START_TIMEOUT:-90}"
CONTRACT_STOP_TIMEOUT="${CONTRACT_STOP_TIMEOUT:-10}"
CONTRACT_PID=""
CONTRACT_DIR=""
CONTRACT_ROOT=""
CONTRACT_SCENARIO=""

say() { printf '%s\n' "$*"; }

# fail <text>: the reason, the plugin's output so far, exit 1.
fail() {
  say "FAILED (${CONTRACT_SCENARIO:-setup}): $*" >&2
  if [ -n "$CONTRACT_DIR" ] && [ -f "$CONTRACT_DIR/log" ]; then
    say "---- the plugin's output ----" >&2
    cat "$CONTRACT_DIR/log" >&2
    say "-----------------------------" >&2
  fi
  exit 1
}

# A process that exited but was not waited for yet still has a /proc entry
# (a zombie), so "is it running" has to look at its state.
contract_alive() {
  [ -n "$1" ] && [ -r "/proc/$1/status" ] && ! grep -q '^State:[[:space:]]*Z' "/proc/$1/status" 2>/dev/null
}

contract_cleanup() {
  if contract_alive "$CONTRACT_PID"; then
    kill -KILL "$CONTRACT_PID" 2>/dev/null || true
  fi
  if [ -n "$CONTRACT_ROOT" ] && [ -z "${CONTRACT_KEEP:-}" ]; then
    rm -rf -- "$CONTRACT_ROOT"
  fi
}

# contract_init <plugin store path>: checks the package's shape and makes the
# scratch directory every scenario lives under.
contract_init() {
  PLUGIN="${1:?usage: contract.sh <plugin store path>}"
  PLUGIN="${PLUGIN%/}"
  MANIFEST="$PLUGIN/share/mailroom-plugin/manifest.json"
  [ -f "$PLUGIN/bin/mailroom-plugin" ] && [ -x "$PLUGIN/bin/mailroom-plugin" ] \
    || fail "$PLUGIN/bin/mailroom-plugin is not an executable file"
  [ ! -L "$PLUGIN/bin/mailroom-plugin" ] || fail "$PLUGIN/bin/mailroom-plugin is a symlink (mailroom runs that exact path)"
  jq -e '.api == 1 and (.id | type) == "string" and (.health.path | type) == "string"' "$MANIFEST" >/dev/null \
    || fail "$MANIFEST is not a manifest for plugin API 1"
  PLUGIN_ID="$(jq -r .id "$MANIFEST")"
  if [ -z "${CONTRACT_SETTINGS:-}" ] && [ -f "$CONTRACT_HERE/fixtures/$PLUGIN_ID-contract-settings.json" ]; then
    CONTRACT_SETTINGS="$CONTRACT_HERE/fixtures/$PLUGIN_ID-contract-settings.json"
  fi
  CONTRACT_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/mailroom-plugin-contract.XXXXXX")"
  trap contract_cleanup EXIT
}

# contract_port: a loopback port nothing listens on right now.
contract_port() {
  local port
  for _ in $(seq 1 100); do
    port=$((20000 + RANDOM % 20000))
    if ! (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
      say "$port"
      return 0
    fi
  done
  fail "no free loopback port found"
}

# contract_fresh <scenario name>: new, empty directories for one start, and a
# settings file that holds the manifest's defaults.
contract_fresh() {
  CONTRACT_SCENARIO="$1"
  CONTRACT_DIR="$CONTRACT_ROOT/$(printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_')"
  rm -rf -- "$CONTRACT_DIR"
  mkdir -p "$CONTRACT_DIR/secrets" "$CONTRACT_DIR/state-real" "$CONTRACT_DIR/runtime" "$CONTRACT_DIR/cache"
  chmod 700 "$CONTRACT_DIR/secrets" "$CONTRACT_DIR/state-real" "$CONTRACT_DIR/runtime"
  # /var/lib/mailroom-plugins/<id> -> ../private/mailroom-plugins/<id>
  ln -s state-real "$CONTRACT_DIR/state"
  jq '[.settings[] | {key, value: .default}] | from_entries' "$MANIFEST" >"$CONTRACT_DIR/settings.json"
  # For the plugins' own tests, which source this file.
  STATE="$CONTRACT_DIR/state"
  # shellcheck disable=SC2034
  RUNTIME="$CONTRACT_DIR/runtime"
}

# contract_again: the directories of the current scenario for another start,
# as after a restart of the unit: the runtime directory is new, state, cache,
# settings and secrets are what they were.
contract_again() {
  rm -rf -- "$CONTRACT_DIR/runtime" "$CONTRACT_DIR/log"
  mkdir -m 700 "$CONTRACT_DIR/runtime"
}

# contract_settings <jq filter> [jq arguments...]: changes the settings file,
# for example `contract_settings '.mock = true'`.
contract_settings() {
  local filter="$1"
  shift
  jq "$@" "$filter" "$CONTRACT_DIR/settings.json" >"$CONTRACT_DIR/settings.json.new"
  mv -f "$CONTRACT_DIR/settings.json.new" "$CONTRACT_DIR/settings.json"
}

# contract_generic_settings: lays CONTRACT_SETTINGS (the plugin's fixture, see
# the header) over the defaults of the current scenario.
contract_generic_settings() {
  if [ -n "${CONTRACT_SETTINGS:-}" ]; then
    contract_settings '. + $extra[0]' --slurpfile extra "$CONTRACT_SETTINGS"
  fi
}

# contract_secret <key> <value>: the secret as mailroom stores it: the value
# as entered, no newline added, mode 0400.
contract_secret() {
  rm -f -- "$CONTRACT_DIR/secrets/$1"
  printf '%s' "$2" >"$CONTRACT_DIR/secrets/$1"
  chmod 400 "$CONTRACT_DIR/secrets/$1"
}

# contract_start: starts the entry point in the background with exactly the
# contract's environment. PATH names a directory that does not exist.
contract_start() {
  CONTRACT_PORT="$(contract_port)"
  BASE="http://127.0.0.1:$CONTRACT_PORT"
  env -i \
    PATH=/mailroom-plugin-contract/no-such-directory \
    MAILROOM_PLUGIN_API=1 \
    MAILROOM_PLUGIN_ID="$PLUGIN_ID" \
    MAILROOM_PLUGIN_HOST=127.0.0.1 \
    MAILROOM_PLUGIN_PORT="$CONTRACT_PORT" \
    MAILROOM_PLUGIN_SETTINGS="$CONTRACT_DIR/settings.json" \
    MAILROOM_PLUGIN_SECRETS="$CONTRACT_DIR/secrets" \
    MAILROOM_PLUGIN_STATE="$CONTRACT_DIR/state" \
    MAILROOM_PLUGIN_RUNTIME="$CONTRACT_DIR/runtime" \
    MAILROOM_PLUGIN_CACHE="$CONTRACT_DIR/cache" \
    "$@" \
    "$PLUGIN/bin/mailroom-plugin" >>"$CONTRACT_DIR/log" 2>&1 &
  CONTRACT_PID=$!
}

# contract_status <path>: the HTTP status of a GET, "000" when nothing answers.
contract_status() {
  curl --silent --output /dev/null --max-time 5 --write-out '%{http_code}' "$BASE$1" || true
}

# contract_get <path> [status]: a GET that must answer with that status (200).
contract_get() {
  local want="${2:-200}" got
  got="$(contract_status "$1")"
  [ "$got" = "$want" ] || fail "GET $1 answered $got, expected $want"
}

# contract_wait_healthy: until the manifest's health URL answers 200.
contract_wait_healthy() {
  local health deadline
  health="$(jq -r .health.path "$MANIFEST")"
  deadline=$((SECONDS + CONTRACT_START_TIMEOUT))
  until [ "$(contract_status "$health")" = 200 ]; do
    contract_alive "$CONTRACT_PID" || fail "the plugin ended before its health URL ($health) answered"
    [ "$SECONDS" -lt "$deadline" ] || fail "the health URL ($health) did not answer 200 within $CONTRACT_START_TIMEOUT s"
    sleep 0.2
  done
}

# contract_wait_exit <seconds>: waits for the plugin to end by itself and sets
# CONTRACT_STATUS; fails when it is still running after that long.
contract_wait_exit() {
  local deadline=$((SECONDS + $1))
  while contract_alive "$CONTRACT_PID"; do
    [ "$SECONDS" -lt "$deadline" ] || fail "the plugin is still running after $1 s"
    sleep 0.1
  done
  CONTRACT_STATUS=0
  wait "$CONTRACT_PID" || CONTRACT_STATUS=$?
  CONTRACT_PID=""
}

# contract_stop: SIGTERM, gone within CONTRACT_STOP_TIMEOUT, status 0 or 143.
contract_stop() {
  contract_alive "$CONTRACT_PID" || fail "the plugin is not running any more"
  kill -TERM "$CONTRACT_PID"
  contract_wait_exit "$CONTRACT_STOP_TIMEOUT"
  case "$CONTRACT_STATUS" in
    0 | 143) ;;
    *) fail "the plugin ended with status $CONTRACT_STATUS after SIGTERM (0 or 143 expected)" ;;
  esac
  # The entry point must have BECOME the server (`exec`). One that started it
  # as a child dies of the signal alone and leaves the server listening.
  if (exec 3<>"/dev/tcp/127.0.0.1/$CONTRACT_PORT") 2>/dev/null; then
    fail "something still listens on port $CONTRACT_PORT after the plugin ended (the entry point did not exec its server)"
  fi
}

# contract_refuses <grep pattern> [environment assignments...]: the plugin
# must NOT start: exit status 78 within 20 s, and one line of its output that
# matches. 78 is what mailroom's unit does not restart.
contract_refuses() {
  local pattern="$1"
  shift
  contract_start "$@"
  contract_wait_exit 20
  [ "$CONTRACT_STATUS" = 78 ] || fail "the plugin ended with status $CONTRACT_STATUS, expected the refusal status 78"
  grep -Eq -- "$pattern" "$CONTRACT_DIR/log" || fail "no line of the refusal matches: $pattern"
  [ "$(wc -l <"$CONTRACT_DIR/log")" -eq 1 ] || fail "a refusal is ONE line, the plugin wrote $(wc -l <"$CONTRACT_DIR/log")"
}

# contract_env <NAME>: prints that variable of the running server's
# environment; returns 1 when the server does not have it.
contract_env() {
  local entry
  while IFS= read -r -d '' entry; do
    if [ "${entry%%=*}" = "$1" ]; then
      printf '%s' "${entry#*=}"
      return 0
    fi
  done <"/proc/$CONTRACT_PID/environ"
  return 1
}

# contract_pages: every overlay path and page of the manifest answers 200 to
# a plain GET, whatever secrets are set. That is the request OBS makes:
# mailroom builds an overlay's URL from the manifest's path and cannot add a
# token to it.
contract_pages() {
  local path
  while IFS= read -r path; do
    contract_get "$path"
  done < <(jq -r '(.overlays[].path), (.pages[].path)' "$MANIFEST")
}

# contract_scenario <name> [secret keys...]: one start with those secrets set.
contract_scenario() {
  local name="$1" key
  shift
  contract_fresh "$name"
  contract_generic_settings
  for key in "$@"; do
    contract_secret "$key" "contract-value-of-$key"
  done
  contract_start
  contract_wait_healthy
  contract_pages
  contract_stop
  [ -L "$STATE" ] || fail "the state directory's symlink was replaced"
  say "ok   $PLUGIN_ID: $name (health, $(jq '(.overlays + .pages) | length' "$MANIFEST") pages, SIGTERM -> $CONTRACT_STATUS)"
}

# contract_refusals: what every entry point must turn down before it starts
# anything, with exit status 78 and one line: a contract of another version,
# another plugin's id, a settings file that is not JSON, and a setting whose
# value does not fit the type its manifest declares.
contract_refusals() {
  local key type wrong
  contract_fresh "refuses another API version"
  contract_refuses 'MAILROOM_PLUGIN_API' MAILROOM_PLUGIN_API=2
  contract_fresh "refuses another plugin's id"
  contract_refuses 'MAILROOM_PLUGIN_ID' MAILROOM_PLUGIN_ID=not-this-plugin
  contract_fresh "refuses a settings file that is not JSON"
  printf 'not json\n' >"$CONTRACT_DIR/settings.json"
  contract_refuses 'is not a JSON object'
  key="$(jq -r '[.settings[] | select(.type != "json")][0].key // empty' "$MANIFEST")"
  if [ -n "$key" ]; then
    type="$(jq -r --arg key "$key" '.settings[] | select(.key == $key) | .type' "$MANIFEST")"
    # A number where text belongs, text where anything else belongs.
    case "$type" in
      string | select) wrong=7 ;;
      *) wrong='"not this"' ;;
    esac
    contract_fresh "refuses a setting of the wrong type"
    contract_settings '.[$key] = $wrong' --arg key "$key" --argjson wrong "$wrong"
    contract_refuses "setting $key must be "
  fi
  say "ok   $PLUGIN_ID: refuses what is not its contract (exit status 78, one line each)"
}

# contract_no_trap: the entry point's script holds no `trap` command (looked
# for at the start of a line, which is where the prelude had its own). The
# reason is with contract_shell_signals below, which looks at a running entry
# point but only up to the moment it holds it; this covers the lines after.
contract_no_trap() {
  local found
  CONTRACT_SCENARIO="no trap in the entry point"
  CONTRACT_DIR=""
  if found="$(grep -nE '^[[:space:]]*trap([[:space:]]|$)' "$PLUGIN/bin/mailroom-plugin")"; then
    fail "the entry point sets a trap (line ${found%%:*} of $PLUGIN/bin/mailroom-plugin). bash acts on a signal it handles only between two commands: a SIGTERM that arrives while it starts the server is lost, and the plugin runs on through its stop (see lib.nix)"
  fi
  say "ok   $PLUGIN_ID: the entry point sets no trap"
}

# contract_signal_mask <SigCgt|SigIgn>: the signals the plugin's main process
# handles itself, or ignores, as a number (bit n-1 is signal n).
contract_signal_mask() {
  local name value
  while read -r name value; do
    if [ "$name" = "$1:" ]; then
      say "$((16#$value))"
      return 0
    fi
  done <"/proc/$CONTRACT_PID/status"
  return 1
}

# contract_shell_signals: while the entry point is still the shell, SIGTERM
# and SIGHUP have their default action: the shell neither handles nor ignores
# them. Then, and only then, the kernel ends the process at whatever instant
# the signal arrives.
#
# A shell that handles a signal (a trap for it, or an EXIT trap: bash then
# handles every fatal signal in order to run it) only notes that it arrived
# and acts between two commands. Two things follow. While it waits for a
# command, the signal waits too. And a signal that arrives while bash starts
# the server, after the last command and before the server has replaced the
# shell, is noted and thrown away with the shell: the server never hears of
# it, and the unit hangs in its stop until systemd kills it. No test can aim
# at those few milliseconds every time, so this one holds the entry point in
# the middle of its start and looks at what it handles.
#
# The hold: the prelude writes the checked settings through
# <runtime>/plugin-settings.json.tmp (`render` in lib.nix) and renames that to
# plugin-settings.json, which every `setting` call reads. Here the temporary
# name is a FIFO that this script keeps open for reading AND writing. The
# prelude's write goes into the pipe and the pipe gets the final name (once
# it has, the shell is past everything the prelude sets up); the first
# `setting` of the body then reads the pipe and waits for an end that does
# not come while this script holds its writing end. So the entry point stays
# the shell, in the middle of its body. An entry point that reads no setting
# is not held; this then says so.
#
# SIGINT and SIGQUIT are left out. bash ignores SIGQUIT by itself, and this
# script starts the plugin in the background, where a shell without job
# control has both ignored from the start.
contract_shell_signals() {
  local shell pipe deadline caught ignored signal bit
  contract_fresh "signals while the entry point is still the shell"
  contract_generic_settings
  shell="$(head -n 1 "$PLUGIN/bin/mailroom-plugin")"
  shell="${shell#'#!'}"
  shell="${shell%% *}"
  [ -x "$shell" ] || fail "the entry point's first line names no interpreter ($shell)"
  pipe="$CONTRACT_DIR/runtime/plugin-settings.json"
  mkfifo -m 600 "$pipe.tmp"
  contract_start
  # Opened after the start, so that the plugin does not inherit the descriptor
  # (its own copy of the writing end would outlive this test). Reading and
  # writing: such an open of a FIFO does not wait for the other side.
  exec 9<>"$pipe.tmp"
  deadline=$((SECONDS + CONTRACT_START_TIMEOUT))
  until [ -p "$pipe" ]; do
    contract_alive "$CONTRACT_PID" || fail "the plugin ended before its prelude had written the settings"
    [ "$SECONDS" -lt "$deadline" ] \
      || fail "the prelude did not write the settings through ${pipe##*/}.tmp within $CONTRACT_START_TIMEOUT s (this step holds the entry point by that file: it moves with \`render\` in lib.nix)"
    sleep 0.02
  done
  if ! caught="$(contract_signal_mask SigCgt)" || ! ignored="$(contract_signal_mask SigIgn)"; then
    fail "the plugin ended while it was held, or /proc does not show what it handles"
  fi
  # Looked at AFTER the masks were read: the program only ever changes from
  # the shell to the server, so the masks are the shell's.
  [ "/proc/$CONTRACT_PID/exe" -ef "$shell" ] \
    || fail "the entry point is not its shell any more, so it was not held: it read no setting after the prelude. This step cannot look at such a plugin"
  for signal in TERM:15 HUP:1; do
    bit=$((1 << (${signal#*:} - 1)))
    if [ $((caught & bit)) -ne 0 ]; then
      fail "while it is still the shell, the entry point handles SIG${signal%:*} itself (a trap). bash acts on such a signal only between two commands: one that arrives while it starts the server is lost, and the plugin runs on through its stop (see lib.nix)"
    fi
    if [ $((ignored & bit)) -ne 0 ]; then
      fail "the entry point ignores SIG${signal%:*}, and the server it starts inherits that: the plugin could not be stopped"
    fi
  done
  # And the signal does what the masks say: the shell is gone at once, of the
  # signal, without a word. (The commands it was waiting for end when this
  # script lets go of the pipe.)
  kill -TERM "$CONTRACT_PID"
  contract_wait_exit "$CONTRACT_STOP_TIMEOUT"
  exec 9>&-
  [ "$CONTRACT_STATUS" = 143 ] \
    || fail "the entry point ended with status $CONTRACT_STATUS after a SIGTERM while it was still the shell (143 expected: ended by the signal)"
  if grep -q 'ended without starting the server' "$CONTRACT_DIR/log"; then
    fail "a SIGTERM during the start was reported as an entry point that starts no server"
  fi
  say "ok   $PLUGIN_ID: while it is still the shell the entry point leaves SIGTERM and SIGHUP alone (SIGTERM there -> 143)"
}

# contract_early_stops: SIGTERM a few milliseconds into a start, at several
# offsets, so that some land while the entry point is still the shell of the
# prelude and some after it became the server. Either way the plugin must be
# gone with status 0 or 143, and its log must not hold the line the prelude
# keeps for a body that ends without starting a server: a signal is not that
# mistake. (What these offsets cannot do is aim at the moment the shell
# becomes the server: that is contract_shell_signals.)
#
# Each offset has directories of its own (contract_fresh), and needs them. A
# shell without a trap is ended at once and does not wait for the command it
# was running: a `jq` or a `mv` of the prelude finishes by itself a moment
# after the plugin's main process is gone. A next start in the same runtime
# directory can lose the temporary file it has just written to that `mv`, and
# end with status 1. (Seen with a script that restarted in place: 9 of 26500
# starts. mailroom's unit starts a plugin again only when every process of
# the start before is gone.)
contract_early_stops() {
  local delay
  for delay in 0 0.005 0.01 0.02 0.03 0.05 0.08 0.12; do
    contract_fresh "SIGTERM $delay s after the start"
    contract_generic_settings
    contract_start
    sleep "$delay"
    kill -TERM "$CONTRACT_PID" 2>/dev/null || true
    contract_wait_exit "$CONTRACT_STOP_TIMEOUT"
    case "$CONTRACT_STATUS" in
      0 | 143) ;;
      *) fail "the plugin ended with status $CONTRACT_STATUS after an early SIGTERM (0 or 143 expected)" ;;
    esac
    if grep -q 'ended without starting the server' "$CONTRACT_DIR/log"; then
      fail "a SIGTERM during the start was reported as an entry point that starts no server"
    fi
  done
  say "ok   $PLUGIN_ID: SIGTERM in the first moments of a start ends it quietly (8 offsets up to 120 ms)"
}

contract_main() {
  local -a secrets=()
  local key
  contract_init "$@"
  contract_no_trap
  mapfile -t secrets < <(jq -r '.secrets[].key' "$MANIFEST")
  contract_scenario "no secret"
  # A secrets directory that is not there at all is "no secret is set" too.
  contract_fresh "no secrets directory"
  rmdir "$CONTRACT_DIR/secrets"
  contract_generic_settings
  contract_start
  contract_wait_healthy
  contract_stop
  say "ok   $PLUGIN_ID: no secrets directory (health, SIGTERM -> $CONTRACT_STATUS)"
  if [ "${#secrets[@]}" -gt 0 ]; then
    contract_scenario "every secret" "${secrets[@]}"
    for key in "${secrets[@]}"; do
      contract_scenario "only $key" "$key"
    done
  fi
  contract_shell_signals
  contract_early_stops
  contract_refusals
  say "ok   $PLUGIN_ID: the contract holds"
}

# Run when executed, stay quiet when sourced by a plugin's own test.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  contract_main "$@"
fi
