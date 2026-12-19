# snap-tpm

Assets for the Stephen's Tech Talks video **TPM PIN Unlock and Snapshot Recovery on Fedora 45**.

Every command in the video was run on a stock Fedora 45 Workstation install with LUKS2, Btrfs on LUKS, Secure Boot, and a TPM 2.0 device.

## Files

| File | Purpose |
|---|---|
| `backup.sh` | Sends the newest Snapper snapshot of root to a separate disk with `btrfs send` |
| `restore.sh` | Restores a Btrfs root subvolume from that backup, run from a live ISO |
| `commands.md` | Every command in the video, in order, for following along |

## Raw URLs

```
https://raw.githubusercontent.com/stephenstechtalks/snap-tpm/main/backup.sh
https://raw.githubusercontent.com/stephenstechtalks/snap-tpm/main/restore.sh
https://raw.githubusercontent.com/stephenstechtalks/snap-tpm/main/commands.md
```

## backup.sh

Run on the live system, as root, with the backup disk mounted at `/mnt/backup` and a `snapshots` subvolume on it:

```
bash backup.sh /mnt/backup
bash backup.sh /mnt/backup 5
```

It checks the backup disk is mounted, picks the newest snapshot (or the number you pass), refuses to overwrite an existing `snap-N`, streams the subvolume with `btrfs send`, names it `snap-N`, and checks `/usr` and `/etc` came across. It prints `BACKUP_OK` on success.

The script does not format anything. Create the filesystem and the `snapshots` subvolume yourself, once:

```
mkfs.btrfs -L BACKUP /dev/vdb
mount /dev/vdb /mnt/backup
btrfs subvolume create /mnt/backup/snapshots
```

## restore.sh

Run from a Fedora live ISO, as root, with the backup disk attached:

```
bash restore.sh /dev/vda3 /dev/vdb snap-5
```

It unlocks the LUKS volume, mounts the Btrfs top level and the backup disk, renames the current root to `root.broken`, streams the backup back with `btrfs receive -E0`, puts it in place, and checks `/usr` and `/etc` came back. It prints `RESTORE_OK` on success.

`-E0` is required: the live SELinux policy cannot set arbitrary labels, and without it the receive aborts. Labels are rebuilt on the next boot.

## Caveats

- `restore.sh` keeps the previous root as `root.broken`. Delete it with `btrfs subvolume delete` once the restore is confirmed good.
- `btrfs receive` names the destination after the source subvolume's basename. Snapper names every snapshot `snapshot`, so both scripts rename after receiving or a second receive collides.
- `backup.sh` sends whole subvolumes, not incrementals. Incremental sends need a parent on the receiving side; `commands.md` shows the manual form.
- A snapshot on the system disk is not a backup against losing that disk. The backup disk has to be separate storage.

## Licence

MIT. Use them, change them, no attribution needed.
