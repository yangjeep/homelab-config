#!/bin/sh
# Take a consistent copy of TREK's live SQLite database so the TrueNAS pull
# never copies a half-written travel.db. Runs nightly via trek-snapshot.timer.
set -eu

SRC="${TREK_DB:-/home/yangjeep/data/trek/data/travel.db}"
DEST_DIR="${TREK_SNAPSHOT_DIR:-/home/yangjeep/data/trek/snapshot}"

if [ ! -f "$SRC" ]; then
  echo "trek-snapshot: $SRC not found" >&2
  exit 1
fi

mkdir -p "$DEST_DIR"
TMP="$DEST_DIR/travel.db.tmp"
rm -f "$TMP"

sqlite3 "$SRC" ".backup '$TMP'"
RESULT="$(sqlite3 "$TMP" 'PRAGMA integrity_check;')"
if [ "$RESULT" != "ok" ]; then
  echo "trek-snapshot: integrity_check failed: $RESULT" >&2
  rm -f "$TMP"
  exit 1
fi

mv -f "$TMP" "$DEST_DIR/travel.db"
echo "trek-snapshot: wrote $DEST_DIR/travel.db"
