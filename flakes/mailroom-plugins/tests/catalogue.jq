# catalogue.jq — the rules a mailroom plugin catalogue must satisfy, as a jq
# program: input the catalogue document (`nix eval --json .#.mailroomPlugins`),
# output one line per problem, nothing when it is sound.
#
#   nix eval --json .#.mailroomPlugins | jq -r -f flakes/mailroom-plugins/tests/catalogue.jq
#
# It mirrors mailroomd's `validate_catalogue` (pkgs/mailroomd/mailroomd/plugins.py:
# patterns, lengths, ranges, the six setting types), so a manifest mailroom
# would refuse fails `nix flake check` here first. It must never be LOOSER than
# mailroom: what passes here and fails there shows up as an unavailable plugin
# on the stream box. It is deliberately STRICTER where mailroom forgives
# quietly what is a mistake in this repository:
#   - a key mailroom does not know is a problem (mailroom drops it: a typo such
#     as "lanreason" would silently lose the text),
#   - a text mailroom would change is a problem: a control, format or
#     private-use character, a line separator (it strips them), white space at
#     either end (it trims it),
#   - a homepage that is not an https URL is a problem (mailroom drops it),
#   - a key mailroom would fill in is a problem when it is missing (a default,
#     a label, `advanced`, an overlay's position), and so are `options`, `min`
#     and `max` on a type that does not take them.
# It also checks what only matters across the catalogue: an entry's `id` is its
# attribute name, and no two plugins share a default port, a package or an
# overlay name (mailroom refuses to install the second of two that collide).
#
# Not covered here, and done by the `mailroom-plugins-catalogue` check of the
# root flake, which has Nix and the flake's inputs at hand:
#   - how a number is written: a whole number with a decimal point
#     (port = 8081.0), which mailroom refuses where a whole number belongs,
#     and a whole number beyond 2^53 in a setting's default, min or max, which
#     it refuses everywhere. To jq 8081.0 and 8081 are the same number, and so
#     are 2^53 and 2^53 + 1. Those two rules are tests/numbers.nix.
#   - whether a `version` matches what the package builds, whether a package
#     exists for every `attr`, and that no overlay was renamed.

def ID: "^[a-z0-9][a-z0-9-]{0,23}$";
def ATTR: "^[A-Za-z0-9][A-Za-z0-9._+-]{0,63}$";
def VERSION: "^[0-9A-Za-z.+_-]{1,32}$";
def HOMEPAGE: "^https://[^\\s\"'<>\\\\]{1,200}$";
def PATH: "^/[\\x21-\\x7e]{0,199}$";
def SETTING_KEY: "^[A-Za-z][A-Za-z0-9_]{0,39}$";
def SECRET_KEY: "^[a-z0-9][a-z0-9-]{0,39}$";
# mailroomd's SETTING_TYPES. (There is no "text": a long string is a string.)
def TYPES: ["string", "number", "boolean", "select", "list", "json"];
# Ids mailroom keeps for itself (RESERVED_IDS).
def RESERVED: ["purge"];
def SCENES: ["live", "low", "offline", "brb", "starting", "ending"];
# mailroomd's NOTIFY_EVENTS (pkgs/mailroomd/mailroomd/config.py).
def EVENTS: ["stream.started", "stream.stopped", "stream.state", "scene.changed", "ingest.online", "ingest.offline"];

def is_string: type == "string";
def is_bool: type == "boolean";
def is_number: type == "number";
def is_integer: type == "number" and . == floor;
def text($max): is_string and length >= 1 and length <= $max;
def optional_text($max): is_string and length <= $max;
def url_path: is_string and test(PATH) and (contains("\\") | not);
# one_of($list): the input is an element of the list.
def one_of($list): . as $v | any($list[]; . == $v);

# need(condition; message): the message when the condition does not hold.
def need(cond; $message): if cond then empty else $message end;

# unknown($known): a problem per key of the object that mailroom does not know.
def unknown($known): (keys - $known)[] | "has the key \"\(.)\", which mailroom does not know";

# Every string anywhere in the manifest, with a readable location.
def strings: paths(type == "string") as $p | {at: ($p | map(tostring) | join(".")), value: getpath($p)};

# json_size: the bytes of a JSON value the way MAILROOM counts them for a json
# setting (check_value: Python's json.dumps without spaces and with its
# default ensure_ascii), not the way jq writes it:
#   - every character outside ASCII is written as an escape there: 6 bytes
#     (\uXXXX), or 12 for one beyond U+FFFF (a surrogate pair). As UTF-8 those
#     are 2 to 4 bytes, so a text of 7000 times "é" is 14 KiB to jq and 42 KiB
#     to mailroom. (U+007F is an escape there too; jq 1.8 writes it as one
#     already, an older jq as the character.)
#   - jq and Python do not write every number alike (1e15 is "1E+15" to jq 1.8
#     and "1000000000000000.0" to Python). Python never needs more than 24
#     characters for a number mailroom takes, so each number counts as 24 here
#     when jq wrote it shorter: never under mailroom's count, and over it by
#     at most 23 bytes per number.
def json_size:
  (tojson | explode | map(if . > 65535 then 12 elif . > 126 then 6 else 1 end) | add)
  + ([.. | numbers | 24 - (tojson | length) | select(. > 0)] | add // 0);

# A default must be a value mailroom's check_value takes for the type. For
# json: at most 32 KiB as mailroom serialises it and nested at most 32 deep.
def default_fits($f):
  if $f.type == "string" then is_string and length <= 2000
  elif $f.type == "number" then
    is_number and ($f.min == null or . >= $f.min) and ($f.max == null or . <= $f.max)
  elif $f.type == "boolean" then is_bool
  elif $f.type == "select" then . as $v | is_string and any($f.options[]?; . == $v)
  elif $f.type == "list" then type == "array" and length <= 200 and all(.[]; is_string and length <= 500)
  elif $f.type == "json" then json_size <= 32768 and ([paths | length] | max // 0) <= 32
  else false end;

def setting_problems:
  need(type == "object"; "is not an object")
  // (
    unknown(["key", "label", "type", "default", "help", "required", "advanced", "placeholder", "options", "min", "max"]),
    need(.key | is_string and test(SETTING_KEY); "key must match \(SETTING_KEY)"),
    need(.label | text(80); "label must be 1 to 80 characters"),
    need(.type | one_of(TYPES); "type must be one of: \(TYPES | join(", "))"),
    need(.help | optional_text(600); "help must be a string of at most 600 characters"),
    need(.placeholder | optional_text(120); "placeholder must be a string of at most 120 characters"),
    need(.required | is_bool; "required must be true or false"),
    need(.advanced | is_bool; "advanced must be true or false"),
    need(.min == null or (.min | is_number); "min must be a number or null"),
    need(.max == null or (.max | is_number); "max must be a number or null"),
    need(.type == "number" or (.min == null and .max == null); "min and max belong to a number only"),
    need((.min | is_number | not) or (.max | is_number | not) or .min <= .max; "min is above max"),
    need(.type != "select" or (.options | type == "array" and length >= 1 and length <= 50 and all(.[]; text(80))
                               and (unique | length) == length);
      "a select needs options: 1 to 50 different strings of at most 80 characters"),
    need(.type == "select" or .options == null; "options belong to a select only"),
    need(has("default") and (. as $f | .default | default_fits($f)); "default does not fit the type (or its limits)")
  );

def secret_problems:
  need(type == "object"; "is not an object")
  // (
    unknown(["key", "label", "help", "required", "advanced"]),
    need(.key | is_string and test(SECRET_KEY); "key must match \(SECRET_KEY)"),
    need(.label | text(80); "label must be 1 to 80 characters"),
    need(.help | optional_text(600); "help must be a string of at most 600 characters"),
    need(.required | is_bool; "required must be true or false"),
    need(.advanced | is_bool; "advanced must be true or false")
  );

def overlay_problems:
  need(type == "object"; "is not an object")
  // (
    unknown(["name", "label", "path", "width", "height", "x", "y", "scale", "scenes", "visible"]),
    need(.name | is_string and test(ID); "name must match \(ID)"),
    need(.label | text(60); "label must be 1 to 60 characters"),
    need(.path | url_path; "path must match \(PATH) and hold no backslash"),
    need(.width | is_integer and . >= 1 and . <= 8192; "width must be a whole number from 1 to 8192"),
    need(.height | is_integer and . >= 1 and . <= 8192; "height must be a whole number from 1 to 8192"),
    need(.x | is_number and . >= -90000 and . <= 90000; "x must be a number within 90000 of 0"),
    need(.y | is_number and . >= -90000 and . <= 90000; "y must be a number within 90000 of 0"),
    need(.scale | is_number and . > 0 and . <= 100; "scale must be above 0 and at most 100"),
    need(.scenes | type == "array" and length >= 1 and (. - SCENES) == [] and (unique | length) == length;
      "scenes must be a non-empty list without repeats of: \(SCENES | join(", "))"),
    need(.visible | is_bool; "visible must be true or false")
  );

def webhook_problems:
  need(type == "object"; "is not an object")
  // (
    unknown(["path", "events"]),
    need(.path | url_path; "path must match \(PATH) and hold no backslash"),
    need((has("events") | not) or (.events | type == "array" and length >= 1 and (. - EVENTS) == []);
      "events must be a non-empty list of: \(EVENTS | join(", "))")
  );

def page_problems:
  need(type == "object"; "is not an object")
  // (
    unknown(["label", "path"]),
    need(.label | text(60); "label must be 1 to 60 characters"),
    need(.path | url_path; "path must match \(PATH) and hold no backslash")
  );

# list_problems(name; max; f): the list's own limit, then every entry's problems.
def list_problems($name; $max; f):
  if (.[$name] | type) != "array" then "\($name) must be a list"
  elif (.[$name] | length) > $max then "\($name) holds more than \($max) entries"
  else .[$name] | to_entries[] | "\($name)[\(.key)]: " + (.value | f)
  end;

def duplicates(f): [f] | group_by(.) | map(select(length > 1) | .[0]) | .[];

def plugin_problems($id):
  need(type == "object"; "is not an object")
  // (
    unknown(["id", "name", "summary", "description", "version", "homepage", "attr", "api", "port", "lan",
             "lanReason", "health", "settings", "secrets", "overlays", "webhooks", "pages"]),
    need($id | test(ID); "its attribute name must match \(ID)"),
    need($id | one_of(RESERVED) | not; "the id \"\($id)\" is reserved by mailroom"),
    need(.id == $id; "id must be its attribute name, \"\($id)\""),
    need(.name | text(60); "name must be 1 to 60 characters"),
    need(.summary | text(120); "summary must be 1 to 120 characters"),
    need(.description | text(2000); "description must be 1 to 2000 characters"),
    need(.version | is_string and test(VERSION); "version must match \(VERSION)"),
    need(.homepage | is_string and test(HOMEPAGE); "homepage must match \(HOMEPAGE)"),
    need(.attr | is_string and test(ATTR); "attr must match \(ATTR)"),
    need(.api == 1; "api must be 1"),
    need(.port | is_integer and . >= 1024 and . <= 65535; "port must be a whole number from 1024 to 65535"),
    need(.lan | is_bool; "lan must be true or false"),
    need(.lanReason | text(200); "lanReason must be 1 to 200 characters"),
    need(.health | type == "object" and (keys == ["path"]) and (.path | url_path); "health must be {path}, a path that matches \(PATH)"),
    list_problems("settings"; 64; setting_problems),
    list_problems("secrets"; 32; secret_problems),
    list_problems("overlays"; 16; overlay_problems),
    list_problems("webhooks"; 4; webhook_problems),
    # mailroom names a plugin's webhook targets plugin-<id>, plugin-<id>_2, ...
    # and a target's name is at most 32 characters.
    need((.webhooks | type != "array" or length <= 1) or ($id | length) <= 23;
      "with more than one webhook the id must be at most 23 characters"),
    list_problems("pages"; 16; page_problems),
    (duplicates(.settings[]?.key?) | "settings: the key \"\(.)\" appears twice"),
    (duplicates(.secrets[]?.key?) | "secrets: the key \"\(.)\" appears twice"),
    (duplicates(.overlays[]?.name?) | "overlays: the name \"\(.)\" appears twice"),
    (strings | select(.value | test("[\\p{Cc}\\p{Cf}\\p{Co}\\p{Zl}\\p{Zp}]"))
      | "\(.at) holds a control, format or private-use character or a line separator, which mailroom strips"),
    (strings | select(.value | test("^\\s|\\s$")) | "\(.at) starts or ends with white space, which mailroom trims")
  );

if type != "object" then "the catalogue is not an object"
elif .schema != 1 then "schema must be 1"
elif (.plugins | type) != "object" then "plugins must be an object"
else
  ((keys - ["schema", "plugins"])[] | "the catalogue has the key \"\(.)\", which mailroom does not know"),
  need((.plugins | length) <= 64; "more than 64 plugins"),
  (.plugins | to_entries[] | "\(.key): " + (.key as $id | .value | plugin_problems($id))),
  (duplicates(.plugins[].port?) | "the port \(.) is the default of two plugins"),
  (duplicates(.plugins[].attr?) | "the package \"\(.)\" is the attr of two plugins"),
  (duplicates(.plugins[].overlays[]?.name?) | "the overlay name \"\(.)\" is used by two plugins")
end
