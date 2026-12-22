---
title: Instrument Panels
nav_order: 5
---

# Instrument Panels

Hardware-style panels for 12 instruments on the Maschine+ displays: labelled knobs and faders on pages that follow the instrument's own sections, live value boxes, and envelope, filter and LFO displays that move with the parameters.

![Monark](images/panel-monark.png)

## Instruments

| Panel | Pages |
|---|---|
| **Monark** | Oscillators, filter, envelopes, LFO, … |
| **Prism** | Its own sections |
| **Massive** | Macro, Osc 1/2, Osc 3, Filter, Env, FX/Mod, Master |
| **FM8** | Easy, Env, LFO/Morph, Arp/Tune, Drive, Mod FX, Dly/Verb |
| **Carbon 2**, **Lazerbass**, **Retro Machines**, **Feel It**, **Newscool**, **Space Drone** | Their own sections |
| **Massive live**, **Kontakt live** | Any other layout or Kontakt instrument: the instrument's own pages, with parameter and section names |

Reaktor instruments (Carbon 2, Lazerbass, …) are recognised inside Reaktor by their parameters.

![Massive and FM8](images/panel-massive-fm8.png)
![Carbon 2 and Retro Machines](images/panel-carbon2-retromachines.png)
![Lazerbass, Newscool and Space Drone](images/panel-lazerbass-newscool-spacedrone.png)
![LFO displays](images/panel-lfo-displays.png)

## Install

These panels extend the **CreativeCave PANEL page** (an MIT-licensed example page for the Maschine+). Install that first, following its instructions:
<https://github.com/photogeen/creativecave-plugins>. These panels are made for its version **0.1.5**.

Then:

```bash
./install.sh panels
```

The installer checks that the PANEL page is there, saves your current `PanelPage.lua` and `PanelPage.txt` to `Maschine Resources/Backups`, and adds the extended page plus the pictures of the 12 panels. CreativeCave's own instruments (JN-106, Jupe-6, OB-Xd, …) keep working. After **RELOAD**, open a plug-in and press **PANEL** (button 4).

## Use

- Pages: the buttons above the displays, or page left/right.
- The 8 encoders turn the 8 knobs of the page, as on Maschine's plug-in page.
- Massive's panel needs the common factory page layout; other layouts get the *Massive live* panel automatically.
