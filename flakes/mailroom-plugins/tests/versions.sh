#!/usr/bin/env bash
# versions.sh: what a plugin's catalogue version FOLLOWS.
#
# mailroom offers "Update" for an installed plugin only when the plugin's
# entry in the list differs from the manifest it installed, and "Install"
# refuses a plugin that is installed already. A build that changed nothing in
# the manifest is therefore seen only through `version`: one that stays while
# the package changes hides the new build from every box that has the plugin.
# So catalogue.nix ends every version in a part it computes from what the
# package is built from (`built` there). This script changes those things one
# at a time, in a copy of the files the catalogue reads, and expects the
# versions of exactly the plugins built from the changed thing to move:
#
#   plugins/<id>.nix (the entry point)             that plugin
#   lib.nix (mkPlugin, the prelude), default.nix   every plugin
#   what flake.lock pins for nixpkgs               every plugin
#   what it pins for an app's input, and for       the plugin that wraps the
#     anything that input leads to in the lock       app (the input's name is
#                                                    the plugin's id)
#   flakes/cobblemon-overlay/package.nix           cobblemon-overlay
#   catalogue.nix itself, outside an entry         none (mailroom compares the
#                                                    whole entry, not the file)
#
#   versions.sh <antlers tree>
#
# The catalogue is evaluated the way the `mailroom-plugins-pure` check of the
# root flake evaluates it: alone, by a nix with no store and no network. That
# check and `mailroom-plugins-versions`, which runs this script, get a tree of
# the files in READS and nothing else, so a file the catalogue comes to read
# has to be added here and to `mailroomPluginSources` in the root flake.nix.
#
# Needs bash, coreutils, jq and nix-instantiate on PATH (NIX_INSTANTIATE names
# another one). Nothing in <antlers tree> is changed: every case works on a
# new copy.
#
# Not covered, because no version follows it: the lines of the root flake.nix
# that build `pkgs` and hand the apps to default.nix, and the directories
# flakes/cobblemon-overlay/app/src and sprites, which the hand-kept counter of
# cobblemon-overlay's version is for (the `mailroom-plugins-catalogue` check
# says when it has to go up).
# shellcheck disable=SC2016  # jq filters are single-quoted so that jq, not the shell, reads their $variables
set -euo pipefail

tree="${1:?usage: versions.sh <antlers tree>}"
tree="${tree%/}"
nix_instantiate="${NIX_INSTANTIATE:-nix-instantiate}"

# The files catalogue.nix reads: `mailroomPluginSources` of the root flake.nix.
READS=(
  flake.lock
  flakes/mailroom-plugins/catalogue.nix
  flakes/mailroom-plugins/lib.nix
  flakes/mailroom-plugins/default.nix
  flakes/mailroom-plugins/plugins
  flakes/cobblemon-overlay/package.nix
)

say() { printf '%s\n' "$*"; }
fail() {
  say "FAILED: $*" >&2
  exit 1
}

work="$(mktemp -d "${TMPDIR:-/tmp}/mailroom-plugin-versions.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
copy="$work/tree"

# fresh: a new, writable copy of the files in READS at $copy.
fresh() {
  local path
  rm -rf -- "$copy"
  for path in "${READS[@]}"; do
    [ -e "$tree/$path" ] || fail "$tree/$path is not there"
    mkdir -p "$copy/$(dirname "$path")"
    cp -r -- "$tree/$path" "$copy/$path"
  done
  chmod -R u+w "$copy"
}

# versions: {"<id>": "<version>", ...} of the copy, on one line.
versions() {
  "$nix_instantiate" --eval --strict --json --store dummy:// --option experimental-features "" \
    "$copy/flakes/mailroom-plugins/catalogue.nix" | jq -c -S '.plugins | map_values(.version)'
}

# moved <before> <after>: the ids whose version differs, sorted, space separated.
moved() {
  jq -r -n --argjson before "$1" --argjson after "$2" '
    [($before + $after | keys[]) | select($before[.] != $after[.])] | join(" ")'
}

# expect <what was changed> <before> <the ids that must move>: evaluates the
# copy and compares.
expect() {
  local what="$1" before="$2" want="$3" after got
  after="$(versions)" || fail "the catalogue does not evaluate after a change to $what"
  got="$(moved "$before" "$after")"
  [ "$got" = "$want" ] \
    || fail "a change to $what moved the versions of [$got], expected [$want] (before: $before, after: $after)"
  say "ok   a change to $what moves: ${got:-no version}"
}

# append <file of the copy>: one more line at its end, a comment.
append() { printf '# one more line\n' >>"$copy/$1"; }

# lock <jq arguments...>: rewrites the copy's flake.lock.
lock() {
  jq "$@" "$copy/flake.lock" >"$copy/flake.lock.new"
  mv -f -- "$copy/flake.lock.new" "$copy/flake.lock"
}

fresh
base="$(versions)" || fail "the catalogue does not evaluate from a copy of the files in READS alone"
all="$(jq -r 'keys | join(" ")' <<<"$base")"
[ -n "$all" ] || fail "the catalogue lists no plugin"

# The shape: what mailroom takes for a version (at most 32 characters), ending
# in the computed part.
jq -e 'all(.[]; test("^[0-9A-Za-z._+-]{1,32}$") and test("\\+[0-9A-Za-z_-]+\\.[0-9a-f]{6}$"))' <<<"$base" >/dev/null \
  || fail "a version is not \"<written>+<revision or counter>.<6 hex characters>\" within 32 characters: $base"
say "ok   versions: $base"

# Nothing changed: the same versions (the computed part is a function of the
# files, not of the run).
expect "nothing" "$base" ""

# An entry point: its plugin, and no other.
for id in $all; do
  [ -f "$copy/flakes/mailroom-plugins/plugins/$id.nix" ] \
    || fail "the plugin $id has no flakes/mailroom-plugins/plugins/$id.nix: its version cannot follow its entry point"
  fresh
  append "flakes/mailroom-plugins/plugins/$id.nix"
  expect "plugins/$id.nix" "$base" "$id"
done

# What every plugin is built from.
for file in lib.nix default.nix; do
  fresh
  append "flakes/mailroom-plugins/$file"
  expect "$file" "$base" "$all"
done
fresh
lock '.nodes[.nodes[.root].inputs.nixpkgs].locked.narHash = "sha256-changed"'
expect "what flake.lock pins for nixpkgs" "$base" "$all"

# An app's input: the plugin of that name. First the content alone (the same
# revision, as a `path:` lock while developing would have it), then the
# revision, then something the input leads to in the lock.
for input in $(jq -r '.nodes[.root].inputs | keys[] | select(. != "nixpkgs")' "$copy/flake.lock"); do
  want=""
  if jq -e --arg id "$input" 'has($id)' <<<"$base" >/dev/null; then
    want="$input"
  fi
  fresh
  lock --arg input "$input" '.nodes[.nodes[.root].inputs[$input]].locked.narHash = "sha256-changed"'
  expect "the content flake.lock pins for the input $input" "$base" "$want"
  fresh
  lock --arg input "$input" '.nodes[.nodes[.root].inputs[$input]].locked.rev = "0123456789abcdef0123456789abcdef01234567"'
  expect "the revision flake.lock pins for the input $input" "$base" "$want"
  fresh
  lock --arg input "$input" '
    .nodes[.nodes[.root].inputs[$input]].inputs.further = "further-node"
    | .nodes["further-node"] = {locked: {narHash: "sha256-one", path: "/further", type: "path"}}'
  with_further="$(versions)" || fail "the catalogue does not evaluate with an input of the input $input in the lock"
  lock '.nodes["further-node"].locked.narHash = "sha256-two"'
  expect "what flake.lock pins for an input of the input $input" "$with_further" "$want"
done

# cobblemon-overlay's app is in this repository: its package.nix builds the
# sprites the plugin serves.
if jq -e 'has("cobblemon-overlay")' <<<"$base" >/dev/null; then
  fresh
  append flakes/cobblemon-overlay/package.nix
  expect "flakes/cobblemon-overlay/package.nix" "$base" "cobblemon-overlay"
fi

# The catalogue file itself is not part of any version: a change inside an
# entry changes that entry, which is what mailroom compares.
fresh
append flakes/mailroom-plugins/catalogue.nix
expect "catalogue.nix outside an entry" "$base" ""

say "ok   every version follows what its plugin package is built from"
