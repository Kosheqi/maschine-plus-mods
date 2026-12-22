#!/usr/bin/python3
"""Gives the MiniFreak V tracks of an exported Live set the user's MiniFreak hardware presets: name and sound.

A Maschine group named "A<n>" plays MiniFreak hardware preset n; the export gives it a MiniFreak V track named "A<n>"
holding the reference set's default sound. This renames the track to "A<n> – <preset name>" and loads preset n into
its MiniFreak V, reading both from the newest MiniFreak V hardware backup (.mnfbackup, made in MiniFreak V: preset
browser > MINIFREAK > Backup To Computer).

The backup is a zip: backup.json {"presets": [{"name": "264_The Lost OneA.mnfx", "slot": 263}, ...]} (preset n is
slot n-1) and one .mnfx per preset. A .mnfx is MiniFreak V's preset as a boost text archive; the plug-in state Live
keeps in the VST2 <Buffer> is u64 length, u64 length, then the same archive twice (as the plug-in saves it), with
125 more parameters (globals: MIDI, favourites, master volume...) and a tail (sample/wavetable objects, MIDI config).
The new state keeps the template's parameter list, globals and tail, and takes the preset's header and every
parameter the preset has (build_state). Rebuilding the template from its own archive gives it back byte for byte.

Usage: name_minifreak_presets.py <set.als> [...]   (changes the sets in place)
Output, one line each, for the app: NOTE<TAB><text>  (only when something needs the user's attention)
"""
import glob
import gzip
import json
import os
import re
import struct
import sys
import zipfile
from xml.sax.saxutils import escape

SEARCH = [os.path.expanduser("~/Music/Ableton/Samples"), os.path.expanduser("~/Downloads"),
          os.path.expanduser("~/Music/Ableton/User Library")]
BARE = re.compile(r"^A(\d+)$")
NAMED = re.compile(r"^A(\d+) – ")
DEFAULT_SOUND = b" 7 5th 5AM 7 Factory "  # the preset in the export's MiniFreak V template (reference set)


def default_sound(block):
    """True if the track's MiniFreak V still holds the template's default preset"""
    m = re.search(r"<Buffer>(.*?)</Buffer>", block[block.find('PlugName Value="MiniFreak V"'):], re.S)
    if not m:
        return False
    head = bytes.fromhex(re.sub(r"\s", "", m.group(1))[:400])
    return DEFAULT_SOUND in head


def newest_backup(dirs=SEARCH):
    found = []
    for d in dirs:
        found += glob.glob(os.path.join(d, "*.mnfbackup")) + glob.glob(os.path.join(d, "*", "*.mnfbackup"))
    return max(found, key=os.path.getmtime) if found else None


class Backup:
    """Presets of a .mnfbackup by number: name and .mnfx bytes."""

    def __init__(self, path):
        self.path = path
        self.zip = zipfile.ZipFile(path)
        try:
            entries = json.loads(self.zip.read("backup.json"))["presets"]
            pairs = [(e["slot"] + 1, e["name"]) for e in entries]
        except (KeyError, ValueError):  # no index: the file names carry the number
            pairs = [(None, n) for n in self.zip.namelist() if n.endswith(".mnfx")]
        self.files, self.names = {}, {}
        members = set(self.zip.namelist())
        for number, file in pairs:
            m = re.match(r"^(\d+)_(.*)\.mnfx$", os.path.basename(file))
            if m:
                n = number or int(m.group(1))
                self.names[n] = m.group(2).strip()
                if file in members:
                    self.files[n] = file

    def preset(self, number):
        file = self.files.get(number)
        return self.zip.read(file) if file else None


# ---- plug-in state --------------------------------------------------------------------------------------------------

def _token(d, i):
    while d[i:i + 1] in (b" ", b"\n"):
        i += 1
    j = i
    while d[j:j + 1] not in (b" ", b"\n", b""):
        j += 1
    return d[i:j], j


def _params(d):
    """(match of the count, [(name, value)], end) of an archive's parameter list"""
    m = re.search(rb" 0 0 0 7 0 0 0 0 0 0 (\d+) 0 0 0", d)
    if not m:
        raise ValueError("no parameter list")
    i, out = m.end(), []
    for _ in range(int(m.group(1))):
        n, i = _token(d, i)
        n = int(n)
        i += 1
        name = d[i:i + n]
        i += n
        value, i = _token(d, i)
        if not value:
            raise ValueError("parameter list ends early")
        out.append((name, value))
    return m, out, i


def build_state(template, preset):
    """MiniFreak V plug-in state (Live <Buffer> bytes) holding preset (.mnfx bytes), shaped like template."""
    n1, _ = struct.unpack("<QQ", template[:16])
    t = template[16:16 + n1]
    _, tparams, tend = _params(t)
    pm, pparams, _ = _params(preset)
    values = dict(pparams)
    head = preset[:pm.start()] + pm.group(0).replace(pm.group(1), str(len(tparams)).encode())
    body = b"".join(b" %d %s %s" % (len(n), n, values.get(n, v)) for n, v in tparams)
    block = head + body + t[tend:]
    return struct.pack("<QQ", len(block), len(block)) + block + block


def _hex(data):
    h = data.hex().upper()
    return "\n".join(h[i:i + 80] for i in range(0, len(h), 80))


def load_preset(block, preset):
    """block (a MidiTrack's XML) with the MiniFreak V <Buffer> holding preset; None if it can't be done"""
    p = block.find('PlugName Value="MiniFreak V"')
    m = re.compile(r"(<Buffer>)(.*?)(</Buffer>)", re.S).search(block, p)
    if p < 0 or not m:
        return None
    try:
        state = build_state(bytes.fromhex(re.sub(r"\s", "", m.group(2))), preset)
    except (ValueError, struct.error):
        return None
    return block[:m.start(2)] + _hex(state) + block[m.end(2):]


# ---- tracks ---------------------------------------------------------------------------------------------------------

def rename(text, backup):
    """Returns (new text, [(old, new)], [missing numbers], [numbers whose sound could not be loaded])."""
    changed, missing, unloaded = [], [], []

    def track(m):
        block = m.group(0)
        if 'PlugName Value="MiniFreak V"' not in block:
            return block
        n = re.search(r'<EffectiveName Value="([^"]*)"\s*/>(\s*)<UserName Value="([^"]*)"\s*/>', block)
        if not n:
            return block
        current = n.group(3) or n.group(1)
        b = BARE.match(current)
        if not b:
            # named by an earlier version of this script, which left the default sound: load the preset now
            named = NAMED.match(current)
            if named and default_sound(block):
                number = int(named.group(1))
                preset = backup.preset(number)
                loaded = load_preset(block, preset) if preset else None
                if loaded is None:
                    unloaded.append(number)
                    return block
                changed.append((current, current))
                return loaded
            return block  # done already, or renamed by the user in Live: leave it
        number = int(b.group(1))
        if number not in backup.names:
            missing.append(number)
            return block
        new = f"A{number} – {backup.names[number]}"
        changed.append((current, new))
        value = escape(new, {'"': "&quot;"})
        repl = f'<EffectiveName Value="{value}" />{n.group(2)}<UserName Value="{value}" />'
        block = block[:n.start()] + repl + block[n.end():]
        preset = backup.preset(number)
        loaded = load_preset(block, preset) if preset else None
        if loaded is None:
            unloaded.append(number)
            return block
        return loaded

    out = re.sub(r"<MidiTrack Id=\"\d+\".*?</MidiTrack>", track, text, flags=re.S)
    return out, changed, missing, unloaded


def main(paths):
    path_b = newest_backup()
    backup = Backup(path_b) if path_b else None
    for path in paths:
        with open(path, "rb") as f:
            raw = f.read()
        zipped = raw[:2] == b"\x1f\x8b"  # Live writes gzip; keep whatever the file is
        text = (gzip.decompress(raw) if zipped else raw).decode("utf-8")
        if 'PlugName Value="MiniFreak V"' not in text:
            continue
        if not backup:
            print("NOTE\tMiniFreak tracks keep their A-number and default sound: no MiniFreak backup (.mnfbackup) in "
                  "Music/Ableton/Samples or Downloads.")
            continue
        new, changed, missing, unloaded = rename(text, backup)
        if changed:
            data = new.encode("utf-8")
            with open(path, "wb") as f:
                f.write(gzip.compress(data) if zipped else data)
        for number in sorted(set(missing)):
            print(f"NOTE\tA{number}: no preset {number} in the MiniFreak backup {os.path.basename(path_b)}.")
        for number in sorted(set(unloaded)):
            print(f"NOTE\tA{number}: named after the preset, but its sound could not be loaded into MiniFreak V; "
                  f"load \"{backup.names[number]}\" there by hand.")
        for old, nm in changed:
            print(f"RENAMED\t{old}\t{nm}", file=sys.stderr)


if __name__ == "__main__":
    main(sys.argv[1:])
