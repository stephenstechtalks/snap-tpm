#!/usr/bin/env bash
# Back up a Fedora Btrfs root snapshot to a separate disk with btrfs send.
#
# Run on the live system, as root, with the backup disk attached and mounted.
# It picks the newest Snapper snapshot of root, streams it to the backup disk,
# and names it snap-<N> so a second run does not collide.
#
# Usage:
#   bash backup.sh <backup-mountpoint> [snapshot-number]
#
# Example:
#   bash backup.sh /mnt/backup
#   bash backup.sh /mnt/backup 5
#
# Notes:
#   - The snapshot must exist first: snapper -c root create -p -d "before backup"
#   - btrfs send streams the whole subvolume, so this is a full copy, not an
#     incremental one. Incremental sends need a parent on the receiving side.
#   - The backup disk must be a separate device. A snapshot on the system disk
#     is not a backup against losing that disk.
#   - Nothing is deleted on the source. The snapshot stays in /.snapshots.
#
# Verified on Fedora 45 Workstation, LUKS2 + Btrfs, 2026-12-16.
set -euo pipefail

BACKUP_MNT="${1:-}"
SNAP_NUM="${2:-}"

if [ -z "$BACKUP_MNT" ]; then
  echo "usage: bash backup.sh <backup-mountpoint> [snapshot-number]" >&2
  echo "example: bash backup.sh /mnt/backup" >&2
  exit 1
fi

if [ "$(id -u)" -ne 0 ]; then
  echo "run as root" >&2
  exit 1
fi

DEST="$BACKUP_MNT/snapshots"
SOURCE_ROOT=/.snapshots

echo "== 1. check the backup disk is mounted"
if ! mountpoint -q "$BACKUP_MNT"; then
  echo "FAIL: $BACKUP_MNT is not a mountpoint" >&2
  exit 1
fi
if [ ! -d "$DEST" ]; then
  echo "FAIL: $DEST does not exist — create it with: btrfs subvolume create $DEST" >&2
  exit 1
fi

echo "== 2. pick the snapshot"
if [ -z "$SNAP_NUM" ]; then
  SNAP_NUM="$(ls -1 "$SOURCE_ROOT" 2>/dev/null | grep -E '^[0-9]+$' | sort -n | tail -1)"
  if [ -z "$SNAP_NUM" ]; then
    echo "FAIL: no snapshots found — create one with: snapper -c root create -p -d before-backup" >&2
    exit 1
  fi
  echo "   newest snapshot: $SNAP_NUM"
fi

SNAP_PATH="$SOURCE_ROOT/$SNAP_NUM/snapshot"
if [ ! -d "$SNAP_PATH" ]; then
  echo "FAIL: $SNAP_PATH not found" >&2
  snapper -c root list >&2
  exit 1
fi

echo "== 3. check the destination is free"
TARGET="$DEST/snap-$SNAP_NUM"
if [ -e "$TARGET" ]; then
  echo "FAIL: $TARGET already exists — delete it or pick another snapshot" >&2
  exit 1
fi

echo "== 4. send snapshot $SNAP_NUM to $DEST"
btrfs send "$SNAP_PATH" | btrfs receive "$DEST"

if [ ! -d "$DEST/snapshot" ]; then
  echo "FAIL: receive produced nothing" >&2
  exit 1
fi

echo "== 5. name it snap-$SNAP_NUM"
mv "$DEST/snapshot" "$TARGET"

echo "== 6. verify"
if [ ! -d "$TARGET/usr" ] || [ ! -d "$TARGET/etc" ]; then
  echo "FAIL: backup looks incomplete" >&2
  exit 1
fi
echo "   /usr and /etc present"

sync
btrfs filesystem du -s "$TARGET"
echo "BACKUP_OK"
echo "Next: restore.sh $TARGET on a live ISO if you ever need it."
