#!/usr/bin/env python3
"""Sanity checks for a generated .als: gzip + XML parse, unique set-wide ids,
NextPointeeId above them, slot counts matching scenes, group ids valid,
sample files present. Usage: validate_als.py <file.als>"""
import gzip
import os
import sys
import xml.etree.ElementTree as ET

path = sys.argv[1]
root = ET.fromstring(gzip.open(path).read())
ls = root.find("LiveSet")
problems = []


def global_tag(tag):
    return tag == "Pointee" or tag.endswith("Target") or tag.startswith("ControllerTargets.")


ids = [int(e.get("Id")) for e in root.iter() if "Id" in e.attrib and global_tag(e.tag)]
if len(ids) != len(set(ids)):
    problems.append(f"{len(ids) - len(set(ids))} duplicate set-wide ids")
for ref in root.iter("PointeeId"):
    if int(ref.get("Value")) not in set(ids):
        problems.append(f"PointeeId {ref.get('Value')} points nowhere")
main_env = ls.findall("MainTrack/AutomationEnvelopes/Envelopes/AutomationEnvelope")
if len(main_env) < 2:
    problems.append("main track lacks its tempo/time signature envelopes")
nxt = int(ls.find("NextPointeeId").get("Value"))
if ids and nxt <= max(ids):
    problems.append(f"NextPointeeId {nxt} <= max id {max(ids)}")

scenes = len(ls.find("Scenes"))
tracks = list(ls.find("Tracks"))
track_ids = {int(t.get("Id")) for t in tracks}
if len(track_ids) != len(tracks):
    problems.append("duplicate track ids")
groups = {int(t.get("Id")) for t in tracks if t.tag == "GroupTrack"}
base = os.path.dirname(path)
for t in tracks:
    name = t.find("Name/EffectiveName").get("Value")
    gid = int(t.find("TrackGroupId").get("Value"))
    if gid != -1 and gid not in groups:
        problems.append(f"{name}: group {gid} missing")
    if t.tag in ("ReturnTrack", "GroupTrack") and len(t.find("DeviceChain/FreezeSequencer/ClipSlotList")):
        problems.append(f"{name}: return track must have no freeze slots")
    slots = t.find("DeviceChain/MainSequencer/ClipSlotList")
    if slots is not None and len(slots) != scenes:
        problems.append(f"{name}: {len(slots)} slots for {scenes} scenes")
    gslots = t.find("Slots")
    if t.tag == "GroupTrack" and len(gslots) != scenes:
        problems.append(f"{name}: {len(gslots)} group slots for {scenes} scenes")
    clips = t.findall(".//ClipSlotList/ClipSlot/ClipSlot/Value/MidiClip")
    notes = len(t.findall(".//ClipSlotList//MidiNoteEvent"))
    devs = []
    for d in t.findall("DeviceChain/DeviceChain/Devices/*"):
        n = d.find("PluginDesc/*/PlugName")
        if n is None:
            n = d.find("PluginDesc/*/Name")
        devs.append(d.tag + (f"({n.get('Value')})" if n is not None else ""))
    print(f"  {t.tag:11s} id={t.get('Id'):>3s} group={gid:>3d} {name!r:26s} clips={len(clips)} notes={notes} {devs}")
    for sr in t.iter("SampleRef"):
        rel = sr.find("FileRef/RelativePath").get("Value")
        kind = sr.find("FileRef/RelativePathType").get("Value")
        if kind == "7":  # Live's built-in resources (e.g. Hybrid Reverb impulse responses)
            continue
        if not os.path.exists(os.path.join(base, rel)):
            problems.append(f"{name}: sample missing {rel}")

print(f"scenes={scenes} set-wide ids={len(ids)} NextPointeeId={nxt}")
print("OK" if not problems else "PROBLEMS:\n  " + "\n  ".join(problems))
sys.exit(1 if problems else 0)
