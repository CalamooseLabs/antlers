{
  description = "antlers — reusable NixOS packages, flakes, and templates";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # The two apps behind the mailroom plugins that do not live in this
    # repository (flakes/mailroom-plugins). Both are public and both are built
    # against antlers' nixpkgs, so a plugin has ONE deno / python in its
    # closure whatever the upstream locks say.
    multichat = {
      url = "github:The-Company-Inc-Nerds/multichat";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    chat-cards = {
      url = "github:The-Company-Inc-Nerds/chat-cards";
      inputs.nixpkgs.follows = "nixpkgs";
      # chat-cards takes antlers for its dev shell only (the `vibe` launcher).
      # Following "" points that input back at this flake instead of locking a
      # second, older antlers: no cycle in the lock, nothing more to fetch.
      inputs.antlers.follows = "";
    };
  };

  outputs = {
    self,
    nixpkgs,
    multichat,
    chat-cards,
    ...
  }: let
    system = "x86_64-linux";

    pkgs = import nixpkgs {
      inherit system;
      config.allowUnfree = true;
    };

    # Parameterized builder: settings -> wrapped `zeditor` derivation.
    mkZedWrapper = pkgs.callPackage ./flakes/zed-editor/package.nix {};

    # Concrete, ready-to-run derivations.
    zed-editor = mkZedWrapper {};
    plex-desktop = pkgs.callPackage ./flakes/plex-desktop/package.nix {};

    # Shorthand CLI over the flake's templates/packages (`antlers new …`, `antlers build …`).
    antlers = pkgs.callPackage ./flakes/antlers/package.nix {};

    # LanServer (vendored from CalamooseLabs/LanServer) — Deno LAN command server.
    lanserver = pkgs.callPackage ./flakes/lanserver/package.nix {};

    # Vibe — configured Claude Code launcher (programs.vibe) + browser session
    # manager (services.vibe-server, backed by the vibe-server Deno web service).
    mkVibeWrapper = pkgs.callPackage ./flakes/vibe/package.nix {};
    vibe = mkVibeWrapper {};
    vibe-server = pkgs.callPackage ./flakes/vibe-server/package.nix {};

    # unifi-protect-monitor — UniFi Protect camera-wall web service (services.unifi-protect-monitor,
    # a deno-compiled binary run under nix-ld) + the Wayland kiosk viewer (unifi-protect-viewer).
    unifi-protect-monitor = pkgs.callPackage ./flakes/unifi-protect-monitor/package.nix {};
    unifi-protect-viewer = pkgs.callPackage ./flakes/unifi-protect-monitor/viewer.nix {};

    # cobblemon-overlay — OBS stream-overlay web service for The Cobblemon
    # Initiative (services.cobblemon-overlay): ingests the mod's streamsync
    # pushes and serves transparent SSE-live overlay pages, with bundled
    # pokesprite box icons fetched at build time.
    cobblemon-overlay = pkgs.callPackage ./flakes/cobblemon-overlay/package.nix {};

    # Reusable shell-script collection (rebuild-config, edit-config, *-restore,
    # …). package.nix returns an attrset of writeShellApplication derivations,
    # one per command in ./scripts; see flakes/scripts. The companion
    # programs.antlers-scripts module bakes per-host overrides into them.
    # callPackages (not callPackage): the file returns a SET of derivations.
    scripts = pkgs.callPackages ./flakes/scripts/package.nix {};

    # Fade In screenwriting app (vendored, unfree), relocated from cala-m-os.
    fadein = pkgs.callPackage ./flakes/fadein/package.nix {};

    # moosefetch — a Cala-M-OS flavored fastfetch wrapper (programs.moosefetch).
    # The readout is driven by a keyword list (reads like a module-import list,
    # "" => a blank line) and the logo is a brand mark rendered to truecolor ANSI
    # art at build time. package.nix returns a FUNCTION of config, like mkVibeWrapper.
    mkMoosefetch = pkgs.callPackage ./flakes/moosefetch/package.nix {};
    moosefetch = mkMoosefetch {};

    # moosewire — dual-pane SSH/SCP file-mover TUI (Rust/ratatui). Left pane =
    # local, right pane = a remote host reached over ONE ssh ControlMaster
    # connection (one Yubikey touch); listings via `find`, copies via `scp`.
    # The repo's first Rust package (rustPlatform.buildRustPackage). The baked
    # host list is supplied downstream by cala-m-os's modules/moosewire.
    moosewire = pkgs.callPackage ./flakes/moosewire/package.nix {};

    # moosebroom — storage-space cleaner-upper TUI (Rust/ratatui). Scans for
    # reclaimable space in three categories (Nix generations/GC/store-optimise,
    # caches & junk, dev/container junk), each shown with an estimate; mark and
    # reclaim with a confirm. Plus an ncdu-style disk-usage scan mode to hunt
    # large dirs/files. Reclaims by shelling out to the host's own nix /
    # journalctl / docker (never a shell string built from a path). Second Rust
    # crate here; shares moosewire's ratatui-only lockfile shape.
    moosebroom = pkgs.callPackage ./flakes/moosebroom/package.nix {};

    # proton-secrets — headless Proton Pass CLI (`pass-cli`) wrapper, the fetch
    # engine behind it (`passthru.fetch`, proton-secrets-fetch) and an
    # agenix-shaped NixOS module (services.proton-secrets) that fetches secrets
    # into a ramfs at activation and from a retrying boot-time unit. The bundled
    # proton-pass-cli is UNFREE.
    proton-secrets = pkgs.callPackage ./flakes/proton-secrets/package.nix {};

    # legal — shared infra for The Company, Inc. legal documents: the ONE canonical
    # LaTeX style (thecompanyinc-style), the mkLegalDoc PDF builder, and the shared
    # create-doc/edit-doc wizard (docWizard). Consumed by every `thecompanyinc-*`
    # template and by the legal-folder PDF builders. Returns an attrset of these.
    legal = pkgs.callPackage ./flakes/legal/package.nix {};

    # calman-sony — seamless "near-native app" launcher (FreeRDP RemoteApp) for
    # Calman Home for Sony running in a BACKGROUND libvirt/QEMU Windows VM, plus
    # the NixOS module that declares that VM (USB colorimeter hostdev + bridged
    # NIC for Sony BRAVIA AutoCal) and a home-manager module for the launcher.
    # SCAFFOLD — see flakes/calman-sony/README.md. package.nix returns a FUNCTION
    # of config, like mkVibeWrapper / mkMoosefetch.
    mkCalmanSony = pkgs.callPackage ./flakes/calman-sony/package.nix {};
    calman-sony = mkCalmanSony {};

    # mailroom plugins — the mini servers mailroom's dashboard installs and runs
    # beside it on the stream box (multichat, chat-cards, cobblemon-overlay).
    # Returns { catalogue; packages; … }: one `mailroom-plugin-<id>` package per
    # entry of flakes/mailroom-plugins/catalogue.nix, each a store path with
    # bin/mailroom-plugin (the plugin contract's entry point) and its manifest.
    # The two apps that live elsewhere come in as flake inputs, built against
    # this flake's nixpkgs. The LIST mailroom reads is the separate, pure
    # `mailroomPlugins` output below.
    mailroom-plugins = import ./flakes/mailroom-plugins {
      inherit pkgs;
      inherit (pkgs) lib;
      multichatSrc = multichat.packages.${system}.default;
      chatCardsPkg = chat-cards.packages.${system}.chat-cards;
      cobblemonOverlay = cobblemon-overlay;
    };

    # The files flakes/mailroom-plugins/catalogue.nix READS, in the tree's
    # layout and nothing beside them: flake.lock (the revisions in the
    # versions) and the files it hashes into each version's last part (see
    # `built` there). The `mailroom-plugins-pure` and `mailroom-plugins-versions`
    # checks evaluate the catalogue from a copy of exactly this, with no store
    # and no network, so a file it comes to read that is not listed here fails
    # both until it is added on purpose (tests/versions.sh has the same list).
    mailroomPluginSources = pkgs.lib.fileset.toSource {
      root = ./.;
      fileset = pkgs.lib.fileset.unions [
        ./flake.lock
        ./flakes/mailroom-plugins/catalogue.nix
        ./flakes/mailroom-plugins/lib.nix
        ./flakes/mailroom-plugins/default.nix
        ./flakes/mailroom-plugins/plugins
        ./flakes/cobblemon-overlay/package.nix
      ];
    };

    # One `mailroom-plugin-<id>-contract` check: the built plugin is started
    # the way mailroom's unit starts it (tests/contract.sh: the contract's
    # variables and nothing else, a symlinked state directory, a free loopback
    # port), its health URL and every page of its manifest must answer, and
    # SIGTERM must end it; then the plugin's own tests/<id>.sh adds what only
    # that plugin does. The build sandbox has loopback and no other network, so
    # a plugin that needs the Internet to START fails here. `env` is for what a
    # plugin's own test needs from Nix (multichat: MULTICHAT_UPSTREAM_START).
    mailroomPluginContract = id: env:
      pkgs.runCommand "mailroom-plugin-${id}-contract" ({
          nativeBuildInputs = [pkgs.curl pkgs.jq];
          plugin = mailroom-plugins.byId.${id};
          tests = ./flakes/mailroom-plugins/tests;
        }
        // env) ''
        export HOME="$TMPDIR/home"
        mkdir -p "$HOME"
        bash "$tests/contract.sh" "$plugin"
        bash "$tests/${id}.sh" "$plugin"
        touch $out
      '';
  in {
    # ---- Buildable packages: `nix build .#zed-editor`, `nix run .#zed-editor` ----
    packages.${system} =
      {
        inherit zed-editor plex-desktop antlers lanserver vibe vibe-server fadein moosefetch moosewire moosebroom proton-secrets calman-sony;
        inherit unifi-protect-monitor unifi-protect-viewer;
        inherit cobblemon-overlay;
        # Re-export the raw Proton Pass CLI (binary `pass-cli`) for `nix run .#proton-pass-cli`.
        proton-pass-cli = pkgs.proton-pass-cli;
        # Legal-doc shared infra: the canonical style + the create-doc/edit-doc wizard.
        thecompanyinc-style = legal.thecompanyinc-style;
        thecompanyinc-doc-wizard = legal.docWizard;
        default = zed-editor;
      }
      // scripts
      # mailroom-plugin-multichat, -chat-cards, -cobblemon-overlay: what
      # mailroom builds when a plugin is installed from its dashboard.
      // mailroom-plugins.packages;

    # ---- The mailroom plugin catalogue: `nix eval --json .#.mailroomPlugins` ----
    # What mailroom's dashboard lists as available plugins. PURE DATA, imported
    # straight from its file: this attribute must never come to depend on
    # `pkgs`, on nixpkgs' `lib` or on any input, because mailroom evaluates it
    # on the stream box at every "Refresh list", and as long as it is pure that
    # fetches nothing but antlers itself (flake inputs are fetched lazily).
    # The file reads flake.lock, as text, for the revisions in the plugins'
    # versions, and hashes the files a plugin package is built from for the
    # last part of each version: those are files of this flake and fetch
    # nothing either (`mailroomPluginSources` above lists them).
    # Read it with the LEADING DOT, `<flake>#.mailroomPlugins`: without it nix
    # first looks for packages.<system>.mailroomPlugins, which forces nixpkgs.
    # (`nix flake check` prints "unknown flake output" for it, as it does for
    # homeManagerModules. That is expected.)
    mailroomPlugins = import ./flakes/mailroom-plugins/catalogue.nix;

    # ---- Checks: `nix flake check` runs these alongside building every output ----
    # Offline Deno unit/integration tests for vibe-server. The app has ZERO
    # external imports, so the tests need no network and run in the build sandbox;
    # git backs the gitDiff integration tests. (No `deno fmt` — the TS is
    # hand-formatted; type-checking happens here via `deno test` and at compile.)
    checks.${system} = {
      vibe-server-unit =
        pkgs.runCommand "vibe-server-unit" {
          nativeBuildInputs = [pkgs.deno pkgs.git];
        } ''
          cp -r ${./flakes/vibe-server/app} app
          chmod -R u+w app
          export DENO_DIR="$TMPDIR/deno" HOME="$TMPDIR/home"
          mkdir -p "$DENO_DIR" "$HOME"
          cd app
          deno test --allow-read --allow-write --allow-run --allow-env --no-lock test/
          touch $out
        '';

      # Offline Deno unit/integration tests for unifi-protect-monitor. Zero external
      # imports, so no network; loopback (the ws.ts integration test) works in the sandbox.
      unifi-protect-monitor-unit =
        pkgs.runCommand "unifi-protect-monitor-unit" {
          nativeBuildInputs = [pkgs.deno];
        } ''
          cp -r ${./flakes/unifi-protect-monitor/app} app
          chmod -R u+w app
          export DENO_DIR="$TMPDIR/deno" HOME="$TMPDIR/home"
          mkdir -p "$DENO_DIR" "$HOME"
          cd app
          deno test --allow-read --allow-write --allow-net --allow-run --allow-env --no-lock test/
          touch $out
        '';

      # Offline Deno unit tests for cobblemon-overlay (protocol/ingest/state/
      # SSE/XSS-escape/sprite-mapping, the channel-point effect queue + its
      # loopback/token routing, the persistence-race regressions). Zero
      # external imports, so no network — and no --allow-env: tested code
      # must not read env vars.
      cobblemon-overlay-unit =
        pkgs.runCommand "cobblemon-overlay-unit" {
          nativeBuildInputs = [pkgs.deno];
        } ''
          cp -r ${./flakes/cobblemon-overlay/app} app
          chmod -R u+w app
          export DENO_DIR="$TMPDIR/deno" HOME="$TMPDIR/home"
          mkdir -p "$DENO_DIR" "$HOME"
          cd app
          deno test --allow-read --allow-write --allow-net --no-lock test/
          touch $out
        '';

      # Evaluate services.cobblemon-overlay in a container NixOS so a module
      # regression fails `nix flake check` — forces the systemd unit (incl. the
      # LoadCredential list + credential env vars) + the generated
      # /etc/cobblemon-overlay/config.json (mirrors the unifi-protect-monitor
      # module check).
      cobblemon-overlay-module = let
        sys = nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [
            self.nixosModules.cobblemon-overlay
            {
              boot.isContainer = true;
              system.stateVersion = "24.11";
              services.cobblemon-overlay = {
                enable = true;
                openFirewall = true;
                localNetworkOnly = true;
                localNetworkSubnets = ["10.10.10.30/32"];
                # Exercise the LoadCredential token staging path — both tokens.
                tokenFile = "/run/secrets/cobblemon-overlay-token";
                effects.tokenFile = "/run/secrets/cobblemon-overlay-effects-token";
              };
            }
          ];
        };
        unit = sys.config.systemd.services.cobblemon-overlay.serviceConfig;
      in
        pkgs.runCommand "cobblemon-overlay-module-eval" {} ''
          echo "${builtins.toString unit.ExecStart}" > $out
          echo "${builtins.toString unit.LoadCredential}" >> $out
          echo "${builtins.toString unit.Environment}" >> $out
          cp ${sys.config.environment.etc."cobblemon-overlay/config.json".source} config.json
          cat config.json >> $out
          grep -q 'effects-token:/run/secrets/cobblemon-overlay-effects-token' $out
          grep -q 'COBBLEMON_OVERLAY_EFFECTS_TOKEN_FILE=%d/effects-token' $out
          grep -q '"effectsEnabled":true' $out
        '';

      # Evaluate services.unifi-protect-monitor in a container NixOS so a module
      # regression fails `nix flake check` — forces the systemd unit + the generated
      # /etc/unifi-protect-monitor/config.json (mirrors robomoose's module check).
      unifi-protect-monitor-module = let
        sys = nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [
            self.nixosModules.unifi-protect-monitor
            {
              boot.isContainer = true;
              system.stateVersion = "24.11";
              services.unifi-protect-monitor = {
                enable = true;
                consoleIP = "192.168.1.1";
                apiKeyFile = "/run/secrets/protect-api-key";
                openFirewall = true;
                localNetworkOnly = true;
                # Exercise the opt-in recorded-playback path (assertion + secret handling).
                recordings = {
                  enable = true;
                  username = "protect-monitor";
                  passwordFile = "/run/secrets/protect-local-admin";
                };
              };
            }
          ];
        };
      in
        pkgs.runCommand "unifi-protect-monitor-module-eval" {} ''
          echo "${builtins.toString sys.config.systemd.services.unifi-protect-monitor.serviceConfig.ExecStart}" > $out
          cp ${sys.config.environment.etc."unifi-protect-monitor/config.json".source} config.json
          cat config.json >> $out
        '';

      # services.proton-secrets, offline and end to end. A small NixOS
      # configuration is evaluated with `cliPackage` = a stub pass-cli
      # (tests/pass-cli-stub.sh: the real one's session files, error texts and
      # exit codes, driven by control files), and the proton-secrets-fetch that
      # configuration BUILT is run through tests/scenarios.sh — unprivileged,
      # against a temp directory, via the manifest's test seams. It asserts on
      # the generation directories, the status JSON, exit codes and the stub's
      # call log: session state machine (network wait, PAT login through the
      # environment, the logout --force reset, an expired PAT), per-secret
      # failures and carry-forward, change-aware generations and consumer
      # restarts, failClosed on the activation path, the sealed cache round
      # trip, the lock, and the `proton-secrets` CLI on top. The rendered units
      # and activation snippets are checked too, for the activation-script and
      # the userborn (no activation scripts) variants, and so are the module's
      # assertions.
      proton-secrets-fetch = let
        t = ./flakes/proton-secrets/tests;
        stub = name: file:
          pkgs.writeShellApplication {
            inherit name;
            runtimeInputs = [pkgs.coreutils pkgs.gnugrep];
            text = builtins.readFile file;
          };
        passCli = stub "pass-cli" (t + "/pass-cli-stub.sh");
        systemctl = stub "systemctl" (t + "/systemctl-stub.sh");
        systemdCreds = stub "systemd-creds" (t + "/systemd-creds-stub.sh");
        sync = stub "sync" (t + "/sync-stub.sh");
        mkSys = extra:
          nixpkgs.lib.nixosSystem {
            inherit system;
            modules = [
              self.nixosModules.proton-secrets
              {
                boot.isContainer = true;
                system.stateVersion = "24.11";
                users.users.hub = {
                  isNormalUser = true;
                  group = "users";
                };
                services.proton-secrets = {
                  enable = true;
                  cliPackage = passCli;
                  patFile = "/var/lib/proton-pass-cli/pat";
                  cache.enable = true;
                  restartUnits = ["any-change.service"];
                  secrets = let
                    item = itemTitle: {
                      vaultName = "Vault";
                      inherit itemTitle;
                      field = "secret";
                    };
                  in {
                    alpha = item "alpha" // {restartUnits = ["alpha-consumer.service"];};
                    beta = {
                      vaultName = "Vault";
                      itemTitle = "Stream Keys";
                      field = "YouTube Vertical";
                      owner = "hub";
                      mode = "0440";
                      restartUnits = ["beta-consumer.service" "shared.service"];
                    };
                    gamma = {
                      reference = "pass://SHARE/ITEM/password";
                      restartUnits = ["shared.service"];
                    };
                    delta = item "delta" // {optional = true;};
                    linked = item "linked" // {path = "/etc/app/linked-secret";};
                    plain =
                      item "plain"
                      // {
                        symlink = false;
                        path = "/var/lib/app/plain-secret";
                      };
                  };
                };
              }
              extra
            ];
          };
        sys = mkSys {};
        # systemd-sysusers/userborn hosts have no `users` activation snippet to
        # hook, so there the fetch unit is the only path.
        sysUserborn = mkSys {services.userborn.enable = true;};
        # A cache key that may involve the TPM.
        sysTpm = mkSys {services.proton-secrets.cache.withKey = "auto";};
        # One configuration that breaks each of the module's assertions.
        sysBroken = mkSys {
          services.userborn.enable = true;
          services.proton-secrets = {
            restartUnits = ["proton-secrets-fetch.service"];
            fetchService = {
              enable = false;
              restartSec = 900;
            };
            secrets = {
              nowhere = {};
              "sub/dir" = {reference = "pass://SHARE/ITEM/password";};
            };
          };
        };
        failedAssertions = s: map (a: a.message) (builtins.filter (a: !a.assertion) s.config.assertions);
        ps = sys.config.services.proton-secrets;
        unit = name: s: pkgs.writeText name s.config.systemd.units.${name}.text;
        activation = sys.config.system.activationScripts;
      in
        pkgs.runCommand "proton-secrets-fetch" {
          nativeBuildInputs = [pkgs.jq pkgs.util-linux pkgs.diffutils pkgs.findutils pkgs.gnugrep pkgs.gnused];
          FETCH = pkgs.lib.getExe ps.fetchPackage;
          WRAPPER = pkgs.lib.getExe ps.package;
          MANIFEST = ps.manifestFile;
          SYSTEMCTL_STUB = pkgs.lib.getExe systemctl;
          CREDS_STUB = pkgs.lib.getExe systemdCreds;
          SYNC_STUB = pkgs.lib.getExe sync;
          fetchUnit = unit "proton-secrets-fetch.service" sys;
          restoreUnit = unit "proton-secrets-restore.service" sys;
          restoreUnitTpm = unit "proton-secrets-restore.service" sysTpm;
          fetchUnitUserborn = unit "proton-secrets-fetch.service" sysUserborn;
          userbornAliases = builtins.concatStringsSep " " sysUserborn.config.systemd.units."proton-secrets-fetch.service".aliases;
          install = activation.protonSecretsInstall.text;
          newGeneration = activation.protonSecretsNewGeneration.text;
          chown = activation.protonSecretsChown.text;
          chownDeps = builtins.concatStringsSep " " activation.protonSecretsChown.deps;
          assertionsOk = builtins.toJSON (failedAssertions sys);
          assertionsBroken = builtins.toJSON (failedAssertions sysBroken);
          # The agenix-shaped snippet names consumers depend on.
          snippets = builtins.concatStringsSep " " (builtins.filter (n: pkgs.lib.hasPrefix "protonSecrets" n) (builtins.attrNames activation));
          usersDeps = builtins.concatStringsSep " " activation.users.deps;
          userbornSnippets = builtins.concatStringsSep " " (builtins.filter (n: pkgs.lib.hasPrefix "protonSecrets" n) (builtins.attrNames sysUserborn.config.system.activationScripts));
          etcManifest = sys.config.environment.etc."proton-secrets/manifest.json".source;
        } ''
          has() { grep -qF -- "$2" "$1" || { echo "missing in $1: $2"; cat "$1"; exit 1; }; }
          hasNot() { if grep -q -- "$2" "$1"; then echo "unexpected in $1: $2"; exit 1; fi; }

          # The manifest the module generated.
          jq -e '.version == 1 and (.secrets | length) == 6 and .cache.withKey == "host"
            and .unitName == "proton-secrets-fetch.service" and .failClosed
            and (.secrets[] | select(.name == "beta") | .owner == "hub" and .group == "users" and .mode == "0440")
            and (.secrets[] | select(.name == "delta") | .optional)
            and (has("seams") | not)' "$MANIFEST" >/dev/null
          cmp "$MANIFEST" "$etcManifest"

          # The boot-time fetch: retried with back-off until it works, stopped only
          # by the "a human must act" exit code, never by the start limit.
          has "$fetchUnit" "ExecStart=$FETCH --manifest $MANIFEST unit"
          has "$fetchUnit" "Type=oneshot"
          has "$fetchUnit" "RemainAfterExit=true"
          has "$fetchUnit" "Restart=on-failure"
          has "$fetchUnit" "RestartSec=15"
          has "$fetchUnit" "RestartSteps=8"
          has "$fetchUnit" "RestartMaxDelaySec=300"
          has "$fetchUnit" "RestartPreventExitStatus=78"
          has "$fetchUnit" "TimeoutStartSec=300"
          has "$fetchUnit" "StartLimitIntervalSec=0"
          has "$fetchUnit" "Wants=network-online.target"
          grep -q '^After=.*network-online.target' "$fetchUnit"
          grep -q '^After=.*proton-secrets-restore.service' "$fetchUnit"
          grep -q '^WantedBy=multi-user.target' "$fetchUnit"
          has "$fetchUnit" "RequiresMountsFor=/var/lib/proton-pass-cli"
          has "$fetchUnit" "RequiresMountsFor=/var/lib/proton-secrets-cache"
          hasNot "$fetchUnit" switch-to-configuration

          # The cache restore: before every normal service, no network.
          has "$restoreUnit" "ExecStart=$FETCH --manifest $MANIFEST restore"
          has "$restoreUnit" "DefaultDependencies=false"
          grep -q '^Before=.*sysinit.target' "$restoreUnit"
          grep -q '^After=.*local-fs.target' "$restoreUnit"
          # The owners must exist before the chown, and the host key must be there.
          grep -q '^After=.*systemd-sysusers.service userborn.service' "$restoreUnit"
          has "$restoreUnit" "RequiresMountsFor=/var/lib/proton-secrets-cache"
          has "$restoreUnit" "RequiresMountsFor=/var/lib/systemd"
          grep -q '^WantedBy=sysinit.target' "$restoreUnit"
          # A switch must not run it again.
          has "$restoreUnit" "X-RestartIfChanged=false"
          hasNot "$restoreUnit" network
          hasNot "$restoreUnit" tpm2
          # With a TPM key: after tpm2.target, never pulling it in — on a machine
          # without a TPM that holds sysinit.target for the device timeout.
          grep -q '^After=.*tpm2.target' "$restoreUnitTpm"
          hasNot "$restoreUnitTpm" '^Wants='
          hasNot "$restoreUnitTpm" '^Requires='

          # Activation: same names and order as before, the script behind them.
          test "$snippets" = "protonSecrets protonSecretsChown protonSecretsInstall protonSecretsNewGeneration"
          test "$usersDeps" = "protonSecretsInstall"
          grep -qF "$FETCH --manifest $MANIFEST activate || exit 1" <<<"$install"
          grep -qF 'IN_NIXOS_SYSTEMD_STAGE1' <<<"$install"
          grep -qF "$FETCH --manifest $MANIFEST mount || true" <<<"$newGeneration"
          grep -qF "$FETCH --manifest $MANIFEST chown || true" <<<"$chown"
          test "$chownDeps" = "users groups"

          # userborn: no activation snippets; the unit waits for the users and
          # still answers to the name the sysusers path used to have.
          test -z "$userbornSnippets"
          grep -q '^After=.*userborn.service' "$fetchUnitUserborn"
          test "$userbornAliases" = "proton-secrets-install.service"

          # The module's assertions: none fires for the configuration above, and
          # each one does for a configuration that breaks it.
          test "$assertionsOk" = "[]" || { echo "unexpected assertion: $assertionsOk"; exit 1; }
          for needle in '"nowhere\": set `reference`' '"sub/dir\": `name` must be a plain file name' \
            'restartMaxDelaySec must not be smaller' 'cannot be in restartUnits' 'fetchService.enable must stay on'; do
            grep -qF -- "$needle" <<<"$assertionsBroken" || { echo "assertion not raised: $needle"; echo "$assertionsBroken"; exit 1; }
          done
          test "$(jq length <<<"$assertionsBroken")" = 5

          bash ${t + "/scenarios.sh"}
          touch $out
        '';

      # ---- mailroom plugins (flakes/mailroom-plugins) ----
      # The catalogue mailroom reads, checked the way mailroom will judge it,
      # plus what only this flake can know:
      #   1. every manifest satisfies the rules of mailroomd's validator
      #      (tests/catalogue.jq mirrors them; tests/numbers.nix has the two
      #      about how a number is written, which jq cannot see and Nix can: a
      #      whole number written as a float, one beyond 2^53), and the
      #      document stays under mailroom's 512 KiB;
      #   2. every `attr` names a package of this flake;
      #   3. each package's share/mailroom-plugin/manifest.json IS its catalogue
      #      entry;
      #   4. the hand-written part of each `version` is what the package is
      #      built from. For a plugin whose app is a flake input, catalogue.nix
      #      reads the revision from flake.lock by itself; the upstream version
      #      is written by hand, and this check says what to write when the
      #      input's package has another one. For cobblemon-overlay it says
      #      when the counter has to go up. mailroom offers "Update" only when
      #      a version changes, so a stale one hides a new build from every
      #      installed plugin. (The last part of a version, ".<built>", is
      #      computed; `mailroom-plugins-versions` below tests what it follows.);
      #   5. no overlay was renamed or dropped (tests/released-overlays.json):
      #      an overlay's name is its identity in OBS, and mailroom deletes the
      #      operator's layout for a name that disappears;
      #   6. the rules of 1. report mistakes planted for them: the cases
      #      mailroom refuses and a looser rule would let through.
      mailroom-plugins-catalogue = let
        inherit (mailroom-plugins) byId packages;
        # tests/numbers.nix: the catalogue -> one line per number that is
        # written in a way mailroom refuses.
        numberProblems = import ./flakes/mailroom-plugins/tests/numbers.nix;
        # What the version of a plugin from a flake input is made of: the
        # version of the input's package, and the 7 characters of the revision
        # the input is evaluated at (null for one without a revision: a `path:`
        # override while developing).
        fromInput = input: package: {
          upstream = package.version;
          rev =
            if input ? rev
            then builtins.substring 0 7 input.rev
            else null;
        };
        # A catalogue with one mistake of each kind numbers.nix is there to
        # report, and beside each the nearest value that is sound: the rules
        # must report exactly the former (step 6).
        plantedNumbers = numberProblems {
          schema = 1;
          plugins.planted = {
            api = 1;
            port = 8081.0;
            overlays = [
              {
                name = "wide";
                width = 350.0;
                height = 475;
              }
            ];
            settings = [
              {
                key = "pastDefault";
                type = "number";
                default = 9007199254740993;
              }
              {
                key = "pastMin";
                type = "number";
                default = 0;
                min = -9007199254740993;
              }
              {
                key = "pastMax";
                type = "number";
                default = 0;
                max = 9007199254740993;
              }
              {
                key = "pastInside";
                type = "json";
                default = {list = [{number = 9007199254740993;}];};
              }
              # Sound: 2^53 itself, and a float of any size.
              {
                key = "sound";
                type = "number";
                default = 9007199254740992;
                min = -9007199254740992;
                max = 1.0e300;
              }
              {
                key = "soundInside";
                type = "json";
                default = {list = [9007199254740992 1.0e300];};
              }
            ];
          };
        };
      in
        pkgs.runCommand "mailroom-plugins-catalogue" {
          nativeBuildInputs = [pkgs.jq];
          # The flake OUTPUT, as `nix eval --json .#.mailroomPlugins` prints it.
          catalogue = builtins.toJSON self.mailroomPlugins;
          passAsFile = ["catalogue"];
          rules = ./flakes/mailroom-plugins/tests/catalogue.jq;
          numbers = builtins.toJSON (numberProblems self.mailroomPlugins);
          plantedNumbers = builtins.toJSON plantedNumbers;
          # id -> the built package's manifest, or null when no package of this
          # flake carries the entry's `attr`.
          manifests = builtins.toJSON (builtins.mapAttrs (_: manifest:
            if packages ? ${manifest.attr}
            then "${packages.${manifest.attr}}/share/mailroom-plugin/manifest.json"
            else null)
          self.mailroomPlugins.plugins);
          versions = builtins.toJSON {
            multichat = fromInput multichat multichat.packages.${system}.default;
            chat-cards = fromInput chat-cards chat-cards.packages.${system}.chat-cards;
          };
          # cobblemon-overlay lives in this repository: its version is the
          # package's plus a hand-kept counter, and plugins/cobblemon-overlay.nix
          # records what the counter was last raised for.
          cobblemon = builtins.toJSON {
            package = cobblemon-overlay.version;
            inherit (byId.cobblemon-overlay) released current;
          };
          # plugin id -> the overlay names its versions so far carried.
          releasedOverlays = ./flakes/mailroom-plugins/tests/released-overlays.json;
        } ''
          problems=0
          problem() {
            echo "mailroom-plugins-catalogue: $*" >&2
            problems=$((problems + 1))
          }

          # 1. mailroom's rules, and its size limit for the document.
          while IFS= read -r line; do
            problem "$line"
          done < <(jq -r -f "$rules" "$cataloguePath")
          while IFS= read -r line; do
            problem "$line"
          done < <(jq -r '.[]' <<<"$numbers")
          size=$(wc -c <"$cataloguePath")
          [ "$size" -le 524288 ] || problem "the catalogue is $size bytes as JSON, mailroom reads at most 524288"

          for id in $(jq -r '.plugins | keys[]' "$cataloguePath"); do
            attr=$(jq -r --arg id "$id" '.plugins[$id].attr' "$cataloguePath")
            manifest=$(jq -r --arg id "$id" '.[$id] // ""' <<<"$manifests")

            # 2. the package exists.
            if [ -z "$manifest" ]; then
              problem "$id: packages.${system} has no \"$attr\" (flakes/mailroom-plugins/default.nix builds one per catalogue entry)"
              continue
            fi

            # 3. the installed manifest is the catalogue entry.
            if ! jq -e --arg id "$id" --slurpfile built "$manifest" '.plugins[$id] == $built[0]' "$cataloguePath" >/dev/null; then
              problem "$id: $manifest differs from the catalogue entry"
            fi
          done

          # 4. versions. "<written>+<revision or counter>.<built>": the first
          # part is written by hand in catalogue.nix, the revision it reads
          # from flake.lock, the counter is written by hand, and the last part
          # it computes from the files the package is built from.
          # version_parts <version>: sets `written` and `middle`; fails for a
          # version of another shape.
          version_parts() {
            [[ "$1" =~ ^(.+)\+([0-9A-Za-z_-]+)\.[0-9a-f]{6}$ ]] || return 1
            written="''${BASH_REMATCH[1]}"
            middle="''${BASH_REMATCH[2]}"
          }
          for id in $(jq -r 'keys[]' <<<"$versions"); do
            have=$(jq -r --arg id "$id" '.plugins[$id].version' "$cataloguePath")
            upstream=$(jq -r --arg id "$id" '.[$id].upstream' <<<"$versions")
            rev=$(jq -r --arg id "$id" '.[$id].rev // ""' <<<"$versions")
            if ! version_parts "$have"; then
              problem "$id: version is \"$have\", not \"<upstream version>+<revision>.<built>\": write version = lockedVersion \"$id\" \"$upstream\"; in flakes/mailroom-plugins/catalogue.nix"
            elif [ "$written" != "$upstream" ]; then
              problem "$id: version is \"$have\" but the locked input's package is version \"$upstream\": write version = lockedVersion \"$id\" \"$upstream\"; in flakes/mailroom-plugins/catalogue.nix"
            elif [ "$middle" = unlocked ]; then
              problem "$id: flake.lock does not lock the input $id to a revision (a path: input?), so its version reads \"$have\": lock it to a revision before this is pushed"
            elif [ -z "$rev" ]; then
              echo "note: the $id input has no revision (a path: override?), the revision part of \"$have\" is not checked"
            elif [ "$middle" != "$rev" ]; then
              problem "$id: version is \"$have\" (the revision flake.lock holds), but the input is evaluated at revision $rev. With an --override-input that is expected, and the package is not what the catalogue says; without one, lockedVersion in flakes/mailroom-plugins/catalogue.nix reads the wrong lock node"
            fi
          done

          have=$(jq -r '.plugins["cobblemon-overlay"].version' "$cataloguePath")
          package=$(jq -r .package <<<"$cobblemon")
          if ! version_parts "$have" || [ "$written" != "$package" ] || ! [[ "$middle" =~ ^[1-9][0-9]*$ ]]; then
            problem "cobblemon-overlay: version is \"$have\", not \"$package+<counter>.<built>\" (the version of flakes/cobblemon-overlay/package.nix, a whole number, the part catalogue.nix computes): write version = countedVersion \"cobblemon-overlay\" \"$package+<counter>\" [../cobblemon-overlay/package.nix]; in flakes/mailroom-plugins/catalogue.nix"
          elif [ "$(jq -r .released.version <<<"$cobblemon")" != "$written+$middle" ]; then
            problem "cobblemon-overlay: catalogue.nix says \"$written+$middle\", \`released.version\` in flakes/mailroom-plugins/plugins/cobblemon-overlay.nix says \"$(jq -r .released.version <<<"$cobblemon")\": they move together"
          elif ! jq -e '.released.app == .current.app and .released.sprites == .current.sprites' <<<"$cobblemon" >/dev/null; then
            problem "cobblemon-overlay: flakes/cobblemon-overlay/app/src or sprites changed since \"$written+$middle\" was given. Raise the counter: write \"$package+$((middle + 1))\" for \"$written+$middle\" in flakes/mailroom-plugins/catalogue.nix, and in plugins/cobblemon-overlay.nix: released = { version = \"$package+$((middle + 1))\"; app = \"$(jq -r .current.app <<<"$cobblemon")\"; sprites = \"$(jq -r .current.sprites <<<"$cobblemon")\"; };"
          fi

          # 5. overlay names. mailroom keeps the operator's position, size and
          # visibility per overlay NAME; a name that is gone from a later
          # version takes that layout with it. Every name is therefore on
          # record, and a new one has to be recorded to be covered.
          while IFS= read -r line; do
            problem "$line"
          done < <(jq -r --slurpfile released "$releasedOverlays" '
            (.plugins | map_values([.overlays[]?.name?])) as $now
            | $released[0] as $then
            | (($now | keys) + ($then | keys) | unique)[] as $id
            | (($then[$id] // []) - ($now[$id] // []))[] as $gone
              | "\($id): the overlay \"\($gone)\" is gone (renamed or dropped). An overlay name is its identity in OBS: on update mailroom deletes the layout an operator gave it. Put the name back (change its label or path instead). If it is meant to go, delete it from flakes/mailroom-plugins/tests/released-overlays.json as well",
              (($now[$id] // []) - ($then[$id] // []))[] as $new
              | "\($id): the overlay \"\($new)\" is new: add it to flakes/mailroom-plugins/tests/released-overlays.json, so that a later rename is noticed"
          ' "$cataloguePath")

          # 6. the rules of step 1, against planted mistakes. A rule that is
          # looser than mailroom's shows only on the stream box, as a plugin
          # that is gone from the list, so the cases where a plausible rule
          # would be looser are pinned here: each "reported" value is one
          # mailroom's validator turns down, each "sound" one its neighbour
          # that mailroom takes.
          if ! jq -e '
            length == 6
            and any(.[]; startswith("planted: port is written with a decimal point"))
            and any(.[]; startswith("planted: overlay wide: width is written with a decimal point"))
            and any(.[]; startswith("planted: setting pastDefault: default is a whole number beyond 2^53"))
            and any(.[]; startswith("planted: setting pastMin: min is a whole number beyond 2^53"))
            and any(.[]; startswith("planted: setting pastMax: max is a whole number beyond 2^53"))
            and any(.[]; startswith("planted: setting pastInside: default holds a whole number beyond 2^53"))
          ' <<<"$plantedNumbers" >/dev/null; then
            problem "tests/numbers.nix does not report exactly the six planted mistakes. It says: $(jq -c . <<<"$plantedNumbers")"
          fi
          # with_default <jq expression>: the problems catalogue.jq has with
          # the catalogue when a plugin gains a json setting of that default,
          # without the ones the catalogue has by itself (step 1 said those).
          own="$(jq -r -f "$rules" "$cataloguePath")"
          with_default() {
            jq --argjson default "$(jq -n "$1")" '
              (.plugins | keys[0]) as $id
              | .plugins[$id].settings += [{key: "planted", label: "Planted", type: "json", default: $default, help: "",
                                            required: false, advanced: false, placeholder: "", options: null, min: null, max: null}]
            ' "$cataloguePath" | jq -r -f "$rules" | jq -R -r --arg own "$own" 'select(IN($own | split("\n")[]) | not)'
          }
          reported() {
            [ -n "$(with_default "$2")" ] || problem "tests/catalogue.jq lets through $1"
          }
          sound() {
            local said
            said="$(with_default "$2")"
            [ -z "$said" ] || problem "tests/catalogue.jq refuses $1: $said"
          }
          # mailroom measures a json default as Python writes it: every
          # character outside ASCII as an escape of 6 or 12 bytes.
          reported "a json default of 42 KiB as mailroom writes it (7000 times U+00E9, 14 KiB as UTF-8)" '{text: ("é" * 7000)}'
          reported "a json default of 36 KiB as mailroom writes it (3000 characters beyond U+FFFF, 12 KiB as UTF-8)" '{text: ("😀" * 3000)}'
          reported "a json default of 34 KiB as mailroom writes it (1820 times the float 1e15: 5 characters to jq, 18 to Python)" '[range(1820) | 1e15]'
          reported "a json default of 33 KiB of ASCII" '{text: ("x" * 33000)}'
          sound "a json default of 30 KiB as mailroom writes it (5000 times U+00E9)" '{text: ("é" * 5000)}'
          sound "a json default of 32 KiB of ASCII" '{text: ("x" * 32700)}'
          reported "a json default nested 33 deep" 'reduce range(33) as $i (0; [.])'
          sound "a json default nested 32 deep" 'reduce range(32) as $i (0; [.])'

          if [ "$problems" -gt 0 ]; then
            echo "mailroom-plugins-catalogue: $problems problem(s)" >&2
            exit 1
          fi
          jq -r '.plugins | to_entries[] | "ok   \(.key) \(.value.version) (\(.value.attr))"' "$cataloguePath"
          touch $out
        '';

      # The purity guard. `mailroomPlugins` must evaluate without nixpkgs or any
      # other input (see the output's comment), and the way to lose that is an
      # innocent edit to catalogue.nix: a `lib.` helper, an `import` of a file
      # that takes pkgs. So the file is evaluated ALONE here: copied out of the
      # tree, with an empty NIX_PATH, by a nix that has no store to fetch into
      # and no network to fetch from. The neighbours it gets are the files it
      # reads as bytes (`mailroomPluginSources` above: flake.lock for the
      # locked revisions, and the files it hashes into the versions), where
      # they are in the tree. `--strict --json` also refuses anything that is
      # not data (a function left in the result). The outcome must equal the
      # flake output.
      mailroom-plugins-pure =
        pkgs.runCommand "mailroom-plugins-pure" {
          nativeBuildInputs = [pkgs.jq];
          flakeOutput = builtins.toJSON self.mailroomPlugins;
          passAsFile = ["flakeOutput"];
        } ''
          cp -r ${mailroomPluginSources} alone
          chmod -R u+w alone
          export HOME="$TMPDIR/home" NIX_PATH=
          mkdir -p "$HOME"
          # By path, not through nativeBuildInputs: that would pull the `dev`
          # output of every nix library into the check for one program.
          ${pkgs.nix}/bin/nix-instantiate --eval --strict --json --store dummy:// \
            --option experimental-features "" alone/flakes/mailroom-plugins/catalogue.nix >alone.json
          jq -e '.schema == 1 and (.plugins | length) >= 1' alone.json >/dev/null
          if ! jq -e --slurpfile flake "$flakeOutputPath" '. == $flake[0]' alone.json >/dev/null; then
            echo "the mailroomPlugins output is not what catalogue.nix evaluates to on its own" >&2
            exit 1
          fi
          touch $out
        '';

      # What a version follows. mailroom offers "Update" for an installed
      # plugin only when its catalogue entry changed, so a version that stays
      # while the package changes hides the new build from every box that has
      # the plugin. tests/versions.sh changes, one at a time, each file and
      # each lock entry a plugin package is built from, in a copy of the files
      # the catalogue reads, and expects the versions of exactly the plugins
      # built from it to move: an entry point moves its plugin, the prelude
      # and nixpkgs move all of them, an input (and what it leads to in the
      # lock) moves the plugin that wraps it. Evaluated like the purity guard,
      # with no store and no network.
      mailroom-plugins-versions =
        pkgs.runCommand "mailroom-plugins-versions" {
          nativeBuildInputs = [pkgs.jq];
          NIX_INSTANTIATE = "${pkgs.nix}/bin/nix-instantiate";
        } ''
          export HOME="$TMPDIR/home" NIX_PATH=
          mkdir -p "$HOME"
          bash ${./flakes/mailroom-plugins/tests/versions.sh} ${mailroomPluginSources}
          touch $out
        '';

      # The prelude every entry point starts with (flakes/mailroom-plugins/lib.nix),
      # where the three real plugins cannot show it: what follows a body that
      # ends without `exec`ing a server (reported, exit status 78), and the two
      # steps of tests/contract.sh that keep an entry point from handling
      # SIGTERM itself, run against bodies that do. The bodies and the reasons
      # are in tests/prelude.nix; `.cases` is what tests/prelude.sh takes.
      mailroom-plugins-prelude = pkgs.callPackage ./flakes/mailroom-plugins/tests/prelude.nix {
        inherit (mailroom-plugins) mkPlugin;
      };

      # The three plugins, each driven through the contract on loopback.
      # multichat installs no SIGTERM handler in a minimal configuration, so
      # "ended" there means exit status 143; contract.sh accepts 0 and 143.
      # It refuses a Twitch secret while its three EventSub fields are empty,
      # so the generic run fills them in (tests/fixtures/multichat-contract-settings.json).
      #
      # Its Twitch refresh-token seed logic is a copy of the start script of
      # multichat's OWN NixOS module. MULTICHAT_UPSTREAM_START is that script,
      # rendered from the input's module for one channel with a seed file and a
      # stand-in for the app that records the seed it is handed; tests/multichat.sh
      # runs every case through both and compares what they leave behind, so a
      # change to the original fails this check instead of drifting unnoticed.
      mailroom-plugin-multichat-contract = mailroomPluginContract "multichat" {
        MULTICHAT_UPSTREAM_START = let
          stub = pkgs.writeShellScriptBin "multichat" ''
            printenv MULTICHAT_TWITCH_SEED_42 > "$STATE_DIRECTORY/exported" || true
          '';
          sys = nixpkgs.lib.nixosSystem {
            inherit system;
            modules = [
              multichat.nixosModules.default
              {
                boot.isContainer = true;
                system.stateVersion = "24.11";
                services.multichat = {
                  enable = true;
                  package = stub;
                  twitch.eventsub = {
                    clientId = "client-id";
                    clientSecretFile = "/unused/client-secret";
                    channels = [
                      {
                        login = "demo";
                        broadcasterId = "42";
                        refreshTokenFile = "/unused/refresh-token";
                      }
                    ];
                  };
                };
              }
            ];
          };
        in
          # (NixOS renders the path of a unit's `script` with a trailing space.)
          pkgs.lib.removeSuffix " " sys.config.systemd.services.multichat.serviceConfig.ExecStart;
      };
      # chat-cards refuses to start without a CardSight key unless mock mode is
      # on, so the generic run sets mock (tests/fixtures/chat-cards-contract-settings.json);
      # its own test covers the refusal and a start with a key.
      mailroom-plugin-chat-cards-contract = mailroomPluginContract "chat-cards" {};
      mailroom-plugin-cobblemon-overlay-contract = mailroomPluginContract "cobblemon-overlay" {};
    };

    # ---- Parameterized builders for downstream flakes that need custom config ----
    # e.g. inputs.antlers.lib.x86_64-linux.mkZedWrapper { ...zed settings... }
    #      inputs.antlers.lib.x86_64-linux.mkVibeWrapper { model = "opus"; ... }
    lib.${system} = {
      inherit mkZedWrapper mkVibeWrapper mkMoosefetch mkCalmanSony scripts;
      # Legal-doc builders: mkLegalDoc { src; } -> PDF derivation; docWizard -> create-doc/edit-doc;
      # thecompanyinc-style -> the canonical style derivation (its $out/tex on TEXINPUTS).
      inherit (legal) mkLegalDoc docWizard thecompanyinc-style;
    };

    # ---- Overlay so NixOS / home-manager configs can consume directly ----
    overlays.default = final: _prev:
      {
        antlers = final.callPackage ./flakes/antlers/package.nix {};
        antlers-zed-editor = (final.callPackage ./flakes/zed-editor/package.nix {}) {};
        plex-desktop-fixed = final.callPackage ./flakes/plex-desktop/package.nix {};
        lanserver = final.callPackage ./flakes/lanserver/package.nix {};
        vibe = (final.callPackage ./flakes/vibe/package.nix {}) {};
        vibe-server = final.callPackage ./flakes/vibe-server/package.nix {};
        unifi-protect-monitor = final.callPackage ./flakes/unifi-protect-monitor/package.nix {};
        unifi-protect-viewer = final.callPackage ./flakes/unifi-protect-monitor/viewer.nix {};
        cobblemon-overlay = final.callPackage ./flakes/cobblemon-overlay/package.nix {};
        fadein = final.callPackage ./flakes/fadein/package.nix {};
        moosefetch = (final.callPackage ./flakes/moosefetch/package.nix {}) {};
        moosewire = final.callPackage ./flakes/moosewire/package.nix {};
        moosebroom = final.callPackage ./flakes/moosebroom/package.nix {};
        proton-secrets = final.callPackage ./flakes/proton-secrets/package.nix {};
        calman-sony = (final.callPackage ./flakes/calman-sony/package.nix {}) {};
        thecompanyinc-style = (final.callPackage ./flakes/legal/package.nix {}).thecompanyinc-style;
        thecompanyinc-doc-wizard = (final.callPackage ./flakes/legal/package.nix {}).docWizard;
      }
      # This spread decides the overlay's attribute NAMES, and those must not
      # depend on the consumer's package set: nixpkgs' `callPackages` (read from
      # `final` OR `prev` — both close over the consumer's fixpoint for their
      # auto-args) has to call package.nix to learn the names, which forces that
      # fixpoint while it is still being built: an infinite recursion inside any
      # set the overlay is applied to (nixpkgs.overlays). So the names come from
      # antlers' own `scripts` (an independent fixpoint), and only the VALUES are
      # built against `final`, lazily, one shared callPackages result.
      // (let
        s = final.callPackages ./flakes/scripts/package.nix {};
      in
        pkgs.lib.genAttrs (builtins.attrNames scripts) (name: s.${name}));

    # ---- NixOS modules ----
    # inputs.antlers.nixosModules.{lanserver,vibe,vibe-server}
    #   vibe        → programs.vibe  (the `vibe` Claude Code launcher)
    #   vibe-server → services.vibe-server  (the browser session-manager web service)
    # Import both to run the service with sessions launched by the configured
    # `vibe`; each is independently usable.
    nixosModules = {
      lanserver = import ./flakes/lanserver/module.nix self;
      vibe = import ./flakes/vibe/module.nix self;
      vibe-server = import ./flakes/vibe-server/module.nix self;
      unifi-protect-monitor = import ./flakes/unifi-protect-monitor/module.nix self;
      # services.cobblemon-overlay — OBS stream overlays for The Cobblemon Initiative.
      cobblemon-overlay = import ./flakes/cobblemon-overlay/module.nix self;
      antlers-scripts = import ./flakes/scripts/module.nix "system";
      moosefetch = import ./flakes/moosefetch/module.nix "system";
      # services.proton-secrets — secrets from Proton Pass into a ramfs: at
      # activation, from a retrying boot-time unit, optionally from a sealed cache.
      proton-secrets = import ./flakes/proton-secrets/module.nix self;
      # services.calman-sony — background Windows VM running Calman Home for Sony.
      calman-sony = import ./flakes/calman-sony/module.nix self;
    };

    # home-manager variants (install into home.packages).
    homeManagerModules = {
      antlers-scripts = import ./flakes/scripts/module.nix "home";
      moosefetch = import ./flakes/moosefetch/module.nix "home";
      # programs.unifi-protect-viewer — the Wayland viewer with baked-in server/cameras defaults.
      unifi-protect-viewer = import ./flakes/unifi-protect-monitor/viewer-module.nix self;
      # programs.calman-sony — the seamless RemoteApp launcher for Calman Home for Sony.
      calman-sony = import ./flakes/calman-sony/home-module.nix self;
    };

    # ---- Explicit `nix run` targets ----
    apps.${system} =
      {
        zed-editor = {
          type = "app";
          program = "${zed-editor}/bin/zeditor";
        };
        antlers = {
          type = "app";
          program = "${antlers}/bin/antlers";
        };
        vibe = {
          type = "app";
          program = "${vibe}/bin/vibe";
        };
        moosefetch = {
          type = "app";
          program = "${moosefetch}/bin/moosefetch";
        };
        moosewire = {
          type = "app";
          program = "${moosewire}/bin/moosewire";
        };
        moosebroom = {
          type = "app";
          program = "${moosebroom}/bin/moosebroom";
        };
        calman-sony = {
          type = "app";
          program = "${calman-sony}/bin/calman-sony";
        };
        unifi-protect-viewer = {
          type = "app";
          program = "${unifi-protect-viewer}/bin/unifi-protect-viewer";
        };
        proton-secrets = {
          type = "app";
          program = "${proton-secrets}/bin/proton-secrets";
        };
        default = self.apps.${system}.zed-editor;
      }
      # one `nix run .#<name>` / `antlers run <name>` target per script
      // (pkgs.lib.mapAttrs (name: pkg: {
          type = "app";
          program = "${pkg}/bin/${name}";
        })
        scripts);

    # ---- Template registry: `nix flake init -t .#<name>` ----
    templates = import ./templates/templates.nix;

    # ---- Dev shell for working ON antlers itself ----
    devShells.${system}.default = import ./shell.nix {inherit pkgs;};

    # ---- Formatter: `nix fmt` ----
    formatter.${system} = pkgs.alejandra;
  };
}
