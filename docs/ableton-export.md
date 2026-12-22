---
title: Ableton Export
nav_order: 3
---

# Ableton Export

Turn a Maschine+ project into an Ableton Live set, on the Maschine itself.

## Install

```bash
./install.sh export
ableton-export/mac-app/build.sh        # builds "Maschine to Ableton.app" into /Applications
```

## Use

1. **Save the project** on the Maschine (plug-in settings are read from the saved file).
2. **File → EXPORT → ABLETON.** The screen shows the progress. Maschine also renders every sound to audio; this takes a few seconds per scene.
3. On the Mac, open **Maschine to Ableton**. It copies new exports over Wi-Fi to
   `~/Music/Ableton/User Library/Live Sets/Maschine Exports/<Project> Project/` and opens the newest one in Live.

The set is also on the SD card under `Ableton Exports/<Project> Project/`, with an `export-log.txt` that lists what happened to every sound.

## What ends up in Live

| Maschine | Live |
|---|---|
| Group | Group track, with its colour |
| Sound with a plug-in (Massive, FM8, Reaktor, Monark, …) | MIDI track with the same plug-in and **all its settings** (the full plug-in state from the saved project, so your tweaks come along) |
| Sampler sound | Simpler with the sample, root key, envelope and play range |
| Kit (several one-shot sounds) | Drum Rack, one pad per sound |
| Multi-zone sampler | Sampler |
| Audio sound | Audio track |
| Every sound | An extra audio track with Maschine's own render, as a reference or to bounce in place |
| Scenes | Clips in the session view, one scene per Maschine scene |
| Notes | Notes with velocity and length |
| Recorded mod wheel / CC data | Clip envelopes on the track's MIDI controllers |
| Insert effects | The closest Live devices (EQ, compressor, reverb, delay, …) |
| Mute, tempo, colours | Same in Live |

Samples are copied into the project folder, so the set is self-contained.

Not exported: Maschine's parameter automation lanes, and plug-ins that don't exist on the Mac (Live shows them as missing).

## Working back and forth

The Mac app assumes you move **one copy** between the two: Live → Maschine → tweak → Live.

- When you run the app and the set on the Mac was **saved in Live** since the last fetch, the new Maschine export replaces it and your Live version goes to `Maschine Exports/Live Backups/<Project> <date time>/`. Nothing is lost.
- A set you never saved in Live is simply replaced (the old copy goes to the Trash).
- If you saved the project on the Maschine *after* exporting, the app warns you: export again to get those changes.

**Send to Maschine** in the app sends a Live set's clips back to the Maschine (experimental).

## Extras on the File page

- **EXPORT → SAMPLES**: finds the open project's missing samples on the card; **FIX** relinks them (the project is backed up first, to `Native Instruments/Relink Backups`).
- **PROJECTS**: lists every project on the card, not only the recent ones.

## Tips

- **Sampling a synth you played from Maschine:** focus an *empty* sound before sampling. If the recording goes into the sound that holds the MIDI, its notes also replay the recording transposed.
- If something looks wrong, open `export-log.txt` next to the set; it lists each sound and what it became.
