# The cobblemon-overlay plugin: the OBS overlays for The Cobblemon Initiative,
# from the app in ../../cobblemon-overlay/app.
#
# It does NOT run `packages.cobblemon-overlay`. That is a `deno compile`d
# binary: a generic ELF that only starts on a host with `programs.nix-ld`, with
# `--allow-write=/var/lib/cobblemon-overlay` compiled in. A plugin package must
# run from its store path alone and writes wherever mailroom puts its state, so
# this runs the same sources with `deno run` (nixpkgs' deno is an ordinary Nix
# program) and passes the state directory as a flag. The trimmed sprites come
# from the package's `passthru.sprites`, a derivation of their own, so the
# compiled binary and its denort download never enter this closure.
{
  lib,
  mkPlugin,
  manifest,
  cobblemonOverlay,
  deno,
}: let
  # The app's sources and nothing else of ./app: the tests do not run here,
  # and deno.jsonc is not read (`--no-config`, below).
  appSrc = lib.fileset.toSource {
    root = ../../cobblemon-overlay/app;
    fileset = ../../cobblemon-overlay/app/src;
  };
  spriteSrc = ../../cobblemon-overlay/sprites;

  # What a content-addressed store path is named after: the hash part of a
  # source's path changes exactly when a file in it does, whatever nixpkgs is.
  fingerprint = path: builtins.head (builtins.match "${builtins.storeDir}/([0-9a-z]{32})-.*" (builtins.unsafeDiscardStringContext "${path}"));

  # The record behind the hand-kept counter of this plugin's catalogue version
  # ("<package version>+<counter>.<built>"): the hand-written part and the
  # sources it was given for. The `mailroom-plugins-catalogue` check compares
  # it with the tree and, when the app or the sprites changed, says what to
  # write here and in ../catalogue.nix. mailroom offers "Update" only when the
  # version moves, so a change that kept the old version would never reach an
  # installed plugin. The counter is for those two directories only: a change
  # to THIS file, to ../lib.nix or to ../../cobblemon-overlay/package.nix
  # moves the ".<built>" part, which ../catalogue.nix computes from their
  # bytes.
  released = {
    version = "1.0.0+1";
    app = "skwlx9j4x9k9fx7w9pafymvfn6mqyh8z";
    sprites = "r9hwbil3b25dgv97564nwm0bnj48mdjy";
  };
in
  mkPlugin {
    id = "cobblemon-overlay";
    inherit manifest;
    passthru = {
      inherit released;
      # What `released` has to say for the tree as it is.
      current = {
        version = "${cobblemonOverlay.version}+<counter>";
        app = fingerprint appSrc;
        sprites = fingerprint spriteSrc;
      };
    };
    entry = ''
      # ---- config.json ----
      # The app takes one flat JSON file. Where it listens, where it keeps
      # state and where the sprites are is not the operator's to say; the rest
      # are the settings, under the names the app uses.
      for key in staleAfterSec eventLogSize effectLeaseSec effectTtlSec effectAcceptWindowSec maxOpenEffects; do
        setting_whole "$key" >/dev/null
      done
      config_file="$MAILROOM_PLUGIN_RUNTIME/config.json"
      render "$config_file" \
        --arg host "$MAILROOM_PLUGIN_HOST" --argjson port "$MAILROOM_PLUGIN_PORT" \
        --arg state "$MAILROOM_PLUGIN_STATE" --arg sprites ${cobblemonOverlay.sprites} '
          {port: $port, hostname: $host, stateDir: $state, spriteDir: $sprites}
          + {staleAfterSec, eventLogSize, effectsEnabled, effectLeaseSec, effectTtlSec, effectAcceptWindowSec, maxOpenEffects}
        ' "$PLUGIN_SETTINGS"
      export COBBLEMON_OVERLAY_CONFIG="$config_file"

      # ---- secrets ----
      # The app reads each token from the file a variable names, and treats a
      # named file that is missing or empty as fatal. So a variable is set only
      # when its secret is, and removed otherwise.
      if token_file="$(secret_file token)"; then
        export COBBLEMON_OVERLAY_TOKEN_FILE="$token_file"
      else
        unset COBBLEMON_OVERLAY_TOKEN_FILE
      fi
      if token_file="$(secret_file effects-token)"; then
        export COBBLEMON_OVERLAY_EFFECTS_TOKEN_FILE="$token_file"
      else
        unset COBBLEMON_OVERLAY_EFFECTS_TOKEN_FILE
      fi
      unset token_file

      # ---- the server ----
      # Deno keeps its compiled copy of the sources in the cache directory. It
      # runs without one too (it then compiles at every start).
      export DENO_DIR="$MAILROOM_PLUGIN_CACHE" DENO_NO_UPDATE_CHECK=1
      write_list="$(state_write_list)"
      # --no-remote: nothing is ever fetched (the app has no remote import).
      # --no-prompt: a denied permission is an error, not a question on a
      # terminal that is not there. --no-config: the app's deno.jsonc says
      # "vendor": true, which would send deno looking for a vendor directory
      # beside a read-only store path. --no-lock: nothing to lock.
      exec ${deno}/bin/deno run --no-remote --no-prompt --no-config --no-lock \
        --allow-read "--allow-write=$write_list" --allow-net --allow-env \
        ${appSrc}/src/main.ts
    '';
  }
