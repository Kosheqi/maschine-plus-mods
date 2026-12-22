#!/usr/bin/python3
"""Brings a new Maschine export into the Live set you have been working on, keeping everything done in Live
(arrangement, mixer, devices, your own clips).

  merge_into_live_set.py <your set.als> <new export.als>

For each track of the export that your set also has (same name, same group):
  - a session clip (pattern) your set doesn't have yet      -> added in the same slot, or the next free one
  - the same clip (same name, same notes)                    -> nothing to do
  - the same name, different notes (changed on both sides)   -> yours stays, the Maschine's is added next to it
                                                                as "<name> (from Maschine)"
Audio clips of new renders come along with their files, in Samples/Rendered/<date>/ so your audio clips keep
theirs. Tracks your set doesn't have are reported, not added. A backup of your set goes to <project>/Backup/.
Output lines: MERGED<TAB>text | NOTE<TAB>text | ERROR<TAB>text
"""
import copy, gzip, hashlib, os, shutil, sys, time
import xml.etree.ElementTree as ET


def out(kind, text):
    print(kind + "\t" + text)
    sys.stdout.flush()


def val(el, path, default=None):
    e = el.find(path)
    return e.get("Value") if e is not None else default


def tracks(root):
    """(group name, track name) -> track element, for MIDI and audio tracks"""
    live = root.find("LiveSet")
    groups = {t.get("Id"): val(t, "Name/EffectiveName") for t in live.find("Tracks") if t.tag == "GroupTrack"}
    res = {}
    for t in live.find("Tracks"):
        if t.tag in ("MidiTrack", "AudioTrack"):
            res[(groups.get(val(t, "TrackGroupId")), val(t, "Name/EffectiveName"))] = t
    return res


def setwide(tag):
    return tag == "Pointee" or tag.endswith("Target") or tag.startswith("ControllerTargets.")


def renumber(elem, next_id):
    """gives a copied element new set-wide ids (and fixes PointeeIds pointing inside it); returns the next free id"""
    mapping = {}
    for e in elem.iter():
        if setwide(e.tag) and e.get("Id") is not None:
            mapping[e.get("Id")] = str(next_id)
            e.set("Id", str(next_id))
            next_id += 1
    for e in elem.iter("PointeeId"):
        if e.get("Value") in mapping:
            e.set("Value", mapping[e.get("Value")])
    return next_id


def controller_ids(track):
    """MIDI controller automation targets of a track: id -> index (0 pitch bend, 1 channel pressure, CC n = n + 2)"""
    res = {}
    mc = track.find("DeviceChain/MainSequencer/MidiControllers")
    for e in (mc if mc is not None else []):
        if e.tag.startswith("ControllerTargets.") and e.get("Id") is not None:
            res[e.get("Id")] = e.tag
    return res


def retarget_envelopes(clip, from_track, to_track):
    """a clip copied between tracks: its controller envelopes (mod wheel etc.) point at the new track's controllers"""
    src = controller_ids(from_track)
    dst = {tag: i for i, tag in controller_ids(to_track).items()}
    holder = clip.find("Envelopes/Envelopes")
    for env in list(holder if holder is not None else []):
        pid = env.find("EnvelopeTarget/PointeeId")
        tag = src.get(pid.get("Value")) if pid is not None else None
        if tag in dst:
            pid.set("Value", dst[tag])
        else:  # a device parameter of the other track: it means nothing here
            holder.remove(env)


def add_envelopes(mine_clip, new_clip, new_track, mine_track):
    """copies the new clip's controller envelopes the user's clip has no envelope for; returns how many"""
    theirs = copy.deepcopy(new_clip)
    retarget_envelopes(theirs, new_track, mine_track)
    src = theirs.find("Envelopes/Envelopes")
    holder = mine_clip.find("Envelopes/Envelopes")
    if src is None or holder is None:
        return 0
    have = {e.find("EnvelopeTarget/PointeeId").get("Value") for e in holder}
    ctrl = controller_ids(mine_track)
    added = 0
    for env in list(src):
        pid = env.find("EnvelopeTarget/PointeeId").get("Value")
        if pid in ctrl and pid not in have:
            env.set("Id", str(max([int(e.get("Id", "-1")) for e in holder] + [-1]) + 1))
            holder.append(env)
            added += 1
    return added


def drum_rack(track):
    for d in track.iter("DrumGroupDevice"):
        return d
    return None


def pads(rack):
    """receiving note -> (name, branch)"""
    res = {}
    for b in rack.find("Branches") if rack.find("Branches") is not None else []:
        rn = val(b, "BranchInfo/ReceivingNote")
        if rn is not None:
            res[rn] = (val(b, "Name/EffectiveName"), b)
    return res


def slots(track):
    return list(track.find("DeviceChain/MainSequencer/ClipSlotList"))


def clip_of(slot):
    v = slot.find("ClipSlot/Value")
    if v is None:
        return None
    for c in v:
        if c.tag in ("MidiClip", "AudioClip"):
            return c
    return None


def content(clip, base):
    """what makes two clips the same: notes (MIDI) or the audio itself (rendered files have the same names)"""
    if clip.tag == "MidiClip":
        notes = []
        for kt in clip.iter("KeyTrack"):
            k = val(kt, "MidiKey")
            for n in kt.iter("MidiNoteEvent"):
                notes.append((round(float(n.get("Time")), 4), k, round(float(n.get("Duration")), 4), n.get("Velocity")))
        return ("midi", tuple(sorted(notes)), round(float(val(clip, "Loop/LoopEnd", "0")), 3))
    path = os.path.join(base, val(clip, "SampleRef/FileRef/RelativePath") or "")
    try:
        with open(path, "rb") as f:
            f.seek(44)  # past the WAV header
            return ("audio", hashlib.md5(f.read()).hexdigest())
    except OSError:
        return ("audio", path)


def main():
    if len(sys.argv) < 3:
        out("ERROR", "usage: merge_into_live_set.py <your set.als> <new export.als>")
        return 2
    mine_path, new_path = sys.argv[1], sys.argv[2]
    mine_dir, new_dir = os.path.dirname(os.path.abspath(mine_path)), os.path.dirname(os.path.abspath(new_path))
    try:
        mine = ET.fromstring(gzip.open(mine_path).read())
        new = ET.fromstring(gzip.open(new_path).read())
    except Exception as e:
        out("ERROR", "Could not read the sets: %s" % e)
        return 1

    stamp = time.strftime("%Y-%m-%d %H%M")
    mine_tracks, new_tracks = tracks(mine), tracks(new)
    added = changed = envelopes = 0
    files = {}  # rendered file in the export -> its new relative path in your project

    # MIDI first: audio renders differ a little on every export, so an audio clip only counts as changed when the
    # MIDI of that pattern changed in its group
    changed_midi = set()  # (group, clip name)
    order = sorted(new_tracks.items(), key=lambda kv: kv[1].tag != "MidiTrack")
    for key, nt in order:
        mt = mine_tracks.get(key)
        if mt is None:
            if any(clip_of(s) is not None for s in slots(nt)) and not key[1].endswith("(audio)"):
                out("NOTE", 'New track "%s" (%s) is not added: it is in "Fresh exports" if you want to drag it over in Live'
                    % (key[1], key[0]))
            continue
        if mt.tag != nt.tag:
            continue
        mslots = slots(mt)
        for i, ns in enumerate(slots(nt)):
            nc = clip_of(ns)
            if nc is None:
                continue
            name = val(nc, "Name") or ""
            same_name = [clip_of(s) for s in mslots if clip_of(s) is not None and (val(clip_of(s), "Name") or "") in
                         (name, name + " (from Maschine)")]
            if nc.tag == "AudioClip" and same_name and (key[0], name) not in changed_midi:
                continue  # its pattern didn't change: a new render of the same notes
            same = [c for c in same_name if content(c, mine_dir) == content(nc, new_dir)]
            if same:  # already there; controller envelopes (mod wheel etc.) it lacks still come over
                if nc.tag == "MidiClip" and add_envelopes(same[0], nc, nt, mt):
                    envelopes += 1
                    out("MERGED", '%s: "%s": controller envelopes (mod wheel etc.) added' % (key[1], name))
                continue
            if nc.tag == "MidiClip" and same_name:
                changed_midi.add((key[0], name))
            clip = copy.deepcopy(nc)
            if clip.tag == "MidiClip":
                retarget_envelopes(clip, nt, mt)
            if same_name:  # changed on both sides: keep yours, add the Maschine's
                clip.find("Name").set("Value", name + " (from Maschine)")
            # the slot it has in the export, else the next free one
            target = None
            if i < len(mslots) and clip_of(mslots[i]) is None:
                target = mslots[i]
            else:
                target = next((s for s in mslots if clip_of(s) is None), None)
            if target is None:
                out("NOTE", '"%s" on %s: no free slot, not added' % (name, key[1]))
                continue
            if clip.tag == "AudioClip":  # the rendered file comes along, in its own folder
                rel = val(clip, "SampleRef/FileRef/RelativePath") or ""
                src = os.path.join(new_dir, rel)
                if not os.path.isfile(src):
                    out("NOTE", '"%s" on %s: audio file missing, not added' % (name, key[1]))
                    continue
                if rel not in files:
                    files[rel] = "Samples/Rendered/%s/%s" % (stamp, os.path.basename(rel))
                    os.makedirs(os.path.join(mine_dir, os.path.dirname(files[rel])), exist_ok=True)
                    shutil.copy2(src, os.path.join(mine_dir, files[rel]))
                fr = clip.find("SampleRef/FileRef")
                fr.find("RelativePath").set("Value", files[rel])
                p = fr.find("Path")
                if p is not None:
                    p.set("Value", os.path.join(mine_dir, files[rel]))
            value = target.find("ClipSlot/Value")
            for c in list(value):
                value.remove(c)
            value.append(clip)
            if same_name:
                changed += 1
            else:
                added += 1
            out("MERGED", '%s: "%s"%s' % (key[1], name, " (changed on the Maschine, yours kept)" if same_name else ""))

    # drum pads added on the Maschine: into your Drum Rack (else their notes play nothing)
    live_set = mine.find("LiveSet")
    next_id = int(val(live_set, "NextPointeeId", "1"))
    new_pads = 0
    for key, nt in new_tracks.items():
        mt = mine_tracks.get(key)
        mr, nr = (drum_rack(mt) if mt is not None else None), drum_rack(nt)
        if mr is None or nr is None:
            continue
        have = pads(mr)
        for note, (name, branch) in sorted(pads(nr).items(), key=lambda kv: -int(kv[0])):
            if note in have:
                if have[note][0] != name:
                    out("NOTE", '%s: pad "%s" is "%s" on the Maschine now; yours kept' % (key[1], have[note][0], name))
                continue
            b = copy.deepcopy(branch)
            next_id = renumber(b, next_id)
            # the rack's list ids must be unique too (Live: "corrupt ... Non-unique list ids")
            b.set("Id", str(max([int(x.get("Id", "-1")) for x in mr.find("Branches")] + [-1]) + 1))
            for fr in b.iter("FileRef"):  # samples live in this project now
                rel = val(fr, "RelativePath") or ""
                p = fr.find("Path")
                if rel.startswith("Samples/") and p is not None:
                    p.set("Value", os.path.join(mine_dir, rel))
            mr.find("Branches").append(b)
            new_pads += 1
            out("MERGED", '%s: new pad "%s"' % (key[1], name))
    if new_pads:
        live_set.find("NextPointeeId").set("Value", str(next_id))
        added += new_pads

    # samples of new MIDI instruments the set doesn't have yet (same file name: already there)
    new_samples = os.path.join(new_dir, "Samples")
    if os.path.isdir(new_samples):
        for f in os.listdir(new_samples):
            src = os.path.join(new_samples, f)
            dst = os.path.join(mine_dir, "Samples", f)
            if os.path.isfile(src) and not os.path.exists(dst):
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                shutil.copy2(src, dst)

    if added + changed + envelopes == 0:
        out("NOTE", "Your Live set already has everything from this export.")
        return 0
    backup = os.path.join(mine_dir, "Backup")
    os.makedirs(backup, exist_ok=True)
    base = os.path.splitext(os.path.basename(mine_path))[0]
    shutil.copy2(mine_path, os.path.join(backup, "%s [before Maschine update %s].als" % (base, stamp)))
    data = b'<?xml version="1.0" encoding="UTF-8"?>\n' + ET.tostring(mine, encoding="unicode").encode("utf-8")
    tmp = mine_path + ".tmp"
    with gzip.open(tmp, "wb") as f:
        f.write(data)
    os.replace(tmp, mine_path)
    out("SUMMARY", "%d new clip(s)/pad(s), %d changed on the Maschine (yours kept next to them)%s" % (
        added, changed, ", controller envelopes added to %d clip(s)" % envelopes if envelopes else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main())
