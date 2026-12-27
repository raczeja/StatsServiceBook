# Router settings backup and restore

Polish version: [README.pl.md](README.pl.md)

Everything lives on the USB disk in `/mnt/sda5/router-restore`, so it survives a failed upgrade. A second copy is on the computer in `J:\router-backup`.

Run the commands in PowerShell on the computer.

## Before an upgrade

1. Back up and check the router:

   ```
   ssh root@192.168.1.1 pre-sysupgrade
   ```

   The last line must be `OK`. On `STOP`, do not upgrade; the reason is printed above it.

2. Run `J:\router-backup\pull-backups.cmd` on the computer.
3. Upgrade from LuCI (Attended Sysupgrade). Leave **keep settings** ticked and do not cut the power.

## After an upgrade

Wait about 5 minutes, then check:

```
ssh root@192.168.1.1 router-check
```

`WYNIK: OK` means you are done. If there are `BŁĄD` (error) lines, continue below.

## When something failed

Preview, changes nothing:

```
ssh -t root@192.168.1.1 sh /mnt/sda5/router-restore/restore.sh
```

Restore:

```
ssh -t root@192.168.1.1 sh /mnt/sda5/router-restore/restore.sh --apply
```

The script restores packages, disks, Samba, MiniDLNA, nlbwmon, cron and Strava. It asks separately about network, Wi-Fi, firewall and the password. Answer `tak` (yes) to restore them, then reboot the router. It is safe to run more than once. Replaced files are kept in `router-restore/before-restore-...`.

### The router lost all settings

1. Connect the computer with a cable. The router is at `192.168.1.1` with an empty password.
2. If SSH warns that the router's key changed, that is expected after losing the settings. Remove the old entry: `ssh-keygen -R 192.168.1.1`.
3. Set a password and the internet connection in LuCI (http://192.168.1.1).
4. Run the restore as above.

### `/mnt/sda5` is missing

Log in (`ssh root@192.168.1.1`) and mount the disk by UUID:

```
block info
mkdir -p /mnt/sda5
mount -t ext4 "$(block info | grep 481d50d2-70d7-ce9a-8f50-1cbf3177c3b7 | cut -d: -f1)" /mnt/sda5
sh /mnt/sda5/router-restore/restore.sh
```

If there is no `block` command or the disk is not listed, the system lacks USB support. Connect the internet, install it, and mount again:

```
apk update
apk add block-mount kmod-usb3 kmod-usb-storage kmod-usb-storage-uas kmod-fs-ext4 kmod-fs-exfat
```

On older OpenWrt versions use `opkg update` and `opkg install` instead.

### The USB disk is dead

Use the copy from the computer. It restores the settings but not the Strava data, which exists only on the disk.

```
scp -r J:\router-backup\router-restore root@192.168.1.1:/tmp/
ssh -t root@192.168.1.1 sh /tmp/router-restore/restore.sh
```

## Good to know

- A backup runs every day at 3:30. By hand: `ssh root@192.168.1.1 sh /mnt/sda5/router-restore/backup.sh`. Log of the nightly run: `/tmp/router-backup.log`.
- A backup with something missing is named `SUSPECT-...` and is not used by default. If the change was intended, run `backup.sh --accept`.
- To use another backup: `restore.sh --archive /mnt/sda5/router-restore/backups/NAME.tgz`.
- Old backups are never deleted. Each takes about 0.6 MB.
- Backups contain passwords, keys and the Strava cookie. The `sda5` share has no password, so anyone on the home network can read them. Do not send them to anyone or add them to git.
- Do not add `/mnt/...` paths to `/etc/sysupgrade.conf`. The disk's data does not fit in the router's memory, which most likely broke the upgrade on 2026-12-27.
- The system log is written to `/mnt/sda5/logs/syslog.log`. It is rotated monthly and the last 12 archives are kept.
- `setup.sh` installs the two commands, the nightly job and the log setup. `test-router.sh` tests backup and restore in a temporary folder.
