# prelude.nix — the check `mailroom-plugins-prelude`: what ../lib.nix's prelude
# does where a plugin's body ENDS, and the two steps of contract.sh that look
# at signals, each shown on entry points that are built for this test only.
#
#   callPackage ./prelude.nix { mkPlugin = <../lib.nix, called>; } -> the check
#
# The three real plugins cannot show any of this. All of them `exec` a server,
# so the lines after a body never run in their checks, and none of them sets a
# trap, so their checks only ever show the two signal steps PASSING. A step
# that could not fail would pass there just the same. Here each body below is
# one case: four ways for a body to end without a server, one body that is
# right, and three that carry the mistake the signal steps are there to find
# (./prelude.sh says what each must lead to).
{
  lib,
  mkPlugin,
  linkFarm,
  runCommand,
  jq,
}: let
  # As little of a manifest as mkPlugin and contract.sh read. One string
  # setting: the bodies that must be HELD by contract_shell_signals read it,
  # which is where that step holds an entry point.
  manifest = {
    id = "prelude-test";
    name = "Prelude test";
    summary = "an entry point for the prelude's own test";
    version = "0";
    api = 1;
    health.path = "/";
    settings = [
      {
        key = "word";
        label = "Word";
        type = "string";
        default = "";
      }
    ];
    secrets = [];
    overlays = [];
    pages = [];
  };

  # What every body that gets as far as a server does: it reads the setting
  # and becomes a program that waits. (coreutils is on every entry point's
  # PATH: mkPlugin puts it there.)
  serve = ''
    setting .word >/dev/null
    exec sleep 600
  '';

  bodies = {
    # ---- a body that ends without a server ----
    # Runs off its end: the prelude's last line reports it, status 78.
    no-exec = ''
      setting .word >/dev/null
    '';
    # The same with no newline after its last command: the line that follows
    # the body must not be glued to it.
    no-newline = "true";
    # An `exec` that fails: bash's own message and status, not the 78 that
    # would keep mailroom's unit from trying again.
    exec-fails = ''
      exec /mailroom-plugin-prelude-test/no-such-program
    '';
    # A command that fails (errexit): its status, and no word from the prelude.
    fails = ''
      false
    '';

    # ---- signals ----
    good = serve;
    # What an earlier prelude did to report a body without a server. bash
    # handles every fatal signal itself once an EXIT trap is set.
    exit-trap = ''
      trap 'true' EXIT
      ${serve}'';
    # A trap that is not at the start of a line: contract_no_trap does not see
    # it, contract_shell_signals must.
    hup-trap = ''
      true && trap 'true' HUP
      ${serve}'';
    # Ignored, not handled: the server would inherit that and never stop.
    ignores-term = ''
      true && trap "" TERM
      ${serve}'';
  };
in
  runCommand "mailroom-plugins-prelude" {
    nativeBuildInputs = [jq];
    cases = linkFarm "mailroom-plugins-prelude-cases" (lib.mapAttrs (_: entry:
      mkPlugin {
        id = "prelude-test";
        inherit manifest entry;
      })
    bodies);
    tests = ./.;
  } ''
    export HOME="$TMPDIR/home"
    mkdir -p "$HOME"
    bash "$tests/prelude.sh" "$cases"
    touch $out
  ''
