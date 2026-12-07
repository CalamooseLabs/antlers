# The multichat plugin: Twitch + YouTube chat, alerts and the giveaway reel
# (github:The-Company-Inc-Nerds/multichat, the flake input `multichat`).
#
# It does NOT run multichat's own `bin/multichat`. That wrapper bakes
# `--allow-write=/var/lib/multichat,/var/lib/private/multichat` and an
# `--allow-net` list into its flags, and a plugin's state directory is
# wherever mailroom puts it, while subscriber and overlay hosts are settings an
# operator changes at run time. So the entry point runs deno on the SAME
# sources (`share/multichat/main.ts` of the upstream package) with its own
# flags: `--allow-write` for the state directory it was handed, and an open
# `--allow-net` (the unit's sandbox is the boundary, not deno's host list).
#
# What multichat's NixOS module does in its unit's start script, this entry
# point does from the plugin contract: the settings file is rendered here,
# secrets become environment variables (the app reads them nowhere else), and
# the Twitch refresh-token seed is installed into the state directory.
{
  mkPlugin,
  manifest,
  multichatSrc,
  deno,
  gnused,
  runCommand,
}: let
  # The environment variables multichat may read: the value of `--allow-env=`
  # of its own wrapper, taken from the built package instead of copied here.
  # Deno THROWS when the app reads a name that is not listed, so a list kept
  # by hand would break the plugin the day multichat learns a new variable;
  # this one moves with the input. The build fails, saying where to look, if
  # the wrapper ever stops carrying the list in this form.
  allowEnv = runCommand "mailroom-plugin-multichat-allow-env" {} ''
    wrapper=${multichatSrc}/bin/multichat
    list="$(grep -o -- '--allow-env=[^ ]*' "$wrapper" | head -n 1)"
    list="''${list#--allow-env=}"
    for name in PORT HOST STATE_DIRECTORY YOUTUBE_API_KEY TWITCH_CLIENT_SECRET; do
      case ",$list," in
        *",$name,"*) ;;
        *)
          echo "multichat's wrapper ($wrapper) no longer carries the --allow-env list the plugin reads from it" >&2
          echo "(looked for $name in \"$list\"): see flakes/mailroom-plugins/plugins/multichat.nix" >&2
          exit 1
          ;;
      esac
    done
    printf '%s' "$list" > $out
  '';
in
  mkPlugin {
    id = "multichat";
    inherit manifest;
    runtimeInputs = [gnused];
    passthru = {inherit allowEnv;};
    entry = ''
      # multichat lets these override its settings file. The settings are the
      # operator's word here, so a value left in the caller's environment must
      # not win over them. (STATE_DIRECTORY, set by the prelude, already
      # outranks the two state-directory fallbacks.)
      unset MULTICHAT_CONTROL_ACCESS TWITCH_CLIENT_ID MULTICHAT_STATE_DIR XDG_STATE_HOME
      # The two families multichat reads by prefix (one seed per broadcaster
      # id, one token per subscriber name): whatever was inherited goes, the
      # ones this plugin has secrets for are set again below.
      for inherited in "''${!MULTICHAT_TWITCH_SEED_@}" "''${!MULTICHAT_INTEGRATION_TOKEN_@}"; do
        unset "$inherited"
      done

      # ---- EventSub: all of it, or none of it ----
      # Alerts, the follow gate and chat replies need the three form fields
      # together, and the two Twitch secrets belong to them. A part of that
      # set would start a multichat that answers its health URL and shows no
      # alert, with nothing in the dashboard to say why. So a part is refused
      # here, with the one line that names what is missing. (All three fields
      # without the secrets is NOT refused: a plugin starts with no secret
      # set, and multichat then says in its log that it skips EventSub.)
      #
      # "Set" is the same for the check and for settings.json below: the
      # value with the white space around it removed is not empty.
      client="$(setting '.twitchClientId | gsub("^\\s+|\\s+$"; "")')"
      login="$(setting '.twitchLogin | gsub("^\\s+|\\s+$"; "")')"
      broadcaster="$(setting '.twitchBroadcasterId | gsub("^\\s+|\\s+$"; "")')"
      missing=()
      [ -n "$client" ] || missing+=(twitchClientId)
      [ -n "$login" ] || missing+=(twitchLogin)
      [ -n "$broadcaster" ] || missing+=(twitchBroadcasterId)
      case "''${#missing[@]}" in
        0)
          # The id names files in the state directory (the refresh token, and
          # what the app keeps per channel) and an environment variable.
          if ! [[ "$broadcaster" =~ ^[A-Za-z0-9_-]{1,64}$ ]]; then
            die "twitchBroadcasterId is not a Twitch user id (1 to 64 letters, digits, - and _: the number that multichat login prints)"
          fi
          ;;
        3)
          saved=()
          for key in twitch-client-secret twitch-refresh-token; do
            if secret_file "$key" >/dev/null; then
              saved+=("$key")
            fi
          done
          case "''${#saved[@]}" in
            0) ;;
            1) die "the secret ''${saved[0]} is saved but twitchClientId, twitchLogin and twitchBroadcasterId are empty: set all three (EventSub needs them), or remove the secret to run without alerts" ;;
            *) die "the secrets ''${saved[0]} and ''${saved[1]} are saved but twitchClientId, twitchLogin and twitchBroadcasterId are empty: set all three (EventSub needs them), or remove the secrets to run without alerts" ;;
          esac
          ;;
        1) die "EventSub is half configured: ''${missing[0]} is not set (set twitchClientId, twitchLogin and twitchBroadcasterId together, or clear all three to run without alerts)" ;;
        *) die "EventSub is half configured: ''${missing[0]} and ''${missing[1]} are not set (set twitchClientId, twitchLogin and twitchBroadcasterId together, or clear all three to run without alerts)" ;;
      esac

      # ---- settings.json ----
      # Generated from the form fields, then the free-form `config` object is
      # merged over it (jq's `*`: objects merge key by key, anything else is
      # replaced, so a `twitch.channels` list in `config` replaces the one of
      # the form).
      #
      # Before the merge every secret-bearing key is taken OUT of `config`: the
      # dashboard shows settings to everybody who may open it, and multichat
      # would otherwise take a token from there. Secrets have their own files.
      #
      # `twitch.eventsub` is taken out as a whole: EventSub listens on the ONE
      # channel the three form fields name, under the client id they name. A
      # block from `config` would replace that channel (a list is replaced, not
      # merged) or the client id, and nothing here could make it work: the
      # refresh token of a channel in `config` is dropped with the other
      # secrets, the one `twitch-refresh-token` secret is the seed of the
      # form's channel, and the client secret belongs to the form's client id.
      # The result would be a plugin that reads "running" and shows no alert,
      # which is what the check above refuses in its other forms. That a block
      # was left out is said in the log, once per start, after the last thing
      # that can still refuse (a refusal is one line).
      #
      # After the merge host and port are forced back: where the plugin listens
      # is mailroom's decision (PORT and HOST below override the file as well).
      # The form's EventSub block is put in at the same point, so it is what
      # settings.json holds whatever `config` carried under `twitch`.
      settings_file="$MAILROOM_PLUGIN_RUNTIME/settings.json"
      render "$settings_file" --arg host "$MAILROOM_PLUGIN_HOST" --argjson port "$MAILROOM_PLUGIN_PORT" \
        --arg client "$client" --arg login "$login" --arg broadcaster "$broadcaster" '
        def at(k; f): if type == "object" and has(k) then .[k] |= f else . end;
        def drop(k): if type == "object" then del(.[k]) else . end;
        def each(f): if type == "array" then map(f) else . end;
        def text: if type == "string" then gsub("^\\s+|\\s+$"; "") else "" end;
        def texts: if type == "array" then map(text | select(. != "")) else [] end;

        . as $s
        | (if ($s.config | type) == "object" then $s.config
           else error("mailroom-plugin: setting config must be a JSON object") end
           | at("server"; drop("controlToken"))
           | at("twitch"; drop("eventsub"))
           | at("youtube"; drop("apiKey"))
           | at("integrations"; drop("callbackToken") | at("subscribers"; each(drop("token"))))
           | at("channelPoints"; drop("overlayToken"))) as $config
        | {
            server: {host: $host, port: $port, controlAccess: $s.controlAccess},
            twitch: {channels: ($s.twitchChannels | texts)},
            youtube: {
              channels: ($s.youtubeChannels | texts | map(if startswith("@") then {handle: .} else {channelId: .} end))
            }
          }
        | . * $config
        | .server = ((.server | if type == "object" then . else {} end) + {host: $host, port: $port})
        | if $client != ""
          then .twitch = ((.twitch | if type == "object" then . else {} end)
                          + {eventsub: {clientId: $client, channels: [{login: $login, broadcasterId: $broadcaster}]}})
          else . end
      ' "$PLUGIN_SETTINGS"
      # (`config` is an object here: the filter above refused anything else.)
      if [ "$(setting '.config.twitch | type == "object" and has("eventsub")')" = true ]; then
        if [ -n "$client" ]; then
          log "config: the twitch.eventsub block is not used. EventSub listens on the one channel the settings twitchClientId, twitchLogin and twitchBroadcasterId name"
        else
          log "config: the twitch.eventsub block is not used. EventSub is switched on by the settings twitchClientId, twitchLogin and twitchBroadcasterId, which are empty: there will be no alerts"
        fi
      fi

      # ---- secrets ----
      # multichat reads its secrets from the environment only. Each variable is
      # set only when its secret is: an empty value would override the settings
      # file with "".
      export_secret YOUTUBE_API_KEY youtube-api-key
      export_secret TWITCH_CLIENT_SECRET twitch-client-secret
      export_secret MULTICHAT_CONTROL_TOKEN control-token
      export_secret MULTICHAT_CALLBACK_TOKEN callback-token
      export_secret MULTICHAT_EFFECTS_TOKEN effects-token
      # The outbound token of the integration subscriber named "chat-cards":
      # multichat derives the variable from the subscriber's name (see
      # subscriberTokenEnvVar in its src/integrations.ts).
      export_secret MULTICHAT_INTEGRATION_TOKEN_CHAT_CARDS chat-cards-token

      # ---- the Twitch refresh-token seed ----
      # The same steps as the start script of multichat's NixOS module, for the
      # one channel the settings name. The app persists the refresh token
      # Twitch rotates to and prefers it, so the seed is installed only when
      # there is no usable state file (missing, or left empty by a power cut)
      # or when the seed itself was replaced since it was last seen: then a new
      # `multichat login` plus saving the secret is all a re-login takes.
      # "Seen" is the seed's hash, kept beside the token: a first start that
      # finds a token but no hash only records it and never overwrites a
      # working rotated token. The hash is of the token with white space
      # removed, so the same token saved again with a trailing newline is not
      # a replacement. Both files are written through a rename: a power cut
      # cannot leave half a token.
      #
      # The broadcaster id names the token's file. With the secret set it is
      # set and is an id: the EventSub check above refused everything else
      # (the test for it here is the same guarantee, kept next to its use).
      if [ -n "$broadcaster" ] && seed="$(secret_file twitch-refresh-token)"; then
        token_state="$MAILROOM_PLUGIN_STATE/twitch-refresh-$broadcaster"
        token="$(tr -d '[:space:]' <"$seed" 2>/dev/null || true)"
        if [ -n "$token" ]; then
          want="$(printf '%s' "$token" | sha256sum | cut -d' ' -f1)"
          seen="$(cat "$token_state.seed" 2>/dev/null || true)"
          if [ ! -s "$token_state" ] || { [ -n "$seen" ] && [ "$seen" != "$want" ]; }; then
            install -m600 "$seed" "$token_state.new" && mv -f "$token_state.new" "$token_state"
          fi
          if [ "$seen" != "$want" ]; then
            printf '%s\n' "$want" >"$token_state.seed.new" && mv -f "$token_state.seed.new" "$token_state.seed"
          fi
          # Also handed to the app: its fallback when the state file turns
          # out unreadable, or Twitch rejects the persisted token. The name
          # mirrors twitchSeedEnvVar in multichat's src/twitchauth.ts: every
          # run of other characters in the id becomes one "_".
          export "MULTICHAT_TWITCH_SEED_$(printf '%s' "$broadcaster" | sed -E 's/[^A-Za-z0-9]+/_/g')=$token"
        fi
        unset token want seen
      fi

      # ---- the server ----
      export PORT="$MAILROOM_PLUGIN_PORT" HOST="$MAILROOM_PLUGIN_HOST"
      # Deno keeps its compiled copy of the sources in the cache directory. It
      # runs without one too (it then compiles at every start).
      export DENO_DIR="$MAILROOM_PLUGIN_CACHE" DENO_NO_UPDATE_CHECK=1
      write_list="$(state_write_list)"
      allow_env="$(<${allowEnv})"
      # --no-remote: nothing is ever fetched (the app has no remote import).
      # --no-prompt: a denied permission is an error, not a question on a
      # terminal that is not there. --no-config, --no-lock: the store copy is
      # read-only and its deno.json only holds development tasks.
      exec ${deno}/bin/deno run --no-remote --no-prompt --no-config --no-lock \
        --allow-net --allow-read "--allow-write=$write_list" "--allow-env=$allow_env" \
        ${multichatSrc}/share/multichat/main.ts "$settings_file"
    '';
  }
