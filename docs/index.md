---
title: Home
nav_order: 1
---

# Maschine+ Mods

Three additions for the **Maschine+ in standalone mode** (Maschine 3.7.3), built on its *Custom Resources* feature:

| | What it does |
|---|---|
| [**Ableton Export**](ableton-export.md) | **File → EXPORT → ABLETON** turns the open project into an Ableton Live set. **Massive, FM8, Monark and every Reaktor instrument open in Live with exactly the sound you made on the Maschine.** Also groups, sounds, kits as Drum Racks, scenes as clips, notes, mod wheel/CC data, effects, plus an audio render of every sound. A small Mac app fetches it over Wi-Fi or from the SD card. |
| [**MiniFreak Capture**](minifreak.md) | An **ARTURIA** button on the Maschine's rename screen reads the sound currently on an Arturia MiniFreak connected over USB (your tweaks included). The Ableton export turns that group into a **MiniFreak V** track with exactly that sound. |
| [**Instrument Panels**](panels.md) | Hardware-style panels on the Maschine+ displays for 12 instruments (Monark, Prism, Massive, FM8, Carbon 2, Lazerbass, Retro Machines, Feel It, Newscool, Space Drone, Kontakt and Massive "live" panels), with envelope and LFO displays. An add-on to the CreativeCave PANEL page. |

![Massive and FM8 panels](images/panel-massive-fm8.png)

## Quick start

1. [Prepare your Maschine+](setup.md) (Custom Resources, a copy of Maschine's own files, SSH or the SD card).
2. Download this project (green **Code** button → *Download ZIP*, or `git clone`).
3. On your Mac, in the project folder:

   ```bash
   ./install.sh export          # Ableton export + MiniFreak capture
   ./install.sh panels          # instrument panels (CreativeCave PANEL page needed first)
   ```

4. On the Maschine+: **Settings → System → Advanced → Custom Resources → RELOAD**.

## How it stays safe

- **No Native Instruments files are shipped.** The installer reads *your* Maschine's own files and applies small patches to them. If another mod already changed one of them, the patch goes on top of that version, and if it doesn't fit, nothing is changed.
- Everything lives in the Custom Resources folder on the SD card. Switching Custom Resources off brings back the stock Maschine.
- Exports only write to their own folders; your projects are never changed.

## Requirements

- Maschine+ with Maschine 3.7.3 (NativeOS 2.4), Custom Resources available under Settings → System → Advanced
- A Mac (installer and Ableton app; the export itself runs on the Maschine)
- Ableton Live 12 for the exported sets; the plug-ins you used installed on the Mac (Massive, FM8, MiniFreak V, …)
- For MiniFreak capture: an Arturia MiniFreak (firmware 5) on the Maschine's USB host port, and MiniFreak V on the Mac

This is a community project, not affiliated with Native Instruments, inMusic, Arturia or Ableton. Use at your own risk and back up your SD card first.
