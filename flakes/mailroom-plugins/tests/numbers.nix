# numbers.nix: the rules of mailroom's validator that are about HOW a number
# is written, which jq cannot apply. A function, builtins only:
#
#   import ./numbers.nix <the catalogue> -> [ "<one line per problem>" ... ]
#
#   nix-instantiate --eval --strict --json -E \
#     'import ./flakes/mailroom-plugins/tests/numbers.nix (import ./flakes/mailroom-plugins/catalogue.nix)'
#
# tests/catalogue.jq holds every other rule. The `mailroom-plugins-catalogue`
# check of the root flake runs both, and runs this one against planted
# mistakes as well. Two rules live here:
#
#   - A whole number written with a decimal point (port = 8081.0). Nix prints
#     it as "8081.0"; mailroom reads a float and refuses it where a whole
#     number belongs (schema, api, port, an overlay's width and height). To
#     jq 8081.0 and 8081 are one number.
#   - A whole number beyond 2^53 as a setting's default, min or max, or
#     anywhere inside a json setting's default. mailroom refuses it
#     (`is_number` in pkgs/mailroomd/mailroomd/plugins.py, NUMBER_MAX): a
#     double does not hold it exactly, so a plugin written in JavaScript would
#     read another number. jq reads the literal as a double and cannot tell
#     2^53 + 1 from 2^53. (A FLOAT of that size is fine to mailroom, and to
#     this file. An overlay's x, y and scale are limited far below it by
#     catalogue.jq.)
#
# A value of another type altogether is catalogue.jq's to report: this file
# only ever looks at numbers, and never fails on a catalogue of another shape.
catalogue: let
  # 2^53: the whole numbers up to here are the ones a double holds exactly.
  limit = 9007199254740992;

  when = condition: line:
    if condition
    then [line]
    else [];
  attrsOr = value:
    if builtins.isAttrs value
    then value
    else {};
  # The entries of a list that are attribute sets; [] for anything else.
  entries = value:
    if builtins.isList value
    then builtins.filter builtins.isAttrs value
    else [];
  nameOf = value:
    if builtins.isString value
    then value
    else "?";

  decimal = what: value: when (builtins.isFloat value) "${what} is written with a decimal point: mailroom takes a whole number there";

  beyond = value: builtins.isInt value && (value > limit || value < -limit);
  # A whole number beyond 2^53 anywhere inside a JSON value.
  holds = value:
    if builtins.isAttrs value
    then builtins.any holds (builtins.attrValues value)
    else if builtins.isList value
    then builtins.any holds value
    else beyond value;
  refused = "a whole number beyond 2^53, which mailroom refuses (a double does not hold it exactly)";

  plugin = id: manifest:
    decimal "${id}: api" (manifest.api or null)
    ++ decimal "${id}: port" (manifest.port or null)
    ++ builtins.concatMap (overlay: let
      what = "${id}: overlay ${nameOf (overlay.name or null)}";
    in
      decimal "${what}: width" (overlay.width or null)
      ++ decimal "${what}: height" (overlay.height or null))
    (entries (manifest.overlays or null))
    ++ builtins.concatMap (setting: let
      what = "${id}: setting ${nameOf (setting.key or null)}";
    in
      when (beyond (setting.min or null)) "${what}: min is ${refused}"
      ++ when (beyond (setting.max or null)) "${what}: max is ${refused}"
      ++ when (holds (setting.default or null)) "${what}: default ${
        if beyond (setting.default or null)
        then "is"
        else "holds"
      } ${refused}")
    (entries (manifest.settings or null));

  plugins = attrsOr ((attrsOr catalogue).plugins or null);
in
  decimal "schema" ((attrsOr catalogue).schema or null)
  ++ builtins.concatMap (id:
    if builtins.isAttrs plugins.${id}
    then plugin id plugins.${id}
    else [])
  (builtins.attrNames plugins)
