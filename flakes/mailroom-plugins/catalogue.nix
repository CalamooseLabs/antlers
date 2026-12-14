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
# The files it reads are files of this flake, as bytes and never as code: its
# flake.lock, and the files a plugin package is built from (see VERSIONS).
#
# The rules a manifest must satisfy (lengths, patterns, ranges) are mailroomd's
# `validate_catalogue`; the `mailroom-plugins-catalogue` check mirrors them, so
# a manifest mailroom would refuse fails `nix flake check` here first.
#
# One source: `default.nix` hands `plugins.<id>` to `mkPlugin`, which writes it
# as the package's share/mailroom-plugin/manifest.json. Each entry carries its
# own `id` (equal to its attribute name) because the installed manifest must
# name the plugin it belongs to.
#
# VERSIONS. mailroom offers "Update" when the catalogue's entry differs from
# the installed manifest, and a build that changed nothing in the manifest but
# its `version` is seen only through that. So a version must change whenever
# what the package builds changes. Every version ends in ".<built>": 6
# characters computed below from the files of this repository the package is
# built from (lib.nix, default.nix, plugins/<id>.nix) and from what flake.lock
# pins for it (nixpkgs, the app's input). In front of it:
#   multichat, chat-cards  "<upstream version>+<first 7 characters of the
#                          revision the input is locked to>". The revision
#                          part is read from flake.lock (`lockedVersion`
#                          below), so it moves by itself with every
#                          `nix flake update multichat` / `chat-cards`. Only
#                          the upstream version is written by hand; the
#                          `mailroom-plugins-catalogue` check says what to
#                          write when the input's package no longer has it.
#   cobblemon-overlay      "<version of flakes/cobblemon-overlay>+<counter>":
#                          raise the counter with any change under
#                          flakes/cobblemon-overlay/app/src or sprites
#                          (directories, which this file does not read). The
#                          same check says so when the sources moved and the
#                          counter did not.
# Nothing else is left to a hand: an edit to an entry point, to the prelude or
# a `nix flake update nixpkgs` moves ".<built>" by itself. What no part of a
# version follows is said at `built` below.
#
# FIRST VIEW AND `advanced`. mailroom's dashboard shows a plugin's settings
# and secrets as one form and folds away the fields marked `advanced`. What
# stays in view is what a first install needs; what only a particular set-up
# needs (pairing tokens between plugins, pricing knobs, the free-form JSON) is
# `advanced = true`.
#
# Texts here are shown in mailroom's dashboard: plain sentences, no markup.
# Geometry is for a 1920x1080 canvas; mailroom scales x, y and scale by its own
# canvas height. Overlay names, sizes and positions are the ones the broadcast
# host used for its statically wired services, so a host that moves to plugins
# keeps its OBS items and their layout.
let
  # This flake's own lock file, read as data: `nodes.<node>.locked.rev` is the
  # revision an input is locked to. Reading the FILE fetches nothing (measured:
  # it evaluates offline, also with inputs that cannot be fetched at all),
  # while the flake's `inputs.<name>.rev` forces that input's download, and
  # with it every "Refresh list" on the stream box.
  lock = builtins.fromJSON (builtins.readFile ../../flake.lock);

  # The node of the lock an input of this flake is locked as.
  rootInput = input: lock.nodes.${lock.root}.inputs.${input};

  # resolve <an entry of a node's `inputs`>: the node it stands for. A string
  # is a node's name. A list is a "follows": a path of input names that starts
  # at the root flake, [] being the root flake itself.
  resolve = ref:
    if builtins.isList ref
    then builtins.foldl' (node: name: resolve lock.nodes.${node}.inputs.${name}) lock.root ref
    else ref;

  # reach <node>: that node and every node its own inputs lead to: all the
  # lock pins for it. The root flake (an input that follows "", as chat-cards'
  # `antlers` does) is left out: it is not pinned, it is this tree.
  reach = node:
    if node == lock.root
    then []
    else [node] ++ builtins.concatMap (ref: reach (resolve ref)) (builtins.attrValues (lock.nodes.${node}.inputs or {}));

  # built <plugin id> { files ? [], inputs ? [] }: the last part of every
  # version: 6 characters that change when what the plugin package is built
  # from changes, although nothing in its manifest did. mailroom shows
  # "Update" for an installed plugin only when its catalogue entry differs
  # from the installed manifest. Without this part a fix to an entry point or
  # to the prelude, or a new deno from a `nix flake update nixpkgs`, would
  # reach no box that has the plugin: no Update button, and "Install" answers
  # that it is installed already.
  #
  # It is a hash over
  #   - the bytes of ./lib.nix (mkPlugin and the prelude), ./default.nix (which
  #     app a plugin is handed) and ./plugins/<id>.nix (the entry point), and
  #     of `files`: more files of this repository the package is built from;
  #   - what flake.lock pins for nixpkgs and for each of `inputs` (the plugin's
  #     app), with everything those lead to.
  # `builtins.hashFile` reads a file of this flake's own tree: it fetches
  # nothing and puts nothing into the store (measured: the file evaluates
  # under `--store dummy://`), so the list stays as cheap to read as before.
  # A change to a comment in one of those files moves the version too. That
  # costs an operator one "Update" that builds the same package again; the
  # other way round costs a fix that never arrives.
  #
  # NOT followed, by this or any other part of a version: the few lines of the
  # root flake.nix that build `pkgs` and hand the three apps to default.nix
  # (flake.nix changes with every package of this repository, so hashing it
  # would offer an update on every box for a new template). A change there
  # that changes a plugin's build has to come with an edit to its
  # plugins/<id>.nix. tests/versions.sh pins everything said here.
  built = id: {
    files ? [],
    inputs ? [],
  }:
    builtins.substring 0 6 (builtins.hashString "sha256" (builtins.concatStringsSep "\n" (
      map (builtins.hashFile "sha256") ([./lib.nix ./default.nix (./plugins + "/${id}.nix")] ++ files)
      ++ map (node: builtins.toJSON (lock.nodes.${node}.locked or {}))
      (builtins.concatMap (input: reach (rootInput input)) (["nixpkgs"] ++ inputs))
    )));

  # lockedVersion <input> <upstream version>: the version of a plugin whose
  # app is a flake input of the plugin's own name,
  # "<upstream version>+<7 characters of its revision>.<built>". An input
  # that is not locked to a revision (a `path:` lock while developing) reads
  # as "+unlocked": the list still evaluates, and the
  # `mailroom-plugins-catalogue` check refuses to pass with it.
  lockedVersion = input: upstream: let
    locked = lock.nodes.${rootInput input}.locked;
  in "${upstream}+${
    if locked ? rev
    then builtins.substring 0 7 locked.rev
    else "unlocked"
  }.${built input {inputs = [input];}}";

  # countedVersion <plugin id> <"<package version>+<counter>"> <files>: the
  # version of a plugin whose app lives in this repository,
  # "<package version>+<counter>.<built>". The counter is raised by hand for
  # what this file does not read (the app's source directories; the
  # `mailroom-plugins-catalogue` check says when). `files` are the single
  # files of the app's package the plugin is built from.
  countedVersion = id: written: files: "${written}.${built id {inherit files;}}";

  # A settings field with every key mailroom knows, so an entry below only
  # states what differs. `default` must fit `type`.
  setting = attrs:
    {
      help = "";
      required = false;
      advanced = false;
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
      advanced = false;
    }
    // attrs;

  # An overlay: an OBS browser source mailroom adds for the plugin. Hidden
  # unless the entry says otherwise (nothing new appears on program by itself).
  #
  # AN OVERLAY'S `name` IS ITS IDENTITY IN OBS. mailroom keeps the operator's
  # position, size and visibility per name. A name changed in a later version
  # is one overlay dropped and another added: the operator's layout for it is
  # deleted on update. Change a label or a path freely, never a name. The
  # `mailroom-plugins-catalogue` check holds every name against
  # tests/released-overlays.json.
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
      version = lockedVersion "multichat" "0.1.0";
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
          advanced = true;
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
          help = "Client id of the Twitch application EventSub runs under: alerts, the follow gate and chat replies. Used together with the Twitch client secret. Set this, the EventSub channel and the broadcaster id together, or leave all three empty to run without alerts: with only some of them set, the plugin refuses to start.";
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
          help = "Numeric id of that channel, as `multichat login` prints it. It names the file the refresh token is kept in.";
          placeholder = "123456789";
        })
        (setting {
          key = "config";
          label = "More settings (JSON)";
          advanced = true;
          type = "json";
          default = {};
          help = "A JSON object merged over the generated settings.json: alerts, giveaway, integrations, channelPoints, youtube.dailyQuota and the rest of multichat's docs/configuration.md. Secrets are not read from here: key and token fields are dropped, use the secrets below. twitch.eventsub is not read from here either: EventSub listens on the one channel the three EventSub settings name. server.host and server.port always come from mailroom.";
          placeholder = "{\"giveaway\": {\"enabled\": true, \"channel\": \"thecompanyinc\"}}";
        })
      ];

      secrets = [
        (secret {
          key = "youtube-api-key";
          label = "YouTube API key";
          help = "YouTube Data API v3 key. Needed for YouTube chat, Super Chats and memberships. Twitch chat works without any secret. A key set with `multichat set-youtube-key` on the box wins over this one.";
        })
        (secret {
          key = "twitch-client-secret";
          label = "Twitch client secret";
          help = "Secret of the Twitch application named by the client id setting. Needed for alerts, the follow gate, chat replies and channel badge art. It belongs to the three EventSub settings: while they are empty and this is saved, the plugin refuses to start.";
        })
        (secret {
          key = "twitch-refresh-token";
          label = "Twitch refresh token (seed)";
          help = "From `multichat login`. Only a seed: Twitch rotates the token and the current one lives in the plugin's data. Save a new one here after a new login and restart. It belongs to the three EventSub settings: while they are empty and this is saved, the plugin refuses to start.";
        })
        (secret {
          key = "control-token";
          label = "Giveaway control token";
          advanced = true;
          help = "Asked of callers that are not this host when they press the giveaway buttons (control access lan or any). Open /giveaway?token=... once on the device.";
        })
        (secret {
          key = "callback-token";
          label = "Pack report token";
          advanced = true;
          help = "Bearer token chat-cards must present when it reports a pack (/api/turn-report). Without it only this host may report. The same value as chat-cards' report-token secret.";
        })
        (secret {
          key = "effects-token";
          label = "Cobblemon overlay effects token";
          advanced = true;
          help = "Bearer token for the cobblemon-overlay effect routes (channel points). The same value as cobblemon-overlay's effects-token secret.";
        })
        (secret {
          key = "chat-cards-token";
          label = "chat-cards access token";
          advanced = true;
          help = "Sent as a bearer token to the integration subscriber named chat-cards when multichat opens a pack. Only for a chat-cards that asks for an access token, which the chat-cards plugin does not: leave it unset beside that plugin. The subscriber itself is configured under integrations.subscribers in the config setting.";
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
      version = lockedVersion "chat-cards" "0.1.0";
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
          advanced = true;
          type = "number";
          default = 3.0;
          min = 0;
          max = 100;
          help = "Most outbound CardSight requests per second. The service allows 4; the default leaves headroom. 0 turns the limit off.";
        })
        (setting {
          key = "pricingPeriod";
          label = "Pricing: lookback";
          advanced = true;
          type = "string";
          default = "1y";
          help = "How far back comparable sales count: 7d, 2w, 3m, 1y, 365d, all. A narrow window leaves more of a pack unpriced; a wide one lags a price that moved.";
          placeholder = "1y";
        })
        (setting {
          key = "pricingListingType";
          label = "Pricing: listings";
          advanced = true;
          type = "select";
          default = "auction";
          options = ["auction" "fixed" "both"];
          help = "auction: completed sales, prices somebody paid. fixed: Buy It Now asking prices, which run high. both: the two together.";
        })
        (setting {
          key = "pricingLimit";
          label = "Pricing: sale records per card";
          advanced = true;
          type = "number";
          default = 50;
          min = 1;
          max = 1000;
          help = "Most sale records pulled per card. A whole number.";
        })
        (setting {
          key = "pricingStatistic";
          label = "Pricing: statistic";
          advanced = true;
          type = "select";
          default = "median";
          options = ["median" "mean" "latest"];
          help = "How the records become one price. The median ignores bulk lots and one-off outliers.";
        })
        (setting {
          key = "pricingFallbacks";
          label = "Pricing: estimate without sales";
          advanced = true;
          type = "boolean";
          default = true;
          help = "With no completed sales for a card, estimate from older sales, asking prices or active listings; the overlay marks such a value with ~. Off shows a dash instead.";
        })
        (setting {
          key = "bulkValue";
          label = "Bulk value";
          advanced = true;
          type = "number";
          default = 0.1;
          min = 0;
          max = 1000;
          help = "The value of a card with no pricing evidence anywhere, in dollars. 0 shows $0.00.";
        })
        (setting {
          key = "keepUnmatched";
          label = "Keep unidentified scans";
          advanced = true;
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
          help = "The same value as multichat's callback-token secret (its pack report token): the bearer token multichat asks for on /api/turn-report. Only needed when multichat asks for one; on the same host it accepts reports over loopback without.";
        })
        # chat-cards' own shared access token (--token-file) is NOT offered.
        # With it every page but /healthz answers 401. The overlay URL
        # mailroom hands to OBS cannot carry a token, so the full-frame `cards`
        # source would show that refusal on program while the plugin reads
        # "running", and multichat's giveaway draws would open no pack. The
        # contract check starts every plugin with every secret set and expects
        # each overlay to answer 200 without a token, which a secret of that
        # kind fails.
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
      # package.nix: the plugin serves its `sprites` derivation (the trimmed
      # icons) and carries its `version`.
      version = countedVersion "cobblemon-overlay" "1.0.0+1" [../cobblemon-overlay/package.nix];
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
