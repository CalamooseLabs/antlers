# mkPlugin — builds one mailroom plugin package from its manifest and the bash
# body that starts its server.
#
#   mkPlugin { id; manifest; entry; runtimeInputs ? []; passthru ? {}; } -> derivation
#     $out/bin/mailroom-plugin                    the entry point (plugin contract, API 1)
#     $out/share/mailroom-plugin/manifest.json    builtins.toJSON manifest
#
# `manifest` is the plugin's entry of ./catalogue.nix, written out unchanged:
# the catalogue and the installed manifest have ONE source and cannot drift.
#
# The entry point is a `writeShellApplication` (errexit, nounset, pipefail, and
# shellcheck at build time) made of the prelude below, the plugin's own
# `entry`, which must end by `exec`ing the server, and one last line that
# reports a body which did not. Neither part sets a trap: a shell that handles
# a signal can lose it while it starts the server (the prelude says how). The
# prelude is the part every plugin would otherwise repeat, and the part where
# a mistake is expensive:
#
#   * It checks what mailroom handed over (MAILROOM_PLUGIN_API, the id, host,
#     port and the five paths) and refuses with ONE line and exit status 78
#     when something is off. 78 is what mailroom's unit lists under
#     RestartPreventExitStatus: the plugin then shows as failed with that line
#     in its log, instead of being restarted for ever.
#   * It lays the operator's settings over the manifest's defaults and checks
#     every value against the manifest's type (and a number's min/max, a
#     select's options). mailroom validates on save, but an entry point that
#     trusted the file would turn one bad value into a crash loop of the app.
#     The result is what `setting` reads, so no entry point carries a default
#     of its own: catalogue.nix is the only place a default is written.
#   * `secret_file` / `secret` answer "is this secret set" the same way for
#     every plugin: a file that holds at least one character that is not white
#     space. All three apps trim what they read and treat an empty token either
#     as "no token" or as a fatal error, so a secret of blanks counts as unset.
#     Nothing here prints a secret; `secret` writes it to stdout for a command
#     substitution and nowhere else.
#
# The contract is restated in ./README.md; the unit that runs a plugin, and
# everything else on mailroom's side of it, is in the mailroom repository.
{
  lib,
  writeShellApplication,
  writeText,
  runCommandLocal,
  coreutils,
  gnugrep,
  jq,
}: {
  id,
  manifest,
  entry,
  runtimeInputs ? [],
  passthru ? {},
}: let
  manifestFile = writeText "mailroom-plugin-${id}-manifest.json" (builtins.toJSON manifest);

  prelude = ''
    # ---- the plugin contract (API 1): shared by every mailroom plugin ----
    PLUGIN_ID=${lib.escapeShellArg id}
    PLUGIN_MANIFEST=${manifestFile}

    # Everything this process writes (the rendered settings, the app's state)
    # is the plugin's own.
    umask 077

    log() { printf 'mailroom-plugin %s: %s\n' "$PLUGIN_ID" "$*" >&2; }

    # die <text>: one line, then the exit status that tells systemd not to try
    # again (see lib.nix). For what only the operator can put right.
    die() {
      log "$*"
      exit 78
    }

    # The body below must REPLACE this shell with the server (`exec`): systemd
    # signals the unit's main process, and a shell that merely waited for its
    # child would swallow the SIGTERM.
    #
    # Until then a Stop or a Restart may arrive at any instant (pressed right
    # after Start, or the restart that follows a Save), and it must end this
    # shell there and then. That is why NOTHING here sets a trap, and why a
    # body must not set one either. bash acts on a signal it handles itself
    # only between two commands: its handler notes the signal and bash goes on
    # with what it was doing. (Measured with bash 5.3: a SIGTERM sent to a
    # shell with a trap for it, while it waits for a command, does nothing
    # until that command has ended.) A SIGTERM that arrives while bash starts
    # the server, in the moments it takes to expand the words of the `exec`
    # line and to find the program, is noted and then thrown away with the
    # shell that noted it. The server starts and never hears of it; the unit
    # hangs in its stop until systemd's time-out, is killed and ends "failed".
    # An EXIT trap alone does the same: to run it, bash handles every fatal
    # signal itself. (An earlier version of this prelude had both, to report a
    # body that ends without a server. Of the SIGTERMs sent within 4 ms of its
    # `exec`, 2 to 5 in 1000 left the server running.)
    #
    # A shell without a trap leaves SIGTERM and SIGHUP at their default
    # action: the kernel ends the process at whatever instant, the `exec`
    # included, with the status of the signal (143 for SIGTERM, which is how a
    # stopped unit ends) and without a line in the log. What bash does with
    # two other signals in every script stays as it is: it ignores SIGQUIT,
    # and a SIGINT is for the command it is waiting for. mailroom's unit stops
    # a plugin with SIGTERM.
    #
    # tests/contract.sh holds an entry point in the middle of its start and
    # looks at what it handles (contract_shell_signals); tests/prelude.sh runs
    # that step against bodies that do set a trap.

    if [ "''${MAILROOM_PLUGIN_API:-}" != 1 ]; then
      die "MAILROOM_PLUGIN_API is \"''${MAILROOM_PLUGIN_API:-}\", this package speaks plugin API 1 (mailroom starts it, with the variables of the plugin contract)"
    fi
    if [ "''${MAILROOM_PLUGIN_ID:-}" != "$PLUGIN_ID" ]; then
      die "MAILROOM_PLUGIN_ID is \"''${MAILROOM_PLUGIN_ID:-}\", this package is the plugin \"$PLUGIN_ID\""
    fi
    if [ -z "''${MAILROOM_PLUGIN_HOST:-}" ]; then
      die "MAILROOM_PLUGIN_HOST is not set"
    fi
    if ! [[ "''${MAILROOM_PLUGIN_PORT:-}" =~ ^[1-9][0-9]{0,4}$ ]] || [ "$MAILROOM_PLUGIN_PORT" -gt 65535 ]; then
      die "MAILROOM_PLUGIN_PORT is \"''${MAILROOM_PLUGIN_PORT:-}\", not a port"
    fi
    if ! [ -f "''${MAILROOM_PLUGIN_SETTINGS:-}" ] || ! [ -r "$MAILROOM_PLUGIN_SETTINGS" ]; then
      die "MAILROOM_PLUGIN_SETTINGS (\"''${MAILROOM_PLUGIN_SETTINGS:-}\") is not a readable file"
    fi
    for plugin_var in MAILROOM_PLUGIN_STATE MAILROOM_PLUGIN_RUNTIME MAILROOM_PLUGIN_CACHE; do
      if ! [ -d "''${!plugin_var:-}" ]; then
        die "$plugin_var (\"''${!plugin_var:-}\") is not a directory"
      fi
    done
    unset plugin_var
    # The secrets directory holds one file per secret that is SET. One that
    # does not exist at all therefore reads as "no secret is set", the same as
    # an empty one; only a path that is something else is refused.
    if [ -z "''${MAILROOM_PLUGIN_SECRETS:-}" ]; then
      die "MAILROOM_PLUGIN_SECRETS is not set"
    fi
    if [ -e "$MAILROOM_PLUGIN_SECRETS" ] && ! [ -d "$MAILROOM_PLUGIN_SECRETS" ]; then
      die "MAILROOM_PLUGIN_SECRETS ($MAILROOM_PLUGIN_SECRETS) is not a directory"
    fi
    for plugin_var in MAILROOM_PLUGIN_STATE MAILROOM_PLUGIN_RUNTIME; do
      if ! [ -w "''${!plugin_var}" ]; then
        die "$plugin_var (''${!plugin_var}) is not writable"
      fi
    done
    unset plugin_var

    # The contract's variables are the only source: the names systemd and the
    # apps know are set from them, whatever the caller's environment held.
    export HOME="$MAILROOM_PLUGIN_STATE"
    export STATE_DIRECTORY="$MAILROOM_PLUGIN_STATE"
    export CACHE_DIRECTORY="$MAILROOM_PLUGIN_CACHE"

    # render <file> <jq arguments...>: jq's output, written to <file> through a
    # temporary name so that a failed run leaves no half-written file. A filter
    # refuses a setting with `error("mailroom-plugin: <sentence>")`; the plugin
    # then does not start and that sentence is the line it leaves. Any other
    # jq failure is reported WITHOUT jq's text: jq quotes the value it choked
    # on, and a value may be something the operator pasted into the wrong box.
    render() {
      local out="$1" err status=0
      shift
      err="$(jq "$@" 2>&1 >"$out.tmp")" || status=$?
      if [ "$status" -ne 0 ]; then
        rm -f -- "$out.tmp"
        err="''${err%%$'\n'*}"
        case "$err" in
          *"): mailroom-plugin: "*) die "''${err#*"): mailroom-plugin: "}" ;;
          *) die "jq failed (status $status) while writing ''${out##*/}: the settings are not what the manifest describes" ;;
        esac
      fi
      mv -f -- "$out.tmp" "$out"
    }

    # The settings: the operator's values over the manifest's defaults, each
    # checked against the manifest's type. Keys the manifest does not know are
    # left out. A value that does not fit is the operator's to correct.
    if ! jq -e 'type == "object"' "$MAILROOM_PLUGIN_SETTINGS" >/dev/null 2>&1; then
      die "MAILROOM_PLUGIN_SETTINGS ($MAILROOM_PLUGIN_SETTINGS) is not a JSON object"
    fi
    PLUGIN_SETTINGS="$MAILROOM_PLUGIN_RUNTIME/plugin-settings.json"
    render "$PLUGIN_SETTINGS" -n --slurpfile manifest "$PLUGIN_MANIFEST" --slurpfile given "$MAILROOM_PLUGIN_SETTINGS" '
      def fits($f):
        if $f.type == "string" then type == "string"
        elif $f.type == "number" then
          type == "number" and ($f.min == null or . >= $f.min) and ($f.max == null or . <= $f.max)
        elif $f.type == "boolean" then type == "boolean"
        elif $f.type == "select" then . as $v | type == "string" and any($f.options[]?; . == $v)
        elif $f.type == "list" then type == "array" and all(.[]; type == "string")
        else true end;
      def expected($f):
        if $f.type == "string" then "a string"
        elif $f.type == "number" then
          "a number"
          + (if $f.min != null then " of at least \($f.min)" else "" end)
          + (if $f.max != null then (if $f.min != null then " and" else " of" end) + " at most \($f.max)" else "" end)
        elif $f.type == "boolean" then "true or false"
        elif $f.type == "select" then "one of: " + ($f.options // [] | join(", "))
        elif $f.type == "list" then "a list of strings"
        else "JSON" end;
      (if ($given | length) == 1 and ($given[0] | type) == "object" then $given[0]
       else error("mailroom-plugin: the settings file is not one JSON object") end) as $g
      | reduce $manifest[0].settings[] as $f ({};
          (if ($g | has($f.key)) and $g[$f.key] != null then $g[$f.key] else $f.default end) as $v
          | if ($v | fits($f)) then .[$f.key] = $v
            else error("mailroom-plugin: setting \($f.key) must be \(expected($f))") end)
    '

    # setting <jq filter>: the filter's raw output over the settings object,
    # for example `setting .segment` or `setting '.twitchChannels | length'`.
    setting() { jq -r -- "$1" "$PLUGIN_SETTINGS"; }

    # setting_is <key>: true when that boolean setting is on.
    setting_is() { jq -e --arg key "$1" '.[$key] == true' "$PLUGIN_SETTINGS" >/dev/null; }

    # setting_whole <key>: a number setting that the app takes as an integer,
    # printed without a fraction; refuses to start when it has one.
    setting_whole() {
      jq -e -r --arg key "$1" '.[$key] | select(type == "number" and . == floor) | floor | tostring' "$PLUGIN_SETTINGS" \
        || die "setting $1 must be a whole number"
    }

    # secret_file <key>: prints the path of that secret and returns 0 when it
    # is set (a regular file with at least one character that is not white
    # space); returns 1 and prints nothing otherwise.
    secret_file() {
      local path="$MAILROOM_PLUGIN_SECRETS/$1"
      if ! [ -f "$path" ] || ! [ -r "$path" ] || ! grep -q '[^[:space:]]' -- "$path"; then
        return 1
      fi
      printf '%s\n' "$path"
    }

    # secret <key>: the secret's content without its trailing newlines, on
    # stdout (for a command substitution only); returns 1 when it is not set.
    secret() {
      local path content
      path="$(secret_file "$1")" || return 1
      content="$(<"$path")" || return 1
      printf '%s' "$content"
    }

    # export_secret <VARIABLE> <key>: the secret in the server's environment
    # when it is set, and the variable REMOVED when it is not. These apps read
    # an empty variable as "the value is empty", which overrides their settings
    # file, and a value inherited from the caller is not this plugin's secret.
    export_secret() {
      local value
      if value="$(secret "$2")"; then
        export "$1=$value"
      else
        unset "$1"
      fi
    }

    # state_write_list: the state directory as the value of deno's
    # `--allow-write=`: the path mailroom names AND the path it resolves to,
    # comma separated. Deno compares paths as text (measured with deno 2.8.3):
    # a write is allowed when the path AS THE APP NAMES IT lies below a listed
    # one. Under systemd's DynamicUser the state directory is a symlink into
    # /var/lib/private. An app that names its files below $STATE_DIRECTORY as
    # given needs the first path; one that resolved the directory first needs
    # the second. A list with the resolved path alone refuses every write of
    # the former (which is what all three apps here are).
    state_write_list() {
      local real
      real="$(realpath -- "$MAILROOM_PLUGIN_STATE")" || die "MAILROOM_PLUGIN_STATE ($MAILROOM_PLUGIN_STATE) does not resolve"
      case "$MAILROOM_PLUGIN_STATE$real" in
        *,*) die "the state directory's path holds a comma, which a deno --allow-write list cannot carry" ;;
      esac
      if [ "$real" = "$MAILROOM_PLUGIN_STATE" ]; then
        printf '%s\n' "$real"
      else
        printf '%s,%s\n' "$MAILROOM_PLUGIN_STATE" "$real"
      fi
    }

    # ---- the plugin's own entry point: must end with `exec <server>` ----
  '';

  # What follows the body, as plain lines and not as an EXIT trap (see the
  # prelude for what a trap costs).
  ending = ''
    # ---- reached only when the body above did not `exec` the server ----
    # An `exec` that succeeds never comes back here. One that fails ends the
    # shell with bash's own message and a status that is not 0, as does any
    # other failing command (errexit). What is left is a body that ran off
    # its end: a packaging mistake, reported as one and not restarted.
    # (Not caught: a body that calls `exit 0` itself. Only a trap could see
    # that, and a trap loses signals.)
    die "the entry point ended without starting the server"
  '';

  script = writeShellApplication {
    name = "mailroom-plugin";
    runtimeInputs = [coreutils gnugrep jq] ++ runtimeInputs;
    # SC2016 ("expressions don't expand in single quotes"): the jq filters
    # handed to `render` are single-quoted so that the shell leaves jq's own
    # $variables alone. shellcheck knows that about `jq`, not about a function
    # that passes its arguments on to it.
    # SC2329 ("this function is never invoked"): the prelude is a set of
    # helpers, and no plugin calls every one of them. shellcheck says so only
    # of a script whose every path ends in an `exit`, which the last line
    # (`ending`) makes this one.
    excludeShellChecks = ["SC2016" "SC2329"];
    # (The "\n": a body whose last line has no newline must not run into it.)
    text = prelude + entry + "\n" + ending;
  };
in
  # A real directory with a real file in bin/, not a link into another store
  # path: mailroom checks that <store path>/bin/mailroom-plugin is an
  # executable file and runs exactly that path.
  runCommandLocal "mailroom-plugin-${id}-${manifest.version}" {
    pname = "mailroom-plugin-${id}";
    inherit (manifest) version;
    passthru = {inherit manifest manifestFile;} // passthru;
    meta = {
      description = "mailroom plugin: ${manifest.summary}";
      mainProgram = "mailroom-plugin";
      platforms = lib.platforms.linux;
    };
  } ''
    install -Dm0555 ${script}/bin/mailroom-plugin $out/bin/mailroom-plugin
    install -Dm0444 ${manifestFile} $out/share/mailroom-plugin/manifest.json
  ''
