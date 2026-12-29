## plex-backup — snapshot Plex identity + databases to the NAS backup share.
## Host-specific values are overridable via env vars (DEFAULT == current value).
## NOTE: writeShellApplication injects shebang + "set -euo pipefail"; do not add them.

PLEX_DATA_DIR="${PLEX_DATA_DIR:-/var/lib/plex}"
PMS="$PLEX_DATA_DIR/Plex Media Server"
DB_DIR="$PMS/Plug-in Support/Databases"
BACKUP="${BACKUP_DIR:-/mnt/backup}"
AUTO_DIR="$BACKUP/automated"
RETENTION="${PLEX_RETENTION:-7}"

DATABASES=(
  "${PLEX_PRIMARY_DB:-com.plexapp.plugins.library.db}"
  "${PLEX_BLOBS_DB:-com.plexapp.plugins.library.blobs.db}"
)

if ! mountpoint -q "$BACKUP"; then
  echo "plex-backup: backup share $BACKUP is not mounted; aborting." >&2
  exit 1
fi

mkdir -p "$AUTO_DIR"

# Clear staging dirs left behind by a previously interrupted run. The leading
# dot keeps them out of the 'nixos-plex-*' snapshot namespace regardless.
rm -rf "$AUTO_DIR"/.nixos-plex-*.partial

# 1. Preferences.xml -> share root, written atomically (temp + rename).
prefs_present=0
if [ -f "$PMS/Preferences.xml" ]; then
  tmp="$(mktemp "$BACKUP/.Preferences.xml.XXXXXX")"
  cp -f "$PMS/Preferences.xml" "$tmp"
  mv -f "$tmp" "$BACKUP/Preferences.xml"
  prefs_present=1
  echo "plex-backup: saved Preferences.xml"
else
  echo "plex-backup: WARNING Preferences.xml not found under $PMS" >&2
fi

# 2. Consistent + verified SQLite snapshot of the databases (safe while Plex
#    is running, since .backup reads committed WAL pages).
stamp="$(date +%Y%m%d-%H%M%S)"
dest="$AUTO_DIR/nixos-plex-$stamp"
staging="$AUTO_DIR/.nixos-plex-$stamp.partial"
rm -rf "$staging"
mkdir -p "$staging"

# Prints "ok" when every ordinary table is healthy, else what is wrong.
# Table by table on purpose, because stock sqlite3 lacks two things that only
# Plex's own SQLite has, and a plain `PRAGMA quick_check;` needs both, so it
# fails on a healthy database:
#   - the "collating" tokenizer of the search tables. Those are virtual tables and
#     are skipped; their data lives in ordinary shadow tables, checked like the rest.
#   - the sort orders (e.g. "icu_root") of some indexes. quick_check cannot open
#     such a table, so every row of it is read instead. That finds damaged table
#     pages; the table's indexes stay unchecked (they can be rebuilt from it).
check_db() {
  local tables check scan result
  tables="$(sqlite3 "$1" "SELECT 'PRAGMA quick_check(' || quote(name) || ');' || char(9) || 'SELECT * FROM \"' || replace(name, '\"', '\"\"') || '\" NOT INDEXED;' FROM sqlite_schema WHERE type = 'table' AND sql NOT LIKE 'CREATE VIRTUAL TABLE%';")" || return 1
  if [ -z "$tables" ]; then
    echo "no tables found"
    return 1
  fi
  while IFS=$'\t' read -r check scan; do
    result="$(sqlite3 -bail "$1" "$check" 2>&1)" || true
    case "$result" in
      ok) ;;
      *"no such collation sequence"*) sqlite3 -bail "$1" "$scan" >/dev/null || return 1 ;;
      *)
        echo "$check $result"
        return 1
        ;;
    esac
  done <<<"$tables"
  echo "ok"
}

expected=0
saved=0
for db in "${DATABASES[@]}"; do
  [ -f "$DB_DIR/$db" ] || continue
  expected=$((expected + 1))

  if ! sqlite3 "$DB_DIR/$db" ".backup '$staging/$db'"; then
    echo "plex-backup: ERROR sqlite .backup of $db failed" >&2
    continue
  fi

  check="$(check_db "$staging/$db" 2>&1 || echo 'check-failed')"
  if [ "$check" != "ok" ]; then
    echo "plex-backup: ERROR integrity check of $db snapshot failed: $check" >&2
    continue
  fi

  saved=$((saved + 1))
done

# A database present on disk that we could not back up means this snapshot is
# incomplete: discard it and fail loudly so the timer/journal shows the error
# rather than rotating a good snapshot out in favour of a broken one.
if [ "$saved" -lt "$expected" ]; then
  echo "plex-backup: ERROR only $saved of $expected database(s) backed up; discarding snapshot." >&2
  rm -rf "$staging"
  exit 1
fi

if [ "$expected" -gt 0 ]; then
  # Keep a copy of Preferences.xml inside the snapshot so it is self-contained
  # (identity + databases from one backup run).
  if [ -f "$PMS/Preferences.xml" ]; then
    cp -f "$PMS/Preferences.xml" "$staging/Preferences.xml"
  fi
  mv -f "$staging" "$dest"
  echo "plex-backup: wrote snapshot $dest ($saved database(s))"
else
  rm -rf "$staging"
  echo "plex-backup: no databases found under $DB_DIR (nothing to snapshot)." >&2
  if [ "$prefs_present" -eq 0 ]; then
    echo "plex-backup: ERROR nothing was backed up (no Preferences.xml, no databases)." >&2
    exit 1
  fi
fi

# 3. Retention — keep only the newest $RETENTION completed snapshots.
mapfile -t snapshots < <(find "$AUTO_DIR" -mindepth 1 -maxdepth 1 -type d -name 'nixos-plex-*' ! -name '*.partial' | sort)
total=${#snapshots[@]}
if [ "$total" -gt "$RETENTION" ]; then
  prune=$((total - RETENTION))
  for ((i = 0; i < prune; i++)); do
    echo "plex-backup: pruning old snapshot ${snapshots[i]}"
    rm -rf "${snapshots[i]}"
  done
fi

echo "plex-backup: done."
