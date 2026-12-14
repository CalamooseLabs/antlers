# The mailroom plugins: the catalogue (pure data) and the package behind each
# of its entries.
#
#   import ./flakes/mailroom-plugins { lib; pkgs; multichatSrc; chatCardsPkg; cobblemonOverlay; }
#     -> { catalogue; packages; mkPlugin; }
#
#   catalogue   ./catalogue.nix as it is. The root flake does NOT take it from
#               here for its `mailroomPlugins` output: it imports the file
#               directly, so that reading the list never evaluates this file's
#               arguments (pkgs: nixpkgs would be fetched). It is repeated here
#               for the checks, which have pkgs anyway.
#   packages    { <catalogue attr> = <plugin package>; }, to be merged into
#               `packages.<system>`. The names come from the catalogue's `attr`,
#               so the list mailroom reads and the package it then builds
#               cannot name different things.
#   mkPlugin    ./lib.nix, for a plugin that is defined elsewhere.
#
# The arguments are the three apps, built against the caller's package set:
#   multichatSrc      the multichat package: its share/multichat holds main.ts and src/
#   chatCardsPkg      the chat-cards package (bin/chat-cards)
#   cobblemonOverlay  packages.cobblemon-overlay: its version and `passthru.sprites`
#                     are used, the compiled binary is not
{
  lib,
  pkgs,
  multichatSrc,
  chatCardsPkg,
  cobblemonOverlay,
}: let
  catalogue = import ./catalogue.nix;
  mkPlugin = pkgs.callPackage ./lib.nix {};

  # One plugin: its file under ./plugins, called with mkPlugin, its manifest
  # and the app it wraps.
  plugin = id: file: args:
    pkgs.callPackage file ({
        inherit mkPlugin;
        manifest = catalogue.plugins.${id};
      }
      // args);

  byId = {
    multichat = plugin "multichat" ./plugins/multichat.nix {inherit multichatSrc;};
    chat-cards = plugin "chat-cards" ./plugins/chat-cards.nix {inherit chatCardsPkg;};
    cobblemon-overlay = plugin "cobblemon-overlay" ./plugins/cobblemon-overlay.nix {inherit cobblemonOverlay;};
  };
in {
  inherit catalogue mkPlugin byId;
  packages = lib.mapAttrs' (id: drv: lib.nameValuePair catalogue.plugins.${id}.attr drv) byId;
}
