---
title: MiniFreak Capture
nav_order: 4
---

# MiniFreak Capture (ARTURIA button)

Play an Arturia **MiniFreak** from the Maschine+, tweak its sound as much as you like, and get exactly that sound back in Ableton as a **MiniFreak V** track, without saving presets or making backups.

## How it works

The Maschine+ reads the MiniFreak's current sound over USB (the same connection MiniFreak V uses), converts it to a MiniFreak V state and keeps it on the SD card under the name you give the group. The Ableton export then gives that group a MiniFreak V track with the sound and the group's notes.

## Install

```bash
./install.sh export        # over SSH: it offers to install the MiniFreak USB rule
```

The capture needs one system file on the Maschine, a USB permission rule so Maschine may open the MiniFreak. It can only be installed over SSH; the installer asks before doing it. A Maschine firmware update removes it: run the installer again then (it tells you when the rule is missing).

## Use

1. Connect the MiniFreak to the Maschine+'s **USB host port** (rear). Route a sound's MIDI output to it and record your part.
2. Tweak the MiniFreak until it sounds right.
3. Open the group's rename screen and press **ARTURIA** (button 1). It reads the current sound and puts the preset's name into the text field. Change the name if you like.
4. Press **ENTER**. The sound is stored as `Native Instruments/Maschine 3/MiniFreak Sounds/<Project>/<Group name>.state`. **CANCEL** discards it.
5. Export as usual. The group gets a **MiniFreak V** track with your notes and the captured sound.

## Good to know

- ARTURIA captures what the MiniFreak plays **at that moment**, including unsaved tweaks. Press it while the sound is still loaded.
- The capture stays on the card: you can export days later, without the synth connected.
- It is found by the **group's name**. If you rename the group later, capture again under the new name.
- Capturing again under the same name replaces the earlier capture.
- If the recorded MIDI sits on a sound that also plays the sampled recording (you sampled into the same sound), the export uses those notes for MiniFreak V and leaves out that sound's out-of-tune sampler track.
- The MiniFreak's analog output is usually louder than MiniFreak V, especially next to a normalized recording. Adjust the track volume in Live.

## Compatibility

Made with MiniFreak firmware 5 (3424-byte presets). The conversion to MiniFreak V was learned from 264 presets and matches 99.2 % of all parameter values exactly (the rest within 0.001). Another firmware may change the format; then the capture fails or some parameters come out wrong. Please open an issue with your firmware version.

## Errors

| Message | Fix |
|---|---|
| *Reading the MiniFreak failed: … error 13 … permission denied* | The USB rule is missing: `./install.sh export` over SSH and answer *y*. |
| *No MiniFreak on the Maschine's USB port* | Check the USB cable and that it's on the host port; switch the MiniFreak on before pressing ARTURIA. |
| *Converting the sound failed* | Probably another MiniFreak firmware; please open an issue with the firmware version. |
