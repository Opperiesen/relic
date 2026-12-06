#!/usr/bin/env python3
"""Finds the Internet Archive items holding the same games as each Minerva folder in Platform.swift
and writes MinervaKit/Resources/archive-items.json: {"No-Intro/Nintendo - Game Boy Advance": ["id", ...]}.

An item counts by how many of the folder's file names (extension aside) it has, in a form Relic can turn
into Minerva's (same format, or a .7z/.rar for a .zip). Prints each folder's coverage.

Run it now and then, IA items come and go: python3 scripts/update-archive-items.py
"""
import html
import json
import pathlib
import re
import sys
import time
import urllib.parse
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
PLATFORMS = ROOT / "Packages/RelicCore/Sources/MinervaKit/Platform.swift"
OUT = ROOT / "Packages/RelicCore/Sources/MinervaKit/Resources/archive-items.json"
UA = {"User-Agent": "Relic/0.3 (archive-items script)"}
KEEP = 3


def get(url, as_json=True):
    time.sleep(1)  # be gentle with both sites
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=120) as r:
        body = r.read()
    return json.loads(body) if as_json else body.decode("utf-8", "replace")


def stem(name):
    base = name.split("/")[-1]
    return base.rsplit(".", 1)[0] if "." in base else base


def ext(name):
    return name.rsplit(".", 1)[-1].lower() if "." in name else ""


def convertible(ia_name, minerva_ext):
    e = ext(ia_name)
    return e == minerva_ext or (minerva_ext == "zip" and e in ("7z", "rar"))


def folders():
    text = PLATFORMS.read_text()
    return [("No-Intro/" + m) for m in re.findall(r'ni\("([^"]+)"\)', text)] + \
           [("Redump/" + m) for m in re.findall(r'rd\("([^"]+)"\)', text)]


def minerva_names(folder):
    url = "https://minerva-archive.org/browse/" + "/".join(urllib.parse.quote(p) for p in folder.split("/")) + "/"
    page = get(url, as_json=False)
    return [html.unescape(n) for n in re.findall(r'href="/rom\?id=\d+"[^>]*>([^<]+)</a>', page)]


def candidates(system):
    words = re.findall(r"[A-Za-z0-9]+", re.sub(r"\[.*?\]|\(.*?\)|NKit RVZ", " ", system))
    words = [w for w in words if w.lower() not in ("nintendo", "sega", "sony", "nec", "snk", "atari", "bandai", "coleco")] or words
    query = "title:(%s) AND (title:(no-intro) OR title:(redump) OR title:(myrient) OR title:(nointro)) AND mediatype:software" % " ".join(words)
    url = "https://archive.org/advancedsearch.php?" + urllib.parse.urlencode(
        {"q": query, "fl[]": "identifier", "rows": 15, "output": "json", "sort[]": "downloads desc"})
    return [d["identifier"] for d in get(url).get("response", {}).get("docs", [])]


def item_stems(identifier, system, minerva_ext):
    try:
        meta = get("https://archive.org/metadata/" + urllib.parse.quote(identifier))
    except Exception as e:  # noqa: BLE001
        print("   skip", identifier, e, file=sys.stderr)
        return set()
    return {stem(f["name"]) for f in meta.get("files", [])
            if f.get("source") == "original" and ("/" not in f["name"] or system in f["name"])
            and convertible(f["name"], minerva_ext)}


def main():
    result = json.loads(OUT.read_text()) if OUT.exists() else {}
    for folder in folders():
        system = folder.split("/", 1)[1]
        names = minerva_names(folder)
        if not names:
            print(folder, "no Minerva listing")
            continue
        wanted = {stem(n) for n in names}
        minerva_ext = ext(names[0])
        scored = []
        for identifier in candidates(system):
            hits = wanted & item_stems(identifier, system, minerva_ext)
            print(f"  {identifier}: {len(hits)}", file=sys.stderr)
            if len(hits) >= max(10, len(wanted) // 50):
                scored.append((len(hits), identifier, hits))
        scored.sort(key=lambda s: s[0], reverse=True)
        kept = scored[:KEEP]
        covered = set().union(*(s[2] for s in kept)) if kept else set()
        if kept:
            result[folder] = [s[1] for s in kept]
        else:
            result.pop(folder, None)
        print(f"{folder}: {len(covered)}/{len(wanted)} ({100 * len(covered) // len(wanted)} %) {[s[1] for s in kept]}", flush=True)
        OUT.write_text(json.dumps(result, indent=1, sort_keys=True, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    main()
