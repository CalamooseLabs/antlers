# mailroom plugins

Mini servers that run beside [mailroom](https://github.com/CalamooseLabs/mailroom) on the
stream box: multichat, chat-cards, cobblemon-overlay. From mailroom's dashboard an operator
sees the list, installs one, gives it its settings and secrets, starts, stops, updates and
removes it. None of that needs a `nixos-rebuild`.

This directory is the antlers half of that: **the list** (the catalogue) and **one package
per plugin**. mailroom reads the list from this flake, builds the package on the box when a
plugin is installed, and runs it in a sandboxed systemd unit under a user of its own.

(mailroom also has *OBS plugins*, `services.mailroom.obs.plugins`. Those are something else.)

| File | What it is |
| --- | --- |
| `catalogue.nix` | The list, as pure data: `{ schema = 1; plugins.<id> = <manifest>; }`. The flake output `mailroomPlugins`. |
| `lib.nix` | `mkPlugin`: manifest + an entry-point body → a plugin package. Holds the prelude every entry point shares. |
| `plugins/<id>.nix` | One plugin: how its app is started from the contract. |
| `default.nix` | Ties them together: `{ catalogue; packages; byId; mkPlugin; }` for the root flake. |
| `tests/contract.sh` | Drives a built plugin through the contract on loopback. |
| `tests/<id>.sh` | What only that plugin does (sources `contract.sh`). |
| `tests/prelude.nix`, `tests/prelude.sh` | The prelude where the three plugins cannot show it: bodies that end without a server, and bodies that set a trap. |
| `tests/catalogue.jq` | The rules a manifest must satisfy, mirroring mailroom's validator. |
| `tests/numbers.nix` | The two of those rules that are about how a number is written, which jq cannot see. |
| `tests/versions.sh` | Changes each thing a plugin package is built from and expects its version to move. |
| `tests/released-overlays.json` | The overlay names each plugin has carried so far. A name that disappears fails the catalogue check. |
| `tests/fixtures/` | Inputs of the tests, among them `<id>-contract-settings.json`: settings the generic contract run lays over a plugin's defaults. |

| Plugin | Package | Port | What it adds |
| --- | --- | --- | --- |
| `multichat` | `mailroom-plugin-multichat` | 8081 | overlays `chat`, `alerts`, `giveaway`; takes mailroom's go-live webhook |
| `chat-cards` | `mailroom-plugin-chat-cards` | 8787 | overlay `cards`; the scanner page for a phone |
| `cobblemon-overlay` | `mailroom-plugin-cobblemon-overlay` | 8082 | overlays `cobblemon-toasts`, `cobblemon-badges`, `cobblemon-graveyard` |

## The plugin contract (API 1)

A plugin package is a store path with two files.

**`bin/mailroom-plugin`** is the entry point. It takes no arguments, runs in the foreground,
logs to stdout and stderr, and ends on SIGTERM. mailroom starts it with:

| Variable | Meaning |
| --- | --- |
| `MAILROOM_PLUGIN_API` | `1` |
| `MAILROOM_PLUGIN_ID` | the plugin's id |
| `MAILROOM_PLUGIN_HOST` | the address to listen on: `127.0.0.1`, or `0.0.0.0` when the operator opened it to the LAN |
| `MAILROOM_PLUGIN_PORT` | the port to listen on |
| `MAILROOM_PLUGIN_SETTINGS` | a JSON file: the settings as the operator saved them, every key of the manifest present |
| `MAILROOM_PLUGIN_SECRETS` | a directory with one file per secret that is set, named by its key (the value as entered, no newline added) |
| `MAILROOM_PLUGIN_STATE` | a private directory that persists |
| `MAILROOM_PLUGIN_RUNTIME` | a private tmpfs directory, gone when the plugin stops |
| `MAILROOM_PLUGIN_CACHE` | a private directory that may be emptied at any time |

`HOME` is the state directory. Nothing else of the host is writable.

**`share/mailroom-plugin/manifest.json`** is the manifest: the same object the catalogue
carries for the plugin (name, version, default port, settings, secrets, overlays, webhooks,
pages).

Three rules follow from how mailroom runs a plugin:

- **The package runs from its store path alone.** There is no NixOS module behind it, no file
  in `/etc`, no `programs.nix-ld`. That is why the two Deno apps are run with `deno run` on
  their sources and not as `deno compile`d binaries: a compiled Deno binary is a generic ELF
  that only starts under nix-ld, and it has its `--allow-write` path compiled in.
- **It writes only where it is told.** The state directory is a symlink under systemd's
  `DynamicUser` (`/var/lib/mailroom-plugins/<id>` → `/var/lib/private/…`). Deno compares
  paths as text, so `--allow-write` gets both the symlink and what it resolves to
  (`state_write_list` in the prelude).
- **It must not need the Internet to start.** A plugin that cannot reach its upstream comes
  up, answers its health URL and keeps trying in the background.

A refusal to start is **one line on stderr and exit status 78**. mailroom's unit does not
restart on 78 (`RestartPreventExitStatus`), so the plugin shows as failed with that line in
its log. Any other failure is restarted with back-off.

## The catalogue

`catalogue.nix` is what `nix eval --json '<antlers>#.mailroomPlugins'` prints. Each entry:

```nix
multichat = {
  id = "multichat";              # equal to the attribute name
  name = "Multichat"; summary = "…"; description = "…";
  version = lockedVersion "multichat" "0.1.0";   # "0.1.0+17296ea.798ef5": mailroom offers "Update" when the entry differs from the installed one
  homepage = "https://…";
  attr = "mailroom-plugin-multichat";   # the package of this flake that mailroom builds
  api = 1;
  port = 8081; lan = false; lanReason = "why somebody on the LAN needs this port";
  health.path = "/api/status";
  settings = [ (setting { key = "twitchChannels"; label = "…"; type = "list"; default = []; help = "…"; }) … ];
  secrets  = [ (secret  { key = "youtube-api-key"; label = "…"; help = "…"; })
               (secret  { key = "control-token"; label = "…"; advanced = true; help = "…"; }) … ];
  overlays = [ (overlay { name = "chat"; label = "…"; path = "/overlay?direction=down";
                          width = 350; height = 475; x = 0; y = 223; scenes = […]; visible = true; }) … ];
  webhooks = [ { path = "/api/live"; events = [ "stream.started" "stream.stopped" "stream.state" ]; } ];
  pages    = [ { label = "Giveaway control"; path = "/giveaway"; } ];
};
```

Setting types are `string`, `number`, `boolean`, `select` (with `options`), `list` (of
strings) and `json`; there is no other (mailroom refuses a plugin with a type it does not
know). Overlay geometry is for a 1920x1080 canvas; mailroom scales `x`, `y` and `scale` by its
own canvas height.

A setting or a secret marked `advanced = true` is folded away in the dashboard's form. What
stays in view is what a first install needs. Mark what only a particular set-up needs: the
tokens that pair one plugin with another, tuning knobs, a free-form JSON box. The plugins'
own tests pin which fields are in the first view.

**An overlay's `name` is its identity in OBS: renaming one in a later version deletes the
operator's layout for it.** mailroom keeps position, size and visibility per name, so to it a
renamed overlay is one overlay dropped and another added. Change a label or a path, never a
name. `tests/released-overlays.json` records every name; the `mailroom-plugins-catalogue`
check fails when one is gone, and asks for a new one to be recorded.

A secret must not put an overlay behind a login. mailroom builds the URL it gives OBS from
the manifest's `path` and cannot add a token to it, so such an overlay would show the app's
refusal on program while the plugin reads "running". The contract check fetches every
overlay with every secret set and expects 200.

**The file is pure data and must stay that way.** It takes no arguments and imports nothing.
What it reads are files of this flake, as bytes and never as code, for the versions (below):
`flake.lock`, and the files a plugin package is built from. mailroom evaluates it on the
stream box at every "Refresh list"; as long as it touches neither `pkgs`, nixpkgs' `lib` nor
a flake input, that evaluation fetches nothing but antlers itself. Read it with the leading
dot, `#.mailroomPlugins`: without it nix first looks for `packages.<system>.mailroomPlugins`,
and that forces nixpkgs. Two things guard this: `mailroom-plugins-pure` evaluates the file
from a copy of exactly the files it reads, with no store and no network, and the flake output
is that file imported directly, not something `default.nix` passes along.

**Versions.** mailroom offers "Update" for an installed plugin when its entry in the list
differs from the manifest it installed, and "Install" refuses a plugin that is installed
already. A build that changed nothing else in the manifest reaches a box only through
`version`, so a version has to change whenever what the package builds changes. Every version
is `<written>+<revision or counter>.<built>`, for example `0.1.0+17296ea.798ef5`:

| Part | Plugins | Changes when |
| --- | --- | --- |
| `<upstream version>+<first 7 characters of the revision the input is locked to>` | `multichat`, `chat-cards` (`lockedVersion "<input>" "<upstream version>"`) | by itself with `nix flake update multichat` (or `chat-cards`): `catalogue.nix` reads the revision from `flake.lock`. The upstream version is written by hand |
| `<version of flakes/cobblemon-overlay>+<counter>` | `cobblemon-overlay` (`countedVersion`) | you raise the counter, with any change under `flakes/cobblemon-overlay/app/src` or `sprites` |
| `.<built>`, 6 characters | all | by itself, with what the package is built from besides the app: `lib.nix` (the prelude), `default.nix`, the plugin's `plugins/<id>.nix`, what `flake.lock` pins for nixpkgs and for the app's input (with everything that input leads to), and for cobblemon-overlay `flakes/cobblemon-overlay/package.nix` (it builds the sprites) |

The revision comes from `builtins.fromJSON (builtins.readFile ../../flake.lock)`, not from the
flake's `inputs.<name>.rev`: reading the lock file fetches nothing, while asking the input
for its revision downloads it, on the stream box, at every refresh. `<built>` is a hash over
the bytes of those files (`builtins.hashFile`, which reads a file of the flake's own tree and
puts nothing into the store) and over the lock's entries. So a fix to an entry point or to
the prelude, and a new deno or python from `nix flake update nixpkgs`, show as an update on
every box that has the plugin, with no hand step. A change to a comment in one of those files
does too: that costs an operator one "Update" that builds the same package.

`nix build .#checks.x86_64-linux.mailroom-plugins-catalogue` fails when a hand-written part is
stale and prints the line to write: the upstream version when the input's package has another
one, the counter when cobblemon-overlay's app sources or sprites no longer match the
fingerprints recorded as `released` in `plugins/cobblemon-overlay.nix`.
`mailroom-plugins-versions` (`tests/versions.sh`) changes each of the things above in a copy
and expects the versions of exactly the plugins built from it to move.

What no part of a version follows: the lines of the root `flake.nix` that build `pkgs` and
hand the three apps to `default.nix`. (`flake.nix` changes with every package of this
repository; hashing it would offer an update on every box for a new template.) A change
there that changes what a plugin builds has to come with an edit to its `plugins/<id>.nix`.

A file `catalogue.nix` comes to read has to be added to `mailroomPluginSources` in the root
`flake.nix` and to `READS` in `tests/versions.sh`: the two checks that evaluate the catalogue
alone see those files only.

## mkPlugin and the prelude

```nix
mkPlugin {
  id = "example";
  manifest = catalogue.plugins.example;
  runtimeInputs = [ pkgs.gnused ];
  entry = ''
    exec ${pkgs.example}/bin/example --port "$MAILROOM_PLUGIN_PORT"
  '';
}
```

The entry point is a `writeShellApplication` (errexit, nounset, pipefail, shellcheck at build
time). Before `entry` runs, the shared prelude has:

- checked `MAILROOM_PLUGIN_API`, the id, host, port and the five paths, and refused (78)
  when something is off;
- set `HOME`, `STATE_DIRECTORY` and `CACHE_DIRECTORY` from the contract's variables, and
  `umask 077`;
- laid the operator's settings over the manifest's defaults and checked every value against
  the manifest's type, a number's `min`/`max` and a select's `options`. So an entry point
  never carries a default of its own, and a value that does not fit is a refusal naming the
  setting, not a crash loop of the app.

It then offers:

| Function | Does |
| --- | --- |
| `setting <jq filter>` | the filter's raw output over the settings object: `setting .segment` |
| `setting_is <key>` | true when that boolean setting is on |
| `setting_whole <key>` | a number setting as an integer; refuses to start when it has a fraction |
| `secret_file <key>` | prints the secret's path and returns 0 when it is set, else returns 1 |
| `secret <key>` | the secret's content without trailing newlines, for a command substitution |
| `export_secret <VAR> <key>` | exports the secret when it is set, and unsets the variable when it is not |
| `render <file> <jq args…>` | jq's output into a file through a temporary name; a filter refuses a setting with `error("mailroom-plugin: <sentence>")`, and that sentence is the line the plugin leaves |
| `state_write_list` | the state directory for deno's `--allow-write=`: the symlink and its target |
| `log <text>`, `die <text>` | a line on stderr; `die` then exits 78 |

A secret counts as **set** when its file holds at least one character that is not white space.
All three apps trim what they read, and treat an empty token either as "no token" or as a
fatal error. A secrets directory that does not exist reads as "no secret is set".

`entry` must end by **`exec`ing the server**. systemd signals the unit's main process; a
shell that started the server as a child would die of SIGTERM alone and leave the server
running. A body that runs off its end is reported as a packaging mistake (78): the line
`mkPlugin` puts after every body does that. An `exec` that fails, like any other failing
command, ends the shell with its own status and is restarted. Not caught: a body that calls
`exit 0` itself.

**An entry point sets no trap**, neither the prelude nor a body. A Stop pressed right after
Start, or the restart that follows a Save, reaches the entry point while it is still the
shell, and must end it there and then. bash acts on a signal it handles itself only between
two commands. One that arrives while bash starts the server (it has run its last command and
has not been replaced yet) is noted and thrown away with the shell: the server starts and
never hears of it, and the unit hangs in its stop until its time-out (15 s in mailroom's
unit), is killed and ends as failed. An EXIT trap alone is enough for that, because bash then
handles every fatal signal in order to run it. A prelude with such traps lost 2 to 5 of 1000
SIGTERMs sent within 4 ms of its `exec`. Without a trap SIGTERM and SIGHUP keep their default
action: the kernel ends the process at whatever instant, with the status of the signal (143
for SIGTERM) and without a line in the log. What bash does with two other signals in every
script stays: it ignores SIGQUIT, and a SIGINT is for the command it is waiting for.

A shell that is ended like that does not wait for the command it was running. A `jq` or a
`mv` of the prelude can be there a moment longer than the plugin's main process (measured
with SIGTERM sent to the whole process group: in 10 to 101 of 3000 stops something of the
group was still there when the main process had ended, and gone within 32 ms). Under
mailroom's unit nothing follows from that: systemd signals every process of the unit and
starts the plugin again only when all of them are gone. Whatever else starts an entry point
twice in the same directories has to wait likewise, or the `mv` of the first start can take
the temporary file the second has just written, and the second ends with status 1
(`mv: cannot stat`). `tests/contract.sh` gives each start that it stops early directories
of its own.

Rules for an entry point:

- A secret never goes on a command line when the app has a flag that names a file, and is
  never written into a rendered file or a log line.
- A variable the app would also read from the caller's environment is unset or overwritten:
  the settings and secrets are the only source.
- A value from a setting is passed as one argument (`--flag=value`), so it cannot be read as
  another flag.

## The three plugins

### multichat

Runs `deno run … share/multichat/main.ts <settings.json>` on the sources of the `multichat`
flake input, not the input's own `bin/multichat` (whose flags bake in `/var/lib/multichat`
and a host list). The `--allow-env` list is read from that wrapper at build time, so it moves
with the input.

`settings.json` is rendered into the runtime directory: the form fields first, then the
free-form `config` setting merged over them, then host, port and the form's EventSub block
forced back. Before the merge **every secret-bearing key is dropped from `config`**
(`server.controlToken`, `youtube.apiKey`, `integrations.callbackToken` and
`subscribers[].token`, `channelPoints.overlayToken`, and `twitch.eventsub` as a whole, which
holds the client secret and the refresh tokens): mailroom's dashboard shows settings to
everybody who may open it. Secrets reach multichat as environment variables, each one only
when its secret is set (an empty variable would override the settings file with `""`):

| Secret | Variable |
| --- | --- |
| `youtube-api-key` | `YOUTUBE_API_KEY` |
| `twitch-client-secret` | `TWITCH_CLIENT_SECRET` |
| `control-token` | `MULTICHAT_CONTROL_TOKEN` |
| `callback-token` | `MULTICHAT_CALLBACK_TOKEN` |
| `effects-token` | `MULTICHAT_EFFECTS_TOKEN` |
| `chat-cards-token` | `MULTICHAT_INTEGRATION_TOKEN_CHAT_CARDS` (the subscriber named `chat-cards`) |
| `twitch-refresh-token` | installed as a seed, below, and `MULTICHAT_TWITCH_SEED_<broadcaster id>` |

The **refresh-token seed** follows the start script of multichat's own NixOS module, for the
channel named by the `twitchBroadcasterId` setting: the seed is installed as
`<state>/twitch-refresh-<id>` only when that file is missing or empty, or when the seed
itself was replaced since it was last seen (its hash is kept as `twitch-refresh-<id>.seed`).
A rotated token that works is never overwritten by an unchanged seed. The contract check runs
every case through both this entry point and the module's rendered script and compares what
they leave behind.

**EventSub is all of it or none of it.** The settings `twitchClientId`, `twitchLogin` and
`twitchBroadcasterId` go together, and the secrets `twitch-client-secret` and
`twitch-refresh-token` belong to them. The entry point refuses to start (78, one line that
names what is missing) when one or two of the three settings are set, when one or both of
the secrets are saved while the three are empty, and when the broadcaster id is not an id (it
names files in the state directory). A multichat that came up with half of that would answer
its health URL and show no alert. All three settings without the secrets do start: multichat
then says in its log that it skips EventSub.

**EventSub listens on the one channel the form names.** A `twitch.eventsub` block in
`config` is not used: not its client id, not its channels. A channel list from `config` would
replace the form's channel (a merge replaces a list), and no channel that comes from `config`
can be given a token: its `refreshToken` is dropped with the other secrets, and the one
`twitch-refresh-token` secret is the seed of the form's broadcaster id. The plugin would read
"running" and show no alert. So the block is left out, and the plugin's log says so once per
start (`config: the twitch.eventsub block is not used. …`), also when the three settings are
empty: `config` is not a second way to switch EventSub on. The rest of `config.twitch` is
merged as usual (a `twitch.channels` list there replaces the form's chat channels). More than
one EventSub channel is not possible in this version.

A YouTube key set on the box with `multichat set-youtube-key` wins over the
`youtube-api-key` secret: multichat keeps it in its state directory and reads that first.
The secret's help text says so, and `tests/multichat.sh` pins the order.

The `multichat` command-line client (`multichat login`, `multichat giveaway …`) is not part
of the plugin; run it from the multichat flake, with `--port` set to the plugin's port.

### chat-cards

Runs the `chat-cards` flake input's `bin/chat-cards` unchanged. Every setting becomes a
`--flag=value` argument, every secret that is set a `--…-file=<path>` flag, the state
directory `--state-dir`.

The CardSight key is required unless mock mode is on. A manifest cannot say that (mailroom
refuses to start a plugin while a `required` secret is missing, mock mode included), and
chat-cards itself starts without a key and fails every scan. So the entry point holds the
rule: no key and no mock mode is exit status 78 with one line saying which secret to save.

chat-cards' own shared access token (`--token-file`) is **not offered** as a secret. With it
every page but `/healthz` answers 401; the overlay URL mailroom gives OBS cannot carry a
token, so the full-frame `cards` source would show that refusal on program while the plugin
reads "running", and multichat's giveaway draws would open no pack. The entry point names no
token file and removes `CHAT_CARDS_TOKEN_FILE` and `CREDENTIALS_DIRECTORY` from the server's
environment. What that leaves open: whoever reaches the port can scan (a billed call), reset
and delete. Open the port only to a LAN you trust.

The package's closure is about 460 MB, most of it ffmpeg: the upstream wrapper puts it on
`PATH` for the package's video tools, which the server never runs.

### cobblemon-overlay

Runs `deno run … src/main.ts` on a store copy of `../cobblemon-overlay/app/src`, with
`--no-config` because the app's `deno.jsonc` says `"vendor": true`. The config file the app
takes (`COBBLEMON_OVERLAY_CONFIG`) is rendered into the runtime directory: port, host, the
state directory, the sprite directory and the settings. The two tokens are named to the app
by file (`COBBLEMON_OVERLAY_TOKEN_FILE`, `COBBLEMON_OVERLAY_EFFECTS_TOKEN_FILE`), each
variable set only when its secret is: the app treats a named file that is missing or empty as
fatal.

The trimmed sprites are `passthru.sprites` of `packages.cobblemon-overlay`, a derivation of
their own, so the compiled binary and its denort download are not in the plugin's closure.

## Add a plugin

1. Add its entry to `catalogue.nix`: a new `id`, an `attr` of `mailroom-plugin-<id>`, a port
   and overlay names no other entry uses. Keep the file pure. Its `version` is
   `lockedVersion "<input>" "<upstream version>"` for an app from a flake input named like
   the plugin, `countedVersion` for one in this repository. Mark what a first install does
   not need `advanced`. Choose the overlay names for good and record them in
   `tests/released-overlays.json`: **an overlay's `name` is its identity in OBS, and renaming
   one in a later version deletes the operator's layout for it.**
2. Write `plugins/<id>.nix`: a function of `{ mkPlugin, manifest, <the app>, … }` that
   returns `mkPlugin { id; inherit manifest; entry = …; }`. Translate the contract into
   whatever the app takes, and `exec` it. Set no trap.
3. Add it to `byId` in `default.nix`. If the app lives in another repository, add that as a
   flake input with `inputs.nixpkgs.follows = "nixpkgs"` and pass its package in from the
   root `flake.nix`.
4. Add `mailroom-plugin-<id>-contract` to the root flake's checks
   (`mailroomPluginContract "<id>" { }`) and write `tests/<id>.sh` for what only this plugin
   does. An empty `tests/<id>.sh` that sources `contract.sh` and calls `contract_init "$@"`
   is a valid start. If the plugin does not start from its defaults in every scenario of the
   generic run (no secret, every secret, each secret alone), give it a
   `tests/fixtures/<id>-contract-settings.json`. The generic run holds the entry point at
   the first setting its body reads; a body that reads none fails that step, which says so.
5. `git add` the new files, then build the checks below.

## Test a plugin locally

```sh
# the catalogue: mailroom's rules, the packages, the versions
nix build .#checks.x86_64-linux.mailroom-plugins-catalogue -L
nix build .#checks.x86_64-linux.mailroom-plugins-pure -L
nix build .#checks.x86_64-linux.mailroom-plugins-versions -L

# the prelude: the end of a body, and the signal steps against bodies that set a trap
nix build .#checks.x86_64-linux.mailroom-plugins-prelude -L

# one plugin through the contract, in the build sandbox (loopback only)
nix build .#checks.x86_64-linux.mailroom-plugin-multichat-contract -L

# the same by hand, against a build
nix build .#mailroom-plugin-multichat
bash flakes/mailroom-plugins/tests/contract.sh ./result      # needs bash, coreutils, grep, jq, curl
bash flakes/mailroom-plugins/tests/multichat.sh ./result

# the prelude's cases by hand
nix build .#checks.x86_64-linux.mailroom-plugins-prelude.cases
bash flakes/mailroom-plugins/tests/prelude.sh ./result

# the rules alone, while editing catalogue.nix (each prints one line per problem)
nix eval --json .#.mailroomPlugins | jq -r -f flakes/mailroom-plugins/tests/catalogue.jq
nix-instantiate --eval --strict --json -E \
  'import ./flakes/mailroom-plugins/tests/numbers.nix (import ./flakes/mailroom-plugins/catalogue.nix)'

# what the versions follow, without a build (needs nix-instantiate and jq)
bash flakes/mailroom-plugins/tests/versions.sh .
```

`catalogue.jq` is never looser than mailroom's validator, and stricter in a few places on
purpose (its header lists them). One of them is a matter of measure: a `json` default may be
32 KiB as mailroom writes it, with every character outside ASCII as an escape of 6 or 12
bytes, and since jq and Python do not write every number alike, a number counts as 24 bytes
there. A default of more than about 1300 numbers can therefore fail here while mailroom
would take it.

`contract.sh` starts the plugin the way mailroom's unit does: the contract's variables and
nothing else in the environment, a `PATH` that does not exist, a settings file with the
manifest's defaults (plus `tests/fixtures/<id>-contract-settings.json` where a plugin has
one: mock mode for chat-cards, the three EventSub fields for multichat), a state directory
that is a symlink, a free loopback port. Before any start it looks at the script, which must
hold no `trap` at the start of a line. It runs once without secrets, once without the
secrets directory, once with every secret, once per secret alone, and each time waits for
the health URL, fetches every overlay path and page without a token, sends SIGTERM and
expects the plugin gone within 10 s with exit status 0 or 143 and nothing left listening.
Then come the signals of a start. The entry point is held in the middle of its start (the
file its settings are written through is a pipe that the test keeps open, so the first
`setting` of the body waits), and while it is held it may neither handle nor ignore SIGTERM
and SIGHUP, and a SIGTERM must end it with status 143. That step needs a body that reads a
setting, and says so when one does not. Then SIGTERM is sent in the first moments of a start
(8 offsets up to 120 ms) and a quiet end is expected. Last, the refusals every entry point
shares. `CONTRACT_KEEP=1` leaves the scratch directories (settings, the plugin's log, its
state) in `$TMPDIR` for a look.

`prelude.sh` runs against entry points that `tests/prelude.nix` builds for it and that are
no plugins: a body that runs off its end (78 and the one line, also without a last newline),
an `exec` that fails (127) and a command that fails (its status, no line), a body that is
right, and three with the mistake the two signal steps are there to find (an EXIT trap, a
trap for SIGHUP that is not at the start of a line, an ignored SIGTERM), which the steps
must turn down. The three plugins only ever show those steps passing.

To start one by hand without the script, set the nine variables of the contract yourself:

```sh
d=$(mktemp -d); mkdir -p $d/secrets $d/state $d/runtime $d/cache
jq '[.settings[] | {key, value: .default}] | from_entries' \
  result/share/mailroom-plugin/manifest.json > $d/settings.json
MAILROOM_PLUGIN_API=1 MAILROOM_PLUGIN_ID=multichat \
MAILROOM_PLUGIN_HOST=127.0.0.1 MAILROOM_PLUGIN_PORT=8081 \
MAILROOM_PLUGIN_SETTINGS=$d/settings.json MAILROOM_PLUGIN_SECRETS=$d/secrets \
MAILROOM_PLUGIN_STATE=$d/state MAILROOM_PLUGIN_RUNTIME=$d/runtime MAILROOM_PLUGIN_CACHE=$d/cache \
  result/bin/mailroom-plugin
```

Not covered by these tests: the unit's sandbox (the dynamic user, `ProtectSystem`, the
system-call filter), which is mailroom's and is tested in its VM tests; and anything that
needs the real Twitch, YouTube, CardSight or PriceCharting services.
