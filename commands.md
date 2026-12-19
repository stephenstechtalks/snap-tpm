# Command list — TPM PIN Unlock and Snapshot Recovery on Fedora 45

Every command in the video, in order. Run them on a stock Fedora 45 Workstation install with LUKS2, Btrfs on LUKS, Secure Boot, a TPM 2.0 device, and a second disk for backups.

Your device names and UUIDs will differ. Check them with `lsblk` and `blkid` before substituting.

---

## Part 1 — Check what you have

```bash
lsblk -o NAME,FSTYPE,SIZE,MOUNTPOINTS
sudo cat /etc/crypttab
sudo cryptsetup luksDump /dev/vda3 | head -4
```

---

## Part 2 — TPM PIN unlock

```bash
systemd-cryptenroll --tpm2-device=list
sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 --tpm2-with-pin=yes /dev/vda3
sudo systemd-cryptenroll /dev/vda3
```

Edit `/etc/crypttab` and append `,tpm2-device=auto` to the options field:

```bash
sudo nano /etc/crypttab
sudo cat /etc/crypttab
```

Rebuild the initramfs:

```bash
sudo dracut -f
sudo lsinitrd /boot/initramfs-$(uname -r).img | grep -c tpm2
```

Reboot and enter your PIN:

```bash
reboot
```

---

## Part 3 — Snapper and btrfs-assistant

```bash
sudo dnf install -y snapper btrfs-assistant
sudo snapper --config=root create-config /
sudo btrfs subvolume delete /.snapshots
sudo mount -o subvolid=5 /dev/mapper/luks-19262c30-d8e2-4344-9c83-a8475fbcc67b /mnt
sudo btrfs subvolume create /mnt/.snapshots
sudo umount /mnt
sudo cp -a /etc/fstab /etc/fstab.bak-snapper
sudo nano /etc/fstab
```

Add this line after the `/home` line, substituting your own UUID:

```
UUID=fa281f4b-8681-4108-82be-4ab98679e0b9 /.snapshots btrfs subvol=.snapshots,compress=zstd:1,x-systemd.device-timeout=0 0 0
```

```bash
sudo mkdir -p /.snapshots
sudo chmod 750 /.snapshots
sudo systemctl daemon-reload
sudo mount -a
sudo restorecon -Rv /.snapshots
sudo findmnt --verify --verbose
```

Turn off timeline snapshots and take a baseline:

```bash
sudo snapper -c root set-config TIMELINE_CREATE=no
sudo snapper -c root create --description "baseline - fresh snapper install"
sudo snapper -c root list
```

---

## Part 4 — Back up before you break it

```bash
sudo mkfs.btrfs -L BACKUP /dev/vdb
sudo mkdir -p /mnt/backup
sudo mount /dev/vdb /mnt/backup
sudo btrfs subvolume create /mnt/backup/snapshots
```

Persist the mount:

```bash
echo "UUID=$(sudo blkid -s UUID -o value /dev/vdb) /mnt/backup btrfs defaults 0 0" | sudo tee -a /etc/fstab
sudo systemctl daemon-reload
sudo findmnt --verify --verbose
```

Snapshot and send it:

```bash
sudo snapper -c root create -p --description "before backup demo"
curl -O https://raw.githubusercontent.com/stephenstechtalks/snap-tpm/main/backup.sh
sudo bash backup.sh /mnt/backup
```

The script picks the newest snapshot, streams it to `/mnt/backup/snapshots`, names it `snap-N`, and verifies `/usr` and `/etc` came across. It ends with `BACKUP_OK`.

To do the same by hand:

```bash
sudo btrfs send /.snapshots/2/snapshot | sudo btrfs receive /mnt/backup/snapshots
sudo mv /mnt/backup/snapshots/snapshot /mnt/backup/snapshots/snap-2
sudo btrfs subvolume list /mnt/backup
sudo btrfs filesystem du -s /mnt/backup/snapshots/snap-2
```

Browse and restore single files with the GUI:

```bash
btrfs-assistant
```

---

## Part 5 — Break it

```bash
sudo rm -rf /etc/pam.d
sudo su -
reboot
```

The PIN unlocks the disk, then the boot hangs before GDM.

A bad kernel update is already covered: Fedora keeps multiple kernels in the GRUB menu.

---

## Part 6 — Restore from a live ISO

In virt-manager, shut the guest down, then **Add Hardware → Storage → CD-ROM** and attach the Fedora 45 Workstation ISO. Set the boot order so the CD-ROM comes first, and start the guest.

In the live desktop, open a terminal:

```bash
sudo -i
curl -O https://raw.githubusercontent.com/stephenstechtalks/snap-tpm/main/restore.sh
bash restore.sh /dev/vda3 /dev/vdb snap-2
```

Expected output:

```
== 1. unlock /dev/vda3
== 2. mount the Btrfs top level and the backup disk
== 3. check the backup exists
== 4. move the current root aside
   kept as root.broken
== 5. receive the backup (-E0 for live ISO SELinux)
At subvol /mnt/restore-backup/snapshots/snap-2
At subvol snap-2
== 6. put it in place
== 7. verify
   /usr and /etc present
RESTORE_OK
```

Two details worth knowing:

- `btrfs receive -E0` still prints an `lsetxattr ... security.selinux ... Invalid argument` warning and exits 1. That is expected on a live ISO: the live SELinux policy cannot set arbitrary labels, and labels are rebuilt on the next boot. The script filters the warning and accepts that exit code, failing only on anything else.
- If a previous run was interrupted, step 5 removes the stale `snap-2` first and prints `removing stale snap-2 from an earlier attempt`. The script is safe to re-run.

Then:

```bash
poweroff
```

Back in virt-manager, remove the CD-ROM device or clear its media, then start the guest. It boots to GDM.

---

## Incremental backup, for later

With `N` as the parent snapshot and `M` as the new one:

```bash
sudo btrfs send -p /.snapshots/N/snapshot /.snapshots/M/snapshot | sudo btrfs receive /mnt/backup/snapshots
sudo mv /mnt/backup/snapshots/snapshot /mnt/backup/snapshots/snap-M
sudo btrfs subvolume list /mnt/backup
sudo btrfs filesystem du -s /mnt/backup/snapshots/snap-N /mnt/backup/snapshots/snap-M
```

`btrfs receive` names the destination after the source subvolume's basename. Snapper names every snapshot `snapshot`, so rename each one after receiving or the next receive collides.

---

## Licence

MIT. Use them, change them, no attribution needed.
