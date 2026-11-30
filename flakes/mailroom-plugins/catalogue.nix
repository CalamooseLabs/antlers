# The mailroom plugin catalogue: what mailroom's dashboard lists under
# "Plugins → Available", and the manifest every plugin package carries.
#
# PURE DATA. This file takes no arguments and imports nothing: no pkgs, no
# nixpkgs `lib`, no flake input. The root flake exposes it unchanged as the
# top-level output `mailroomPlugins`, and mailroom reads it on the stream box
# with `nix eval --json '<antlers>#.mailroomPlugins'`. As long as this file
# stays pure, that evaluation fetches NOTHING but antlers itself (inputs are
# fetched lazily, and nothing here forces one), so "Refresh list" costs a
# second and works without nixpkgs in the store. The moment this file reaches
# for `pkgs` or `lib`, every refresh downloads nixpkgs. The
# `mailroom-plugins-pure` check evaluates this file ALONE to keep it that way;
# the few helpers below are therefore plain functions over attribute sets.
#
# The rules a manifest must satisfy (lengths, patterns, ranges) are mailroomd's
# `validate_catalogue`; the `mailroom-plugins-catalogue` check mirrors them, so
# a manifest mailroom would refuse fails `nix flake check` here first. The
# same check compares every `version` with what the package is built from and
# says what to write when they differ.
#
# One source: `default.nix` hands `plugins.<id>` to `mkPlugin`, which writes it
# as the package's share/mailroom-plugin/manifest.json. Each entry carries its
# own `id` (equal to its attribute name) because the installed manifest must
# name the plugin it belongs to.
#
# VERSIONS. mailroom offers "Update" when the catalogue's `version` differs
# from the installed one, so a version must change whenever what the package
# builds changes:
#   multichat, chat-cards  "<upstream version>+<first 7 characters of the
#                          locked input's revision>": changes with every
#                          `nix flake update multichat` / `chat-cards`.
#   cobblemon-overlay      "<version of flakes/cobblemon-overlay>+<counter>":
#                          raise the counter with any change under
#                          flakes/cobblemon-overlay/app/src or sprites, or to
#                          plugins/cobblemon-overlay.nix.
#
# Texts here are shown in mailroom's dashboard: plain sentences, no markup.
# Geometry is for a 1920x1080 canvas; mailroom scales x, y and scale by its own
# canvas height. Overlay names, sizes and positions are the ones the broadcast
# host used for its statically wired services, so a host that moves to plugins
# keeps its OBS items and their layout.
let
  # A settings field with every key mailroom knows, so an entry below only
  # states what differs. `default` must fit `type`.
  setting = attrs:
    {
      help = "";
      required = false;
      placeholder = "";
      options = null;
      min = null;
      max = null;
    }
    // attrs;

  # A secret. None is `required`: mailroom refuses to START a plugin while a
  # required secret is missing, and each of these apps is useful without.
  secret = attrs:
    {
      help = "";
      required = false;
    }
    // attrs;

  # An overlay: an OBS browser source mailroom adds for the plugin. Hidden
  # unless the entry says otherwise (nothing new appears on program by itself).
  overlay = attrs:
    {
      x = 0;
      y = 0;
      scale = 1.0;
      visible = false;
    }
    // attrs;

  # The scenes with a game or a camera on screen, and every scene a viewer can
  # see before, during and between segments.
  showScenes = ["live" "low"];
  onAirScenes = ["live" "low" "offline" "brb" "starting"];
in {
  schema = 1;

  plugins = {
    multichat = {
      id = "multichat";
      name = "Multichat";
      summary = "Twitch and YouTube chat in one column, alert pop-ups and the giveaway reel.";
      description = "Combines Twitch IRC chat and YouTube Live Chat into one viewer and serves three OBS pages: the chat column, the alert pop-ups (follows, cheers, subs, raids, Super Chats) and the giveaway case reel. Twitch chat needs no account. YouTube chat needs a YouTube Data API key. Alerts, the follow gate and chat replies need a Twitch application (client id and secret) and a refresh token from `multichat login`. Giveaways, channel points, alert themes and integrations are configured in the free-form `config` setting. mailroom's go-live webhook wakes YouTube live detection.";
      version = "0.1.0+17296ea";
      homepage = "https://github.com/The-Company-Inc-Nerds/multichat";
      attr = "mailroom-plugin-multichat";
      api = 1;
      port = 8081;
      lan = false;
      lanReason = "the /giveaway control page and the chat viewer on other devices";
      health.path = "/api/status";

      settings = [
        (setting {
          key = "twitchChannels";
          label = "Twitch channels";
          type = "list";
          default = [];
          help = "Twitch channels to read chat from, by login name. Case and a leading # do not matter.";
          placeholder = "thecompanyinc";
        })
        (setting {
          key = "youtubeChannels";
          label = "YouTube channels";
          type = "list";
          default = [];
          help = "YouTube channel ids (UC...) or @handles. An entry that starts with @ is a handle, anything else a channel id. Needs the YouTube API key secret.";
          placeholder = "@thecompanyinc";
        })
        (setting {
          key = "controlAccess";
          label = "Who may press the giveaway buttons";
          type = "select";
          default = "loopback";
          options = ["loopback" "lan" "any"];
          help = "loopback: this host only. lan: also private addresses, for a control page on a phone or laptop (needs the port opened to the LAN). any: no address check. With lan or any, set the control token secret.";
        })
        (setting {
          key = "twitchClientId";
          label = "Twitch client id";
          type = "string";
          default = "";
          help = "Client id of the Twitch application EventSub runs under: alerts, the follow gate and chat replies. Used together with the Twitch client secret. EventSub is off until this, the login and the broadcaster id are all set.";
        })
        (setting {
          key = "twitchLogin";
          label = "Twitch EventSub channel";
          type = "string";
          default = "";
          help = "Login name of the channel EventSub listens on (the channel that ran `multichat login`).";
          placeholder = "thecompanyinc";
        })
        (setting {
          key = "twitchBroadcasterId";
          label = "Twitch broadcaster id";
          type = "string";
          default = "";
          help = "Numeric id of that channel, as `multichat login` prints it. It names the stored refresh token, so the refresh token secret is ignored while this is empty.";
          placeholder = "123456789";
        })
        (setting {
          key = "config";
          label = "More settings (JSON)";
          type = "json";
          default = {};
          help = "A JSON object merged over the generated settings.json: alerts, giveaway, integrations, channelPoints, youtube.dailyQuota and the rest of multichat's docs/configuration.md. Secrets are not read from here: key and token fields are dropped, use the secrets below. server.host and server.port always come from mailroom.";
          placeholder = "{\"giveaway\": {\"enabled\": true, \"channel\": \"thecompanyinc\"}}";
        })
      ];

      secrets = [
        (secret {
          key = "youtube-api-key";
          label = "YouTube API key";
          help = "YouTube Data API v3 key. Needed for YouTube chat, Super Chats and memberships. Twitch chat works without any secret.";
        })
        (secret {
          key = "twitch-client-secret";
          label = "Twitch client secret";
          help = "Secret of the Twitch application named by the client id setting. Needed for alerts, the follow gate, chat replies and channel badge art.";
        })
        (secret {
          key = "twitch-refresh-token";
          label = "Twitch refresh token (seed)";
          help = "From `multichat login`. Only a seed: Twitch rotates the token and the current one lives in the plugin's data. Save a new one here after a new login and restart. Needs the broadcaster id setting.";
        })
        (secret {
          key = "control-token";
          label = "Giveaway control token";
          help = "Asked of callers that are not this host when they press the giveaway buttons (control access lan or any). Open /giveaway?token=... once on the device.";
        })
        (secret {
          key = "callback-token";
          label = "Pack report token";
          help = "Bearer token chat-cards must present when it reports a pack (/api/turn-report). Without it only this host may report. The same value as chat-cards' report token.";
        })
        (secret {
          key = "effects-token";
          label = "Cobblemon overlay effects token";
          help = "Bearer token for the cobblemon-overlay effect routes (channel points). The same value as cobblemon-overlay's effects token.";
        })
        (secret {
          key = "chat-cards-token";
          label = "chat-cards access token";
          help = "Sent to the integration subscriber named chat-cards when multichat opens a pack. The same value as chat-cards' access token. The subscriber itself is configured under integrations.subscribers in the config setting.";
        })
      ];

      overlays = [
        (overlay {
          name = "chat";
          label = "Chat column";
          path = "/overlay?direction=down";
          width = 350;
          height = 475;
          x = 0;
          y = 223;
          scenes = onAirScenes;
          visible = true;
        })
        (overlay {
          name = "alerts";
          label = "Alert pop-ups";
          path = "/alerts";
          width = 1000;
          height = 800;
          x = 1420;
          y = 0;
          scale = 0.5;
          scenes = onAirScenes;
          visible = true;
        })
        (overlay {
          name = "giveaway";
          label = "Giveaway reel";
          path = "/giveaway?overlay";
          width = 1920;
          height = 1080;
          scenes = showScenes;
        })
      ];

      webhooks = [
        {
          path = "/api/live";
          events = ["stream.started" "stream.stopped" "stream.state"];
        }
      ];

      pages = [
        {
          label = "Chat";
          path = "/";
        }
        {
          label = "Giveaway control";
          path = "/giveaway";
        }
      ];
    };

    chat-cards = {
      id = "chat-cards";
      name = "Chat Cards";
      summary = "Scan trading cards from a phone, price them and show the pack on stream.";
      description = "The producer opens the scanner page on a phone, photographs each card of a pack, and the cards appear on the stream overlay with their market value and a running total. Cards are identified by CardSight AI (a billed call per scan) and priced from PriceCharting when its token is set, otherwise from CardSight's completed sales. With the report URL set, every pack is reported to multichat for the giveaway ledger. Mock mode serves canned cards and prices for rehearsals: no key, nothing billed.";
      version = "0.1.0+0fc8e39";
      homepage = "https://github.com/The-Company-Inc-Nerds/chat-cards";
      attr = "mailroom-plugin-chat-cards";
      api = 1;
      port = 8787;
      lan = true;
      lanReason = "the producer's phone opens /scan";
      health.path = "/healthz";

      settings = [
        (setting {
          key = "mock";
          label = "Mock mode";
          type = "boolean";
          default = false;
          help = "Canned identification and pricing instead of the API: no key needed, nothing billed, prices are not real. For rehearsing the overlay. Without mock mode the plugin does not start until the CardSight API key is set.";
        })
        (setting {
          key = "segment";
          label = "Card segment";
          type = "string";
          default = "pokemon";
          help = "The card segment identification is pinned to, by name, short name or UUID. Pinning is more accurate than detection. `auto` or empty lets the API detect it, for a mixed box.";
          placeholder = "pokemon";
        })
        (setting {
          key = "packSize";
          label = "Cards per pack";
          type = "number";
          default = 5;
          min = 1;
          max = 50;
          help = "The pack size the scanner offers by default. A whole number.";
        })
        (setting {
          key = "reportUrl";
          label = "Report URL";
          type = "string";
          default = "http://127.0.0.1:8081/api/turn-report";
          help = "multichat's /api/turn-report. Every pack is posted there as its cards are scanned and priced, for the giveaway ledger. A multichat that is down never holds up a reveal. Empty turns reporting off.";
        })
        (setting {
          key = "rateLimit";
          label = "API requests per second";
          type = "number";
          default = 3.0;
          min = 0;
          max = 100;
          help = "Most outbound CardSight requests per second. The service allows 4; the default leaves headroom. 0 turns the limit off.";
        })
        (setting {
          key = "pricingPeriod";
          label = "Pricing: lookback";
          type = "string";
          default = "1y";
          help = "How far back comparable sales count: 7d, 2w, 3m, 1y, 365d, all. A narrow window leaves more of a pack unpriced; a wide one lags a price that moved.";
          placeholder = "1y";
        })
        (setting {
          key = "pricingListingType";
          label = "Pricing: listings";
          type = "select";
          default = "auction";
          options = ["auction" "fixed" "both"];
          help = "auction: completed sales, prices somebody paid. fixed: Buy It Now asking prices, which run high. both: the two together.";
        })
        (setting {
          key = "pricingLimit";
          label = "Pricing: sale records per card";
          type = "number";
          default = 50;
          min = 1;
          max = 1000;
          help = "Most sale records pulled per card. A whole number.";
        })
        (setting {
          key = "pricingStatistic";
          label = "Pricing: statistic";
          type = "select";
          default = "median";
          options = ["median" "mean" "latest"];
          help = "How the records become one price. The median ignores bulk lots and one-off outliers.";
        })
        (setting {
          key = "pricingFallbacks";
          label = "Pricing: estimate without sales";
          type = "boolean";
          default = true;
          help = "With no completed sales for a card, estimate from older sales, asking prices or active listings; the overlay marks such a value with ~. Off shows a dash instead.";
        })
        (setting {
          key = "bulkValue";
          label = "Bulk value";
          type = "number";
          default = 0.1;
          min = 0;
          max = 1000;
          help = "The value of a card with no pricing evidence anywhere, in dollars. 0 shows $0.00.";
        })
        (setting {
          key = "keepUnmatched";
          label = "Keep unidentified scans";
          type = "boolean";
          default = false;
          help = "Keep scans the API could not identify, to correct them by hand in the scanner. Off removes them so the card can be scanned again.";
        })
      ];

      secrets = [
        (secret {
          key = "api-key";
          label = "CardSight AI API key";
          help = "Identifies the scanned cards; every scan is a billed call. Needed unless mock mode is on: without either, the plugin refuses to start.";
        })
        (secret {
          key = "pricecharting-token";
          label = "PriceCharting API token";
          help = "40 characters, from PriceCharting's Subscription page. With it PriceCharting is the first price source and CardSight the fallback. Without it CardSight prices alone are used, and CardSight has no sales for Japanese prints.";
        })
        (secret {
          key = "report-token";
          label = "multichat report token";
          help = "Bearer token multichat asks for on /api/turn-report (its pack report token). Only needed when multichat asks for one; on the same host it accepts reports over loopback without.";
        })
        (secret {
          key = "token";
          label = "Access token";
          help = "When set, the scanner, the overlay and the API all ask for it: open /scan?token=... once on the phone. The overlay mailroom adds carries no token and stays blank, and multichat needs the same value as its chat-cards access token. Leave unset on a LAN you trust.";
        })
      ];

      overlays = [
        (overlay {
          name = "cards";
          label = "Pack reveal";
          path = "/overlay";
          width = 1920;
          height = 1080;
          scenes = showScenes;
        })
      ];

      webhooks = [];

      pages = [
        {
          label = "Scanner";
          path = "/scan";
        }
      ];
    };

    cobblemon-overlay = {
      id = "cobblemon-overlay";
      name = "Cobblemon Overlay";
      summary = "Live party, badges, toasts and the graveyard for The Cobblemon Initiative.";
      description = "Takes the game state the Cobblemon Initiative mod pushes from the game PC (POST /ingest), keeps the hardcore attempt count and the memorial of fallen Pokemon across save resets, and serves transparent OBS pages that follow the game live: toasts for captures, losses, badges and whiteouts, the badge count with the level cap, and the graveyard scene, with box sprites served from the package. It also holds the queue of channel-point effects between multichat (this host only) and the mod. Without the ingest token anybody who reaches the port can push state, so set it or keep the port closed to all but the game PC.";
      version = "1.0.0+1";
      homepage = "https://github.com/CalamooseLabs/antlers/tree/master/flakes/cobblemon-overlay";
      attr = "mailroom-plugin-cobblemon-overlay";
      api = 1;
      port = 8082;
      lan = true;
      lanReason = "the game PC pushes to /ingest";
      health.path = "/healthz";

      settings = [
        (setting {
          key = "staleAfterSec";
          label = "Stale after (seconds)";
          type = "number";
          default = 15;
          min = 1;
          max = 86400;
          help = "Seconds without a push from the game before the overlays fade to stale. Measured on this host's clock. A whole number.";
        })
        (setting {
          key = "eventLogSize";
          label = "Event history size";
          type = "number";
          default = 500;
          min = 0;
          max = 10000;
          help = "How many recent game events the status page keeps in memory. A whole number.";
        })
        (setting {
          key = "effectsEnabled";
          label = "Channel-point effects";
          type = "boolean";
          default = true;
          help = "Accept channel-point effects from multichat and hand them to the mod. Off answers multichat with 503, which refunds the redemption.";
        })
        (setting {
          key = "effectLeaseSec";
          label = "Effect lease (seconds)";
          type = "number";
          default = 30;
          min = 1;
          max = 3600;
          help = "How long an effect the mod claimed may stay unanswered before it is handed out again. A whole number.";
        })
        (setting {
          key = "effectTtlSec";
          label = "Effect time to live (seconds)";
          type = "number";
          default = 600;
          min = 30;
          max = 3600;
          help = "How long an effect may wait when multichat names no deadline. An effect still open after it expires and is refunded. A whole number.";
        })
        (setting {
          key = "effectAcceptWindowSec";
          label = "Game online window (seconds)";
          type = "number";
          default = 45;
          min = 1;
          max = 3600;
          help = "New effects are refused as game offline unless the mod asked for work within this many seconds. A whole number.";
        })
        (setting {
          key = "maxOpenEffects";
          label = "Most open effects";
          type = "number";
          default = 100;
          min = 1;
          max = 10000;
          help = "More unresolved effects than this and new ones are refused as queue full. A whole number.";
        })
      ];

      secrets = [
        (secret {
          key = "token";
          label = "Ingest token";
          help = "The mod must present it (Authorization: Bearer) to push state, reset the attempt counter and claim effects. Without it those routes are open to everybody who reaches the port.";
        })
        (secret {
          key = "effects-token";
          label = "Effects token";
          help = "Bearer token multichat must present on the effect routes. Those accept this host only either way. The same value as multichat's cobblemon overlay effects token.";
        })
      ];

      overlays = [
        (overlay {
          name = "cobblemon-toasts";
          label = "Cobblemon toasts";
          path = "/overlay/toasts";
          width = 800;
          height = 600;
          x = 558;
          y = 0;
          scale = 1.44;
          scenes = showScenes;
        })
        (overlay {
          name = "cobblemon-badges";
          label = "Cobblemon badges";
          path = "/overlay/badges";
          width = 250;
          height = 100;
          x = 1570;
          y = 820;
          scale = 1.4;
          scenes = showScenes;
        })
        (overlay {
          name = "cobblemon-graveyard";
          label = "Cobblemon graveyard";
          path = "/overlay/graveyard?tooltips=1";
          width = 1000;
          height = 220;
          x = 360;
          y = 736;
          scale = 1.56;
          scenes = showScenes;
        })
      ];

      webhooks = [];

      pages = [
        {
          label = "Status";
          path = "/status";
        }
      ];
    };
  };
}
