#!/usr/bin/env bash
# prelude.sh — what lib.nix's prelude does where a plugin's body ends, and
# the two signal steps of contract.sh against entry points that carry the
# mistake they are there to find.
#
#   prelude.sh <directory with one built entry point per case>
#
# The cases are the bodies of prelude.nix (the check `mailroom-plugins-prelude`
# builds them and runs this). None of them is a real plugin: nothing listens,
# nothing is fetched. To run it by hand:
#   nix build .#checks.x86_64-linux.mailroom-plugins-prelude.cases
#   bash flakes/mailroom-plugins/tests/prelude.sh ./result
#
# A body that ends without a server:
#   no-exec, no-newline   exit status 78 and the one line that says so
#                         (78: mailroom's unit does not restart it)
#   exec-fails            bash's status for a program that is not there (127)
#                         and no such line: that failure is restarted
#   fails                 the failing command's status, and not a word
# Signals:
#   good                  passes contract_no_trap and contract_shell_signals
#   exit-trap             both must FAIL it: an EXIT trap alone makes bash
#                         handle SIGTERM itself
#   hup-trap              contract_shell_signals must fail it (a trap that
#                         contract_no_trap's look at the script does not see)
#   ignores-term          contract_shell_signals must fail it
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=contract.sh
source "$here/contract.sh"

CASES="${1:?usage: prelude.sh <directory with one built entry point per case>}"
CASES="${CASES%/}"
contract_init "$CASES/good"

# use <case>: the entry point of that case from here on. (All cases share one
# manifest, so what contract_init read from the first holds for each.)
use() {
  PLUGIN="$CASES/$1"
  [ -x "$PLUGIN/bin/mailroom-plugin" ] || fail "there is no case \"$1\" in $CASES"
}

# ended <case> <status>: starts that case and waits for it to end by itself
# with that status.
ended() {
  use "$1"
  contract_fresh "a body that ends without a server: $1"
  contract_start
  contract_wait_exit 20
  [ "$CONTRACT_STATUS" = "$2" ] || fail "the entry point ended with status $CONTRACT_STATUS, expected $2"
}

# must_fail <case> <step of contract.sh> <grep pattern>: that step must turn
# this entry point down, with a reason that matches. The step runs in a
# subshell (its `fail` ends the subshell), which also ends what it started.
# (errexit is switched off around the subshell and on inside it: bash ignores
# it in everything that runs to the left of a `||`, a subshell included.)
must_fail() {
  local out status
  use "$1"
  set +e
  out="$(
    set -e
    trap 'if contract_alive "$CONTRACT_PID"; then kill -KILL "$CONTRACT_PID" 2>/dev/null || true; fi' EXIT
    "$2" 2>&1
  )"
  status=$?
  set -e
  CONTRACT_SCENARIO="$2 against the case $1"
  CONTRACT_DIR=""
  [ "$status" = 1 ] || fail "$2 ended with status $status for an entry point it must turn down. It said: $out"
  grep -Eq -- "$3" <<<"$out" || fail "$2 turned the entry point down, but not for the reason expected ($3). It said: $out"
}

# ---- a body that ends without a server ----
for name in no-exec no-newline; do
  use "$name"
  contract_fresh "a body that ends without a server: $name"
  contract_refuses '^mailroom-plugin prelude-test: the entry point ended without starting the server$'
done
say "ok   prelude: a body that runs off its end is reported (exit status 78, one line), also one without a last newline"

ended exec-fails 127
grep -q 'no-such-program' "$CONTRACT_DIR/log" || fail "bash's own message about the program is missing"
! grep -q 'ended without starting the server' "$CONTRACT_DIR/log" \
  || fail "an exec that failed was reported as a body that starts no server"
ended fails 1
[ ! -s "$CONTRACT_DIR/log" ] || fail "a failing command left a line of the prelude"
say "ok   prelude: an exec that fails and a command that fails keep their own status (127, 1): they are restarted"

# ---- signals ----
use good
contract_no_trap
contract_shell_signals

must_fail exit-trap contract_no_trap 'the entry point sets a trap \(line [0-9]+ of '
must_fail exit-trap contract_shell_signals 'the entry point handles SIGTERM itself'
must_fail hup-trap contract_shell_signals 'the entry point handles SIGHUP itself'
must_fail ignores-term contract_shell_signals 'the entry point ignores SIGTERM'
say "ok   prelude: the signal steps turn down an EXIT trap, a trap for SIGHUP and an ignored SIGTERM"
