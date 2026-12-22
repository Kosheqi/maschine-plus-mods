#!/usr/bin/env python3
"""MiniFreak hardware presets -> MiniFreak V presets.

The MiniFreak hands out its presets over USB (see minifreak_usb_read.py) as 3424 raw bytes (firmware 5). MiniFreak V
stores the same sound as a list of ~2400 named values (.mnfx). minifreak_hwmap.json says where each value sits in the
raw bytes and how it is scaled; it was learned from the user's MiniFreak V backup next to the same presets read from
the synth (264 presets: 1437 values mapped exactly, 896 constant, 64 sequencer step flags derived). On presets left
out of the learning, 99.2% of the values come out as the very text MiniFreak V writes, and none differs by more
than 0.001.

    python3 minifreak_hardware.py <dump.bin> [out.mnfx]     # prints name and author; writes an .mnfx-style preset
"""
import json
import os
import re
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MAP_PATH = os.path.join(HERE, "minifreak_hwmap.json")
_MAP = None

# step flags MiniFreak V keeps next to the sequencer's modulation lanes: bits 0-2 = lane has a value at the step,
# the upper bits are 12 in 238 of the 264 learned presets (editor state; no sound)
MODSTATE_UPPER = 12 << 3


def hwmap():
    global _MAP
    if _MAP is None:
        with open(MAP_PATH) as f:
            _MAP = json.load(f)
    return _MAP


def _raw(data, t, o):
    if t == "u8":
        return data[o]
    if t == "i8":
        return data[o] - 256 if data[o] > 127 else data[o]
    u = data[o] | data[o + 1] << 8
    return u - 65536 if t == "i16" and u > 32767 else u


def _fmt(x):
    x = struct.unpack("<f", struct.pack("<f", x))[0]  # MiniFreak V's values are 32-bit floats
    return "0" if abs(x) < 1e-5 else "%.8g" % x


def _text(data, start, end):
    return data[start:end].split(b"\0", 1)[0].decode("latin-1").strip()


def name_of(data):
    return _text(data, 8, 22)


def author_of(data):
    return _text(data, 22, 36)


def values(data):
    """[(parameter name, value text)] in MiniFreak V's order"""
    m = hwmap()
    if len(data) != m["size"]:
        raise ValueError("a MiniFreak preset is %d bytes, got %d (other firmware?)" % (m["size"], len(data)))
    out = {}
    for name in m["order"]:
        p = m["params"][name]
        if "const" in p:
            out[name] = p["const"]
        elif "t" in p:
            r = _raw(data, p["t"], p["o"])
            out[name] = p["tab"].get(str(r)) or _fmt(r * p["a"] + p["b"])
    for name in m["order"]:
        p = m["params"][name]
        if "modstate" in p:
            s = p["modstate"]
            low = sum(1 << lane for lane in range(3)
                      if abs(float(out.get("Mod_S%d_I%d" % (s, lane), "0.5")) - 0.5) > 1e-6)
            out[name] = _fmt((MODSTATE_UPPER | low) / 32767)
    return [(n, out[n]) for n in m["order"]]


def to_mnfx(data):
    """an .mnfx-style preset (bytes) holding the sound of a raw hardware preset"""
    def tok(s):
        b = s.encode("latin-1")
        return b"%d %s" % (len(b), b)
    name, author = name_of(data) or "MiniFreak", author_of(data) or "User"
    typ, subtype = hwmap().get("types", {}).get(str(data[36]), ["Lead", "Solo Lead"])  # byte 36: the preset's type
    head = (b"22 serialization::archive 10 0 7 0 7 " + tok(name) + b" " + tok("MiniFreak") + b" 66 " + tok(author)
            + b" 7 Unknown 0 0 0 0 0 0 0  0 10 5.1.2.6282 0 0 0 0 0 0 0 0  0 0 2 0 0 0 7 Subtype " + tok(subtype)
            + b" 4 Type " + tok(typ))
    vals = values(data)
    body = b"".join(b" " + tok(n) + b" " + v.encode() for n, v in vals)
    return head + b" 0 0 0 7 0 0 0 0 0 0 %d 0 0 0" % len(vals) + body + b"\n"


# ---- MiniFreak V plug-in state (Live's VST2 <Buffer>) --------------------------------------------------------------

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
    """MiniFreak V plug-in state holding preset (.mnfx bytes), shaped like template (a state: u64 length, u64 length,
    archive, archive). It keeps the template's parameter list, globals (MIDI, master volume...) and tail, and takes
    the preset's header and every parameter the preset has."""
    n1, _ = struct.unpack("<QQ", template[:16])
    t = template[16:16 + n1]
    _, tparams, tend = _params(t)
    pm, pparams, _ = _params(preset)
    values = dict(pparams)
    head = preset[:pm.start()] + pm.group(0).replace(pm.group(1), str(len(tparams)).encode())
    body = b"".join(b" %d %s %s" % (len(n), n, values.get(n, v)) for n, v in tparams)
    block = head + body + t[tend:]
    return struct.pack("<QQ", len(block), len(block)) + block + block


if __name__ == "__main__":
    raw = open(sys.argv[1], "rb").read()
    print("%s (%s)" % (name_of(raw), author_of(raw)))
    if len(sys.argv) > 2:
        open(sys.argv[2], "wb").write(to_mnfx(raw))
