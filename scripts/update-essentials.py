#!/usr/bin/env python3
"""Resolves scripts/essentials-draft.json (hand-written "must-play" lists, ~30 games per console) to the exact
No-Intro / Redump titles Minerva has, and writes MinervaKit/Resources/essentials.json: {platform id: [title]}.
A title is the file name before its first " (", which is how GameCatalog keys a game. Arcade lists zip names.

Prints what it couldn't find or had to guess, so the draft can be fixed: python3 scripts/update-essentials.py
"""
import difflib
import html
import json
import pathlib
import re
import time
import urllib.parse
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
DRAFT = ROOT / "scripts/essentials-draft.json"
PLATFORMS = ROOT / "Packages/RelicCore/Sources/MinervaKit/Platform.swift"
OUT = ROOT / "Packages/RelicCore/Sources/MinervaKit/Resources/essentials.json"
UA = {"User-Agent": "Relic/0.3 (essentials script)"}


def folder_of(platform):
    m = re.search(r'id: "%s",.*?folders: \[(ni|rd)\("([^"]+)"\)' % re.escape(platform), PLATFORMS.read_text())
    if m:
        return ("No-Intro/" if m[1] == "ni" else "Redump/") + m[2]
    return "FinalBurn Neo/arcade" if platform == "arcade" else None


def names(folder):
    time.sleep(1)
    url = "https://minerva-archive.org/browse/" + "/".join(urllib.parse.quote(p) for p in folder.split("/")) + "/"
    page = urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=120).read().decode("utf-8", "replace")
    return [html.unescape(n) for n in re.findall(r'href="/rom\?id=\d+"[^>]*>([^<]+)</a>', page)]


def simple(s):
    return re.sub(r"[^a-z0-9]", "", s.lower())


def main():
    draft = json.loads(DRAFT.read_text())
    out = {}
    for platform, wanted in draft.items():
        folder = folder_of(platform)
        listing = names(folder)
        if platform == "arcade":
            zips = {n[:-4] for n in listing if n.endswith(".zip")}
            out[platform] = [z for z in wanted if z in zips]
            missing = [z for z in wanted if z not in zips]
            print(f"{platform}: {len(out[platform])}/{len(wanted)}" + (f"  missing {missing}" if missing else ""))
            continue
        titles = sorted({n.split(" (")[0] for n in listing if not n.startswith("[BIOS]")})
        by_simple = {simple(t): t for t in titles}
        resolved, notes = [], []
        for w in wanted:
            if w in titles:
                hit = w
            elif simple(w) in by_simple:
                hit = by_simple[simple(w)]
            else:
                close = difflib.get_close_matches(w, titles, n=1, cutoff=0.82)
                hit = close[0] if close else None
                notes.append(f"{w!r} -> {hit!r}")
            if hit and hit not in resolved:
                resolved.append(hit)
        out[platform] = resolved
        print(f"{platform}: {len(resolved)}/{len(wanted)}")
        for n in notes:
            print("   ", n)
    OUT.write_text(json.dumps(out, indent=1, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    main()
