#!/usr/bin/env python3
"""Regenerates Packages/RelicCore/Sources/MinervaKit/Resources/fbneo-arcade.json
from FinalBurn Neo's arcade DAT: {"games": {zip: [title, parent, bios]}, "bios": [zip, ...]}.
Usage: scripts/update-arcade-titles.py"""
import json, pathlib, urllib.request, xml.etree.ElementTree as ET

DAT = "https://raw.githubusercontent.com/libretro/FBNeo/master/dats/FinalBurn%20Neo%20(ClrMame%20Pro%20XML%2C%20Arcade%20only).dat"
OUT = pathlib.Path(__file__).resolve().parent.parent / "Packages/RelicCore/Sources/MinervaKit/Resources/fbneo-arcade.json"

root = ET.fromstring(urllib.request.urlopen(DAT).read())
games = root.findall("game")
bios = sorted(g.get("name") for g in games if g.get("isbios") == "yes")
out = {"version": root.findtext("header/version"), "bios": bios, "games": {}}
for g in games:
    if g.get("isbios") == "yes":
        continue
    romof = g.get("romof")
    out["games"][g.get("name")] = [g.findtext("description"), g.get("cloneof"), romof if romof in bios else None]
OUT.write_text(json.dumps(out, ensure_ascii=False, separators=(",", ":"), sort_keys=True))
print(f"{len(out['games'])} games, {len(bios)} BIOS -> {OUT}")

# MAME, for arcade games FinalBurn Neo doesn't have: same shape, in mame-arcade.json.
# ponytail: MAME 2016's arcade list (libretro-database); games added to MAME since then have no title and stay hidden.
MAME = "https://raw.githubusercontent.com/libretro/libretro-database/master/metadat/mame/MAME%202016%20XML%20(Arcade%20Only).xml"
MAME_OUT = OUT.with_name("mame-arcade.json")
fbneo = set(out["games"]) | set(bios)
mame = ET.fromstring(urllib.request.urlopen(MAME).read())
machines = mame.findall("machine") or mame.findall("game")
mame_bios = sorted(m.get("name") for m in machines if m.get("isbios") == "yes")
mout = {"bios": mame_bios, "games": {}}
for m in machines:
    name = m.get("name")
    if (name in fbneo or m.get("isbios") == "yes" or m.get("isdevice") == "yes" or m.get("ismechanical") == "yes"
            or m.get("runnable") == "no"):
        continue
    romof = m.get("romof")
    mout["games"][name] = [m.findtext("description"), m.get("cloneof"), romof if romof in mame_bios else None]
MAME_OUT.write_text(json.dumps(mout, ensure_ascii=False, separators=(",", ":"), sort_keys=True))
print(f"MAME: {len(mout['games'])} games not in FinalBurn Neo, {len(mame_bios)} BIOS -> {MAME_OUT}")
