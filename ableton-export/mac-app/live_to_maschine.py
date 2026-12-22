#!/usr/bin/python3
"""Sends a Live set (exported from the Maschine, edited in Live) back into the open Maschine project.

Over Wi-Fi through the Maschine's own remote control server (MCP, port 3019); no Claude needed.
  - notes changed in Live's session clips -> the patterns of the matching Maschine scene (replaced per sound)
  - Live's arrangement (MIDI clips) -> Maschine song clips per group, loops unrolled (song layer on)
  - tempo
Audio tracks, devices and mixer changes stay in Live.

  live_to_maschine.py <set.als> [--apply] [--force]
Without --apply only reports what it would change. Output lines for the app:
  PLAN<TAB>text | DONE<TAB>text | WARN<TAB>text | ERROR<TAB>text
"""
import gzip, json, os, subprocess, sys, time
import xml.etree.ElementTree as ET

HOSTS = os.environ.get("MASCHINE_HOST", "maschine-plus.local").split()
TPB = 960

def out(kind, text):
    print(kind + "\t" + text.replace("\n", " "))
    sys.stdout.flush()

# ---------------------------------------------------------------- MCP client
class Maschine:
    def __init__(self):
        self.url = self.session = None
        for h in HOSTS:
            try:
                self.url = "http://%s:3019/mcp" % h
                self._post({"jsonrpc": "2.0", "id": 0, "method": "initialize",
                            "params": {"protocolVersion": "2025-03-26", "capabilities": {},
                                       "clientInfo": {"name": "maschine-to-ableton", "version": "1"}}}, 6)
                self._post({"jsonrpc": "2.0", "method": "notifications/initialized"}, 6)
                return
            except Exception:
                self.session = None
        raise RuntimeError("The Maschine+ is not reachable. Is it switched on and in the same Wi-Fi?")

    def _post(self, body, timeout=60):
        # through curl: macOS lets curl reach the local network without asking (Python would need a permission)
        cmd = ["/usr/bin/curl", "-s", "-S", "-m", str(timeout), "-D", "-", "-X", "POST", self.url,
               "-H", "Content-Type: application/json", "-H", "Accept: application/json, text/event-stream",
               "--data-binary", "@-"]
        if self.session:
            cmd += ["-H", "Mcp-Session-Id: " + self.session]
        r = subprocess.run(cmd, input=json.dumps(body).encode(), stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if r.returncode != 0:
            raise RuntimeError(r.stderr.decode().strip() or "curl failed")
        raw = r.stdout.decode()
        head, _, data = raw.partition("\r\n\r\n")
        for line in head.split("\r\n"):
            if line.lower().startswith("mcp-session-id:"):
                self.session = line.split(":", 1)[1].strip()
        if not data.strip():
            return None
        if data.lstrip().startswith("event:") or data.lstrip().startswith("data:"):
            data = "\n".join(l[5:] for l in data.splitlines() if l.startswith("data:"))
        return json.loads(data)

    def call(self, tool, **args):
        r = self._post({"jsonrpc": "2.0", "id": int(time.time() * 1000) % 100000000, "method": "tools/call",
                        "params": {"name": tool, "arguments": args}})
        if "error" in r:
            raise RuntimeError("%s: %s" % (tool, r["error"].get("message")))
        res = r["result"]
        text = "".join(c.get("text", "") for c in res.get("content", []) if c.get("type") == "text")
        if res.get("isError"):
            raise RuntimeError("%s: %s" % (tool, text))
        try:
            return json.loads(text)
        except ValueError:
            return text

# ---------------------------------------------------------------- Live set
def val(el, path, default=None):
    e = el.find(path)
    return e.get("Value") if e is not None else default

def clip_notes(clip):
    notes = []
    for kt in clip.iter("KeyTrack"):
        key = int(val(kt, "MidiKey"))
        for n in kt.iter("MidiNoteEvent"):
            if n.get("IsEnabled", "true") != "true":
                continue
            notes.append((float(n.get("Time")), key, float(n.get("Duration")), int(round(float(n.get("Velocity"))))))
    return sorted(notes)

def read_set(path):
    root = ET.fromstring(gzip.open(path).read()).find("LiveSet")
    tempo = float(val(root, "MainTrack/DeviceChain/Mixer/Tempo/Manual", val(root, ".//Tempo/Manual", "120")))
    groups = {t.get("Id"): val(t, "Name/EffectiveName") for t in root.find("Tracks") if t.tag == "GroupTrack"}
    tracks = []
    for t in root.find("Tracks"):
        name = val(t, "Name/EffectiveName")
        if t.tag != "MidiTrack":
            if t.tag == "AudioTrack":
                tracks.append({"name": name, "audio": True})
            continue
        tr = {"name": name, "group": groups.get(val(t, "TrackGroupId")), "session": {}, "arrangement": [], "pads": {}}
        for b in t.iter("DrumBranch"):  # drum rack pad: name and note
            rn = val(b, "BranchInfo/ReceivingNote")
            if rn is not None:
                tr["pads"][128 - int(rn)] = val(b, "Name/EffectiveName")
        seq = t.find("DeviceChain/MainSequencer")
        for i, slot in enumerate(seq.find("ClipSlotList")):
            c = slot.find("ClipSlot/Value/MidiClip")
            if c is not None:
                tr["session"][i] = clip_notes(c)
                tr.setdefault("names", {})[i] = val(c, "Name") or ""
        ev = seq.find("ClipTimeable/ArrangerAutomation/Events")
        for c in (ev if ev is not None else []):
            if c.tag != "MidiClip" or val(c, "Disabled") == "true":
                continue
            tr["arrangement"].append({
                "start": float(val(c, "CurrentStart")), "end": float(val(c, "CurrentEnd")),
                "loop_start": float(val(c, "Loop/LoopStart")), "loop_end": float(val(c, "Loop/LoopEnd")),
                "start_rel": float(val(c, "Loop/StartRelative", "0")), "loop_on": val(c, "Loop/LoopOn") == "true",
                "notes": clip_notes(c)})
        tracks.append(tr)
    return {"tempo": tempo, "tracks": tracks}

def unroll(clip):
    """The notes an arrangement clip plays, in beats from the clip's start (loops repeated)."""
    s, e = clip["start"], clip["end"]
    span = e - s
    c0 = clip["loop_start"] + clip["start_rel"]  # content position at the clip's start
    out_notes = []
    if clip["loop_on"]:
        L = clip["loop_end"] - clip["loop_start"]
        if L <= 0:
            return []
        for t, k, d, v in clip["notes"]:
            if not (clip["loop_start"] <= t < clip["loop_end"]):
                continue
            a = t - c0
            if a < 0:
                a += L
            while a < span - 1e-6:
                out_notes.append((a, k, min(d, span - a), v))
                a += L
    else:
        for t, k, d, v in clip["notes"]:
            a = t - c0
            if 0 <= a < span - 1e-6:
                out_notes.append((a, k, min(d, span - a), v))
    return sorted(out_notes)

# ---------------------------------------------------------------- matching
def strip_label(name):
    return name.split(" [")[0] if name and name.endswith("]") else name

def ticks(beats):
    return int(round(beats * TPB))

def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    apply = "--apply" in sys.argv
    if not args:
        out("ERROR", "usage: live_to_maschine.py <set.als> [--apply]")
        return 2
    path = args[0]
    try:
        live = read_set(path)
    except Exception as e:
        out("ERROR", "Could not read the Live set: %s" % e)
        return 1
    try:
        m = Maschine()
        proj = m.call("get_project")
    except Exception as e:
        out("ERROR", str(e))
        return 1

    # the set should belong to the open project
    folder = os.path.basename(os.path.dirname(os.path.abspath(path)))
    set_name = folder.split(" Project")[0] if " Project" in folder else os.path.splitext(os.path.basename(path))[0]
    if set_name != proj["name"] and "--force" not in sys.argv:
        if "--open" not in sys.argv:
            # the app asks, then runs again with --open
            out("OPEN", "%s\t%s\t%s" % (set_name, proj["name"], "unsaved" if proj.get("modified") else "saved"))
            return 0
        folder = os.path.dirname(proj.get("file") or "") or "/run/media/mmcblk0p1/Native Instruments/Maschine 3/Projects"
        target = folder + "/" + set_name + ".mxprj"
        try:
            m.call("load_project", path=target, discard_changes=True)
        except Exception as e:
            out("ERROR", 'Could not open "%s" on the Maschine: %s' % (set_name, e))
            return 1
        for _ in range(60):  # wait until it is open
            try:
                proj = m.call("get_project")
                if proj["name"] == set_name:
                    break
            except Exception:
                pass
            time.sleep(1)
        if proj["name"] != set_name:
            out("ERROR", 'The Maschine did not open "%s".' % set_name)
            return 1
        out("OPENED", set_name)

    groups = m.call("list_groups")["groups"]
    gidx = {g["name"]: g for g in groups}
    sounds = {}  # group name -> {sound name: sound}
    for g in groups:
        sounds[g["name"]] = {s["name"]: s for s in m.call("list_sounds", group_index=g["index"])["sounds"] if s["modules"]}
    scenes = m.call("list_scenes")["scenes"]
    patterns = {}  # group index -> {pattern index: pattern}
    for g in groups:
        patterns[g["index"]] = {p["index"]: p for p in m.call("list_patterns", group_index=g["index"])["patterns"]}

    # Live track -> [(maschine group, sound, live key or None for all keys)]
    plan_tracks, skipped = [], []
    for tr in live["tracks"]:
        if tr.get("audio"):
            continue
        g = gidx.get(tr["group"])
        if not g:
            skipped.append(tr["name"]); continue
        if tr["pads"]:
            targets = [(g, sounds[g["name"]].get(n), k) for k, n in tr["pads"].items()]
            targets = [x for x in targets if x[1]]
        else:
            s = sounds[g["name"]].get(strip_label(tr["name"]))
            targets = [(g, s, None)] if s else []
        if not targets:
            skipped.append(tr["name"]); continue
        plan_tracks.append((tr, targets))
    for n in skipped:
        out("WARN", '"%s" has no matching sound on the Maschine: skipped' % n)

    def notes_for(notes, key):
        return [n for n in notes if key is None or n[1] == key]

    actions = []  # (description, function)

    # tempo
    if abs(live["tempo"] - proj["tempo"]) > 0.01:
        actions.append(("tempo %g -> %g BPM" % (proj["tempo"], live["tempo"]),
                        lambda: m.call("set_tempo", bpm=live["tempo"])))

    # session clips -> scene patterns
    focused = {"scene": None}
    pitch_of = {}  # sound id -> the pitch its drum notes use on the Maschine
    for si, sc in enumerate(scenes):
        pats = {p["group_index"]: p for p in sc["patterns"]}
        for tr, targets in plan_tracks:
            if si not in tr["session"]:
                continue
            for g, s, key in targets:
                p = pats.get(g["index"])
                if not p:
                    out("WARN", '"%s" has a clip in scene %d, but %s has no pattern there: skipped' % (tr["name"], si + 1, g["name"]))
                    continue
                # a Live clip belongs to the Maschine pattern of the same name; if the scene plays another pattern
                # now (changed on the Maschine since the export), the Maschine is newer: leave it alone
                clip_name = tr.get("names", {}).get(si, "")
                p_name = patterns[g["index"]].get(p["pattern_index"], {}).get("name", "")
                if clip_name and p_name and clip_name != p_name:
                    out("WARN", '%s: Live clip "%s" vs. "%s" now in %s on the Maschine (changed there since the export): not sent'
                        % (tr["name"], clip_name, p_name, sc["name"]))
                    continue
                if focused["scene"] != si:
                    m.call("edit_scene", action="focus", scene_index=si); time.sleep(0.3)
                    focused["scene"] = si
                m.call("edit_pattern", action="focus", group_index=g["index"], pattern_index=p["pattern_index"])
                have = m.call("get_notes", sound_id=s["sound_id"])["notes"]
                if key is not None:
                    ps = [n["pitch"] for n in have]
                    pitch_of[s["sound_id"]] = max(set(ps), key=ps.count) if ps else 60
                want = [(ticks(t), (pitch_of[s["sound_id"]] if key is not None else k), max(1, ticks(d)), v)
                        for t, k, d, v in notes_for(tr["session"][si], key)]
                cur = sorted((n["position_ticks"], n["pitch"], n["length_ticks"], n["velocity"]) for n in have)
                if sorted(want) == cur:
                    continue
                desc = '%s / %s, pattern "%s": %d notes -> %d notes' % (g["name"], s["name"], sc["name"], len(cur), len(want))
                def do(g=g, p=p, s=s, want=want, si=si):
                    m.call("edit_scene", action="focus", scene_index=si); time.sleep(0.3)
                    m.call("edit_pattern", action="focus", group_index=g["index"], pattern_index=p["pattern_index"])
                    m.call("add_notes", sound_id=s["sound_id"], replace=True,
                           notes=[{"position_ticks": a, "pitch": b, "length_ticks": c, "velocity": d} for a, b, c, d in want])
                actions.append((desc, do))

    # arrangement -> song clips per group
    per_group = {}
    for tr, targets in plan_tracks:
        for c in tr["arrangement"]:
            for g, s, key in targets:
                per_group.setdefault(g["index"], {"group": g, "items": []})["items"].append((c, s, key))
    for gi, G in sorted(per_group.items()):
        spans = sorted({(c["start"], c["end"]) for c, s, k in G["items"]})
        merged = []
        for a, b in spans:  # overlapping clips of a group's tracks become one song clip
            if merged and a < merged[-1][1] - 1e-6:
                merged[-1][1] = max(merged[-1][1], b)
            else:
                merged.append([a, b])
        clips = []
        for a, b in merged:
            by_sound = {}
            for c, s, key in G["items"]:
                if c["start"] >= a - 1e-6 and c["end"] <= b + 1e-6:
                    off = c["start"] - a
                    pitch = pitch_of.get(s["sound_id"], 60)
                    for t, k, d, v in notes_for(unroll(c), key):
                        by_sound.setdefault(s["sound_id"], []).append(
                            (ticks(t + off), pitch if key is not None else k, max(1, ticks(d)), v))
            clips.append((a, b, by_sound))
        # already there (sent before): nothing to do
        have = m.call("list_clips", group_index=gi)["clips"]
        same = len(have) == len(clips) and all(
            h["position_ticks"] == ticks(a) and h["length_ticks"] == ticks(b - a)
            and h["event_count"] == sum(len(v) for v in bs.values())
            for h, (a, b, bs) in zip(sorted(have, key=lambda h: h["position_ticks"]), clips))
        if same:
            continue
        desc = "%s: %d song clip(s) %s" % (G["group"]["name"], len(clips),
                                          ", ".join("bar %g-%g" % (a / 4 + 1, b / 4 + 1) for a, b, _ in clips))
        def do(gi=gi, clips=clips):
            # song clips are only edited in the Timeline with the song layer on (the view switch takes a moment)
            m.call("set_arranger", view="timeline", song_layer=True)
            for _ in range(20):
                a = m.call("get_arranger")
                if a.get("view") == "timeline" and a.get("song_layer"):
                    break
                time.sleep(0.1)
            old = m.call("list_clips", group_index=gi)["clips"]
            for c in reversed(old):
                m.call("edit_clip", action="delete", group_index=gi, clip_index=c["index"])
            for a, b, by_sound in clips:
                r = m.call("create_clip", group_index=gi, position_ticks=ticks(a))
                ci = r["clip_index"]
                m.call("set_clip", group_index=gi, clip_index=ci, position_ticks=ticks(a), length_ticks=ticks(b - a))
                m.call("edit_clip", action="focus", group_index=gi, clip_index=ci)
                for sid, notes in by_sound.items():
                    # safety: write only if the notes go into the song clip, never into a scene pattern
                    where = m.call("get_notes", sound_id=sid)
                    if where.get("clip_index") != ci:
                        raise RuntimeError("the song clip is not in focus (%s); stopped before writing"
                                           % ("pattern %s" % where.get("pattern_index") if "pattern_index" in where else "?"))
                    m.call("add_notes", sound_id=sid, replace=True,
                           notes=[{"position_ticks": p, "pitch": k, "length_ticks": d, "velocity": v} for p, k, d, v in sorted(notes)])
        actions.append((desc, do))
    if any("song clip" in d for d, _ in actions):
        actions.append(("show the arrangement (Timeline, song clips)",
                        lambda: m.call("set_arranger", view="timeline", song_layer=True)))

    if not actions:
        out("NOTHING", "Nothing to change: the Maschine project already matches the Live set.")
        return 0
    if not apply:
        for d, _ in actions:
            out("PLAN", d)
        return 0
    for d, f in actions:
        try:
            f()
            out("DONE", d)
        except Exception as e:
            out("ERROR", "%s: %s" % (d, e))
            return 1
    return 0

if __name__ == "__main__":
    sys.exit(main())
