# Maschine+ Mods

Ableton export, MiniFreak capture and instrument panels for the **Maschine+** in standalone mode (Maschine 3.7.3,
Custom Resources).

- **Ableton Export**: File → EXPORT → ABLETON turns the open project into an Ableton Live set. **Massive, FM8, Monark
  and all Reaktor instruments open in Live with exactly the sound you made on the Maschine.** Also kits as Drum Racks,
  scenes, notes, CC data, effects and audio renders. A Mac app fetches it over Wi-Fi or from the SD card.
- **MiniFreak Capture**: an ARTURIA button on the rename screen reads the current sound of a USB-connected Arturia
  MiniFreak; the export makes it a MiniFreak V track with exactly that sound.
- **Instrument Panels**: hardware-style panels for 12 instruments (Monark, Prism, Massive, FM8, …), an add-on to the
  CreativeCave PANEL page.

**Documentation: https://kosheqi.github.io/maschine-plus-mods/**

```bash
./install.sh export          # Ableton export + MiniFreak capture
./install.sh panels          # instrument panels
./install.sh --help
```

No Native Instruments files are included: the installer patches your Maschine's own copy. Community project, not
affiliated with Native Instruments, inMusic, Arturia or Ableton. MIT License; see [THIRD_PARTY.md](THIRD_PARTY.md).
