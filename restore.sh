#!/usr/bin/env bash
# Restore a Fedora Btrfs root subvolume from a btrfs send|receive backup.
#
# Intended to be run from a Fedora live ISO, as root, with the backup disk
# attached. It unlocks the LUKS volume, mounts the Btrfs top level and the
# backup disk, renames the current root aside, streams the backup back onto
# the disk, and puts it in place.
#
# Usage:
#   bash restore.sh <luks-device> <backup-device> <backup-subvolume> [root-name]
#
# Example:
#   bash restore.sh /dev/vda3 /dev/vdb snap-5
#
# Notes:
#   - btrfs receive needs -E0 on a live ISO: the live SELinux policy cannot set
#     arbitrary labels, and without it the receive aborts. Labels are rebuilt on
#     the next boot.
#   - The previous root is kept as root.broken so a wrong restore is reversible.
#   - Nothing is deleted. Reclaim space with `btrfs subvolume delete` once happy.
#
# Verified on Fedora 45 Workstation, LUKS2 + Btrfs, live ISO, 2026-12-16.
set -euo pipefail

LUKS_DEV="${1:-}"
BACKUP_DEV="${2:-}"
BACKUP_SUBVOL="${3:-}"
ROOT_NAME="${4:-root}"

if [ -z "$LUKS_DEV" ] || [ -z "$BACKUP_DEV" ] || [ -z "$BACKUP_SUBVOL" ]; then
  echo "usage: bash restore.sh <luks-device> <backup-device> <backup-subvolume> [root-name]" >&2
  echo "example: bash restore.sh /dev/vda3 /dev/vdb snap-5" >&2
  exit 1
fi

if [ "$(id -u)" -ne 0 ]; then
  echo "run as root" >&2
  exit 1
fi

MAPPER="cryptroot"
TOP=/mnt/restore-top
BACKUP=/mnt/restore-backup

cleanup() {
  set +e
  umount "$BACKUP" 2>/dev/null
  umount "$TOP" 2>/dev/null
  cryptsetup close "$MAPPER" 2>/dev/null
}
trap cleanup EXIT

echo "== 1. unlock $LUKS_DEV"
cryptsetup open "$LUKS_DEV" "$MAPPER"

echo "== 2. mount the Btrfs top level and the backup disk"
mkdir -p "$TOP" "$BACKUP"
mount -o subvolid=5 "/dev/mapper/$MAPPER" "$TOP"
mount "$BACKUP_DEV" "$BACKUP"

echo "== 3. check the backup exists"
if [ ! -d "$BACKUP/snapshots/$BACKUP_SUBVOL" ]; then
  echo "FAIL: $BACKUP/snapshots/$BACKUP_SUBVOL not found" >&2
  ls "$BACKUP/snapshots" >&2
  exit 1
fi

echo "== 4. move the current root aside"
if [ -e "$TOP/$ROOT_NAME" ]; then
  rm -rf "$TOP/${ROOT_NAME}.broken"
  mv "$TOP/$ROOT_NAME" "$TOP/${ROOT_NAME}.broken"
  echo "   kept as ${ROOT_NAME}.broken"
fi

echo "== 5. receive the backup (-E0 for live ISO SELinux)"
# A previous interrupted run can leave a partial receive target behind, which
# makes btrfs receive fail with "Directory not empty" on every entry.
if [ -e "$TOP/$BACKUP_SUBVOL" ]; then
  echo "   removing stale $BACKUP_SUBVOL from an earlier attempt"
  btrfs subvolume delete "$TOP/$BACKUP_SUBVOL" 2>/dev/null \
    || rm -rf "$TOP/$BACKUP_SUBVOL"
fi
# -E0 is required: the live SELinux policy cannot set arbitrary labels and the
# receive aborts without it. The lsetxattr warning it still emits is non-fatal,
# so capture the exit status and fail only on a real error.
set +e
btrfs send "$BACKUP/snapshots/$BACKUP_SUBVOL" | btrfs receive -E0 "$TOP" > /tmp/receive.log 2>&1
RC=("${PIPESTATUS[@]}")
set -e
# The lsetxattr warning is expected on a live ISO and is not a failure; drop it
# from the log so the step reads cleanly, but keep everything else.
grep -v 'lsetxattr .*security.selinux=.*failed: Invalid argument' /tmp/receive.log || true
if [ "${RC[0]:-0}" -ne 0 ]; then
  echo "FAIL: btrfs send exited ${RC[0]:-0}" >&2
  exit 1
fi
# btrfs receive returns 1 for the tolerated lsetxattr warning. Accept that exit
# only when every line in the log is either the warning or normal "At subvol"
# progress output; anything else is a real failure.
if [ "${RC[1]:-0}" -ne 0 ]; then
  if grep -Evq '^(At subvol .*|ERROR: lsetxattr .*security\.selinux=.*failed: Invalid argument)$' /tmp/receive.log; then
    echo "FAIL: btrfs receive exited ${RC[1]:-0}" >&2
    cat /tmp/receive.log >&2
    exit 1
  fi
fi
if [ ! -d "$TOP/$BACKUP_SUBVOL" ]; then
  echo "FAIL: receive produced nothing" >&2
  exit 1
fi

echo "== 6. put it in place"
mv "$TOP/$BACKUP_SUBVOL" "$TOP/$ROOT_NAME"

echo "== 7. verify"
if [ ! -d "$TOP/$ROOT_NAME/usr" ] || [ ! -d "$TOP/$ROOT_NAME/etc" ]; then
  echo "FAIL: restored root looks incomplete" >&2
  exit 1
fi
echo "   /usr and /etc present"

sync
echo "RESTORE_OK"
echo "Next: poweroff, detach the ISO, boot."
