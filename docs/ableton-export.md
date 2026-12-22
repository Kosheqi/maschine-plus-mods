---
title: Ableton Export
nav_order: 3
---

# Ableton Export

Turn a Maschine+ project into an Ableton Live set, on the Maschine itself.

## Your plug-ins come along, with every setting
{: .highlight }

The export doesn't just copy notes: **Massive, FM8 and every Reaktor instrument open in Live as the same plug-in, with exactly the
sound you dialled in on the Maschine.** Every knob and every tweak, no preset needed. The full plug-in state is read from the
saved project.

| On the Maschine | In Live |
|---|---|
| **Massive** | Massive with your sound |
| **FM8** | FM8 with your sound |
| **Monark, Prism, Carbon 2, Lazerbass, Retro Machines, Space Drone, …** (all Reaktor instruments) | Reaktor 6 with the instrument loaded and all its settings |
| **Raum, Replika, Solid Bus Comp, FM8 FX, Reaktor FX** (effect plug-ins) | The same plug-in with its settings |
| Maschine's own effects (EQ, compressor, reverb, delay, …) | The closest Live device, settings translated |
| **Arturia MiniFreak** (hardware, via the [ARTURIA button](minifreak.md)) | MiniFreak V with the captured sound |

**Save the project before exporting**: the settings come from the saved file. The plug-ins have to be installed on
the Mac. Other plug-ins, such as Kontakt, and Maschine's internal synths get a MIDI track with your notes plus an
exact audio render of the sound.

## Install

```bash
./install.sh export
ableton-export/mac-app/build.sh        # builds "Maschine to Ableton.app" into /Applications
```

## Use

1. **Save the project** on the Maschine (plug-in settings are read from the saved file).
2. **File → EXPORT → ABLETON.** The screen shows the progress. Maschine also renders every sound to audio; this takes a few seconds per scene.
3. On the Mac, open **Maschine to Ableton**. It copies new exports to
   `~/Music/Ableton/User Library/Live Sets/Maschine Exports/<Project> Project/` and opens the newest one in Live:
   - **from the SD card**, when the Maschine+ card is in the Mac (no setup needed), or
   - **over Wi-Fi**, with SSH enabled on the Maschine+ (see [Before you start](setup.md)).

Without the app: the set is on the SD card under `Ableton Exports/<Project> Project/`. That folder is complete
(samples and renders inside), so you can also copy it to the Mac yourself and open the `.als` in Live. The app adds
skipping of exports you already have, the Live Backups below, and a warning when the project changed after its export.

Next to the set, `export-log.txt` lists what happened to every sound.

## What ends up in Live

| Maschine | Live |
|---|---|
| Group | Group track, with its colour |
| Sound with a plug-in (Massive, FM8, Reaktor instruments such as Monark) | MIDI track with the same plug-in and **all its settings** ([see above](#your-plug-ins-come-along-with-every-setting)) |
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
