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
