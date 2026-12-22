---
title: Before you start
nav_order: 2
---

# Before you start

Do these once. They take about five minutes.

## 1. Back up the SD card

Copy the whole card (or at least `Native Instruments/`) to your Mac. The mods only add files to the Custom Resources folder, but a backup is always worth having.

## 2. Let Maschine export its own files

The installer patches *your* copy of Maschine's scripts, so it needs them on the card:

**Settings → System → Advanced → Custom Resources → EXPORT**

This writes `Native Instruments/Maschine Resources/Built-in/3.7.3` to the card. Do it again after a Maschine update.

## 3. Choose how the installer reaches the Maschine

**Over Wi-Fi (recommended, needed for the Mac app and the MiniFreak capture):**

1. On the Maschine+, enable SSH: **Settings → System**.
2. On the Mac, check that `ssh root@maschine-plus.local` connects, and install your key so no password is asked each time:

   ```bash
   ssh-copy-id root@maschine-plus.local
   ```

   (No key yet? `ssh-keygen -t ed25519` first.)

**Or with the SD card in the Mac:** take the card out (Maschine off), put it in the Mac and use `--card`:

```bash
./install.sh export --card            # finds the card under /Volumes
./install.sh export --card /Volumes/MYCARD
```

## 4. Install

```bash
./install.sh export                    # over Wi-Fi to maschine-plus.local
./install.sh export --ssh root@192.168.1.50   # another address
./install.sh export panels --dry-run   # check everything, change nothing
```

The installer tells you which files it patched and checks every copied file. Then on the Maschine+:

**Settings → System → Advanced → Custom Resources: on, then RELOAD.**

## Updating and removing

- **Update:** download the new version and run the same `./install.sh` command again.
- **Remove:** delete the files from `Native Instruments/Maschine Resources/Custom/3.7.3` (or switch Custom Resources off). The panels installer keeps your previous `PanelPage.lua/.txt` in `Maschine Resources/Backups`.
- **After a Maschine update:** do step 2 again, then run the installer again. If a patch no longer fits the new version, the installer stops without changing anything; check for a new release of this project.
