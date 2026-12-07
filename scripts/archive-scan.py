#!/usr/bin/env python3
"""Scans Internet Archive for copies of Minerva's games, to find mirrors Relic can fall back on.

Steps, each resumable (state in a SQLite file, see --db):
  inventory  every "software" item of archive.org: id, size, formats (scrape API, ~150 calls)
  files      the game archives of each item that may hold some (metadata API, one call per item;
             only new or changed items on later runs)
  minerva    the file names of every Minerva folder (browse pages, refreshed after --minerva-days)
  match      which items hold which Minerva folders' games; writes MinervaKit/Resources/archive-items.json
             for Relic's consoles, and a report of every folder's coverage (--report)
  all        the four, in order

A file counts for a Minerva game when Relic would use it (ArchiveSource.mirror): same name without its
extension, the same format or a .7z/.rar for a .zip, at the item's root or in a folder named like the system.
When both are the same format, the size must also agree with Minerva's rounded one.

  python3 scripts/archive-scan.py all
  python3 scripts/archive-scan.py files --limit 200     # a quick sample
"""
import argparse
import concurrent.futures
import html
import json
import pathlib
import re
import sqlite3
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
PLATFORMS = ROOT / "Packages/RelicCore/Sources/MinervaKit/Platform.swift"
ITEMS_JSON = ROOT / "Packages/RelicCore/Sources/MinervaKit/Resources/archive-items.json"
# Shared between your account and the CI runner's: the first full pass (days) is done once, on either.
DEFAULT_DB = pathlib.Path("/Users/Shared/Relic/archive-scan.sqlite")
UA = {"User-Agent": "Relic/0.4 (archive-scan; +https://github.com/Opperiesen/relic)"}
MINERVA = "https://minerva-archive.org"

# What Relic can download from a mirror (ArchiveSource.archiveExtensions).
GAME_EXTENSIONS = ("zip", "7z", "rar", "chd", "rvz")
# IA's format names for those; CHD and RVZ show up as "Unknown".
GAME_FORMATS = {"ZIP", "7z", "RAR", "Unknown"}
MIN_ITEM_SIZE = 1_000_000
# An item is worth listing for a folder when it holds this many of its games, or this share of them.
MIN_HITS, MIN_SHARE = 10, 0.02
MAX_ITEMS = 5

SCHEMA = """
create table if not exists item (id text primary key, title text, size integer, formats text, collections text,
    seen_at integer, files_at integer, files_size integer, restricted integer default 0, error text);
create table if not exists file (item text, name text, stem text, ext text, size integer, md5 text);
create index if not exists file_stem on file(stem);
create index if not exists file_item on file(item);
create table if not exists mfolder (path text primary key, listed_at integer);
create table if not exists mfile (folder text, name text, stem text, ext text, size_text text, bytes integer);
create index if not exists mfile_stem on mfile(stem);
create index if not exists mfile_folder on mfile(folder);
create table if not exists meta (key text primary key, value text);
"""


def log(*args):
    print(time.strftime("%H:%M:%S"), *args, flush=True)


def get(url, as_json=True, tries=6):
    """GET with backoff on throttling and server errors."""
    for attempt in range(tries):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=120) as r:
                body = r.read()
            return json.loads(body) if as_json else body.decode("utf-8", "replace")
        except urllib.error.HTTPError as e:
            if e.code not in (429, 500, 502, 503, 504) or attempt == tries - 1:
                raise
        except (urllib.error.URLError, TimeoutError, ConnectionError):
            if attempt == tries - 1:
                raise
        time.sleep(min(300, 5 * 2 ** attempt))


def split_name(name):
    """(stem, extension) of a file name, folders aside."""
    base = name.rsplit("/", 1)[-1]
    if "." not in base:
        return base, ""
    stem, ext = base.rsplit(".", 1)
    return stem, ext.lower()


UNITS = {"B": 1, "KB": 1024, "MB": 1024 ** 2, "GB": 1024 ** 3, "TB": 1024 ** 4}


def size_bytes(text):
    m = re.match(r"([\d.]+)\s*([KMGT]?B)", text or "")
    return int(float(m.group(1)) * UNITS[m.group(2)]) if m else None


def db_open(path):
    path.parent.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(path, timeout=60)
    db.executescript(SCHEMA)
    # Both accounts write to it (journal files included).
    for p, mode in ((path.parent, 0o777), (path, 0o666)):
        try:
            p.chmod(mode)
        except PermissionError:
            pass
    return db


# MARK: inventory

def inventory(db):
    """Every software item, ~10,000 per call. Changed items (size) get their files read again."""
    now, cursor, total = int(time.time()), None, 0
    while True:
        params = {"q": "mediatype:software", "fields": "identifier,item_size,format,collection,title", "count": 10000}
        if cursor:
            params["cursor"] = cursor
        page = get("https://archive.org/services/search/v1/scrape?" + urllib.parse.urlencode(params))
        rows = []
        for d in page.get("items", []):
            formats = d.get("format") or []
            collections = d.get("collection") or []
            rows.append((d["identifier"], str(d.get("title") or "")[:300], int(d.get("item_size") or 0),
                         "|".join(formats if isinstance(formats, list) else [formats]),
                         "|".join(collections if isinstance(collections, list) else [collections]), now))
        db.executemany("""insert into item(id, title, size, formats, collections, seen_at) values (?,?,?,?,?,?)
            on conflict(id) do update set title=excluded.title, size=excluded.size, formats=excluded.formats,
            collections=excluded.collections, seen_at=excluded.seen_at""", rows)
        db.commit()
        total += len(rows)
        log(f"inventory: {total:,} / {page.get('total', 0):,}")
        cursor = page.get("cursor")
        if not cursor:
            break
        time.sleep(1)
    # Items gone from the archive: forget them and their files.
    gone = [r[0] for r in db.execute("select id from item where seen_at < ?", (now,))]
    db.executemany("delete from file where item = ?", [(g,) for g in gone])
    db.executemany("delete from item where id = ?", [(g,) for g in gone])
    db.commit()
    log(f"inventory done: {total:,} items, {len(gone):,} gone")


# MARK: files

def wanted_items(db, limit):
    """Items that may hold games and whose files weren't read since they last changed."""
    rows = db.execute("""select id, size, formats from item
        where size >= ? and (files_at is null or files_size is not size) order by size desc""", (MIN_ITEM_SIZE,))
    out = [(i, s) for i, s, f in rows if GAME_FORMATS & set((f or "").split("|"))]
    return out[:limit] if limit else out


def read_item(identifier):
    meta = get("https://archive.org/metadata/" + urllib.parse.quote(identifier))
    restricted = str((meta.get("metadata") or {}).get("access-restricted-item", "")).lower() == "true"
    files = []
    for f in meta.get("files") or []:
        stem, ext = split_name(f.get("name", ""))
        if f.get("source") == "original" and ext in GAME_EXTENSIONS and str(f.get("size", "")).isdigit():
            files.append((identifier, f["name"], stem, ext, int(f["size"]), f.get("md5")))
    return restricted, files


def files(db, limit, workers):
    todo = wanted_items(db, limit)
    log(f"files: {len(todo):,} items to read")
    done = 0
    with concurrent.futures.ThreadPoolExecutor(workers) as pool:
        futures = {pool.submit(read_item, i): (i, s) for i, s in todo}
        for future in concurrent.futures.as_completed(futures):
            identifier, size = futures[future]
            now = int(time.time())
            try:
                restricted, rows = future.result()
                db.execute("delete from file where item = ?", (identifier,))
                db.executemany("insert into file values (?,?,?,?,?,?)", rows)
                db.execute("update item set files_at=?, files_size=?, restricted=?, error=null where id=?",
                           (now, size, int(restricted), identifier))
            except Exception as e:  # noqa: BLE001 - one bad item must not stop days of scanning
                db.execute("update item set error=? where id=?", (str(e)[:200], identifier))
            # One short write per item: the database stays readable while days of scanning go on.
            db.commit()
            done += 1
            if done % 200 == 0 or done == len(todo):
                log(f"files: {done:,} / {len(todo):,}")


# MARK: minerva

ENTRY = re.compile(r'<div class="entry"')
ROM = re.compile(r'href="/rom\?id=\d+"[^>]*>([^<]+)</a>')
FOLDER = re.compile(r'href="/browse/(?:\./)?([^"]+)"[^>]*><strong>([^<]+)</strong>')
SIZE = re.compile(r"<span>([^<]*)</span>")


def browse(path):
    url = MINERVA + "/browse/" + "".join(urllib.parse.quote(p) + "/" for p in path.split("/") if p)
    page = get(url, as_json=False)
    folders, found = [], []
    for block in ENTRY.split(page)[1:]:
        size = SIZE.search(block)
        if m := ROM.search(block):
            found.append((html.unescape(m.group(1)), size.group(1) if size else ""))
        elif m := FOLDER.search(block):
            raw = urllib.parse.unquote(html.unescape(m.group(1))).strip("/")
            folders.append(raw)
    return folders, found


def minerva(db, max_age_days, root=""):
    """Every Minerva folder holding files, walked from `root`; folders listed recently are kept."""
    fresh = int(time.time()) - max_age_days * 86400
    queue, seen, pages = [root], set(), 0
    while queue:
        path = queue.pop()
        if path in seen:
            continue
        seen.add(path)
        listed = db.execute("select listed_at from mfolder where path = ?", (path,)).fetchone()
        if listed and listed[0] >= fresh:
            queue += [r[0] for r in db.execute("select path from mfolder where path like ? and path not like ?",
                                               (path + "/%" if path else "%", path + "/%/%" if path else "%/%"))]
            continue
        try:
            folders, found = browse(path)
        except Exception as e:  # noqa: BLE001
            log(f"minerva: skip {path!r}: {e}")
            continue
        pages += 1
        db.execute("delete from mfile where folder = ?", (path,))
        db.executemany("insert into mfile values (?,?,?,?,?,?)",
                       [(path, n, *split_name(n), s, size_bytes(s)) for n, s in found])
        db.execute("insert or replace into mfolder values (?, ?)", (path, int(time.time())))
        db.commit()
        queue += [f for f in folders if f not in seen]
        if pages % 50 == 0:
            log(f"minerva: {pages:,} pages read, {len(queue):,} to go")
        time.sleep(1)
    log(f"minerva done: {pages:,} pages read")


# MARK: match

def convertible(ia_ext, minerva_ext):
    return ia_ext == minerva_ext or (minerva_ext == "zip" and ia_ext in ("7z", "rar"))


def matches(db):
    """{minerva folder: {item: set(game names)}} for every file Relic would take from that item."""
    result = {}
    rows = db.execute("""select m.folder, m.name, m.ext, m.bytes, f.item, f.name, f.ext, f.size
        from mfile m join file f on f.stem = m.stem join item i on i.id = f.item where i.restricted = 0""")
    for folder, name, mext, mbytes, item, fname, fext, fsize in rows:
        system = folder.rsplit("/", 1)[-1]
        if "/" in fname and system not in fname:
            continue
        if not convertible(fext, mext):
            continue
        # Minerva shows sizes rounded to 3 digits: allow 1 % either way.
        if fext == mext and mbytes and abs(fsize - mbytes) > max(mbytes * 0.01, 1024):
            continue
        result.setdefault(folder, {}).setdefault(item, set()).add(name)
    return result


def pick(found, total):
    """Items in the order Relic should try them: each one adds the most games the previous ones lack."""
    chosen, covered = [], set()
    candidates = {i: g for i, g in found.items() if len(g) >= MIN_HITS or len(g) >= total * MIN_SHARE}
    while candidates and len(chosen) < MAX_ITEMS:
        item, games = max(candidates.items(), key=lambda kv: (len(kv[1] - covered), len(kv[1])))
        if not games - covered:
            break
        chosen.append(item)
        covered |= games
        del candidates[item]
    return chosen, covered


def relic_folders():
    text = PLATFORMS.read_text()
    prefix = {"ni": "No-Intro/", "rd": "Redump/", "tosec": "TOSEC/"}
    found = [prefix[f] + p for f, p in re.findall(r'\b(ni|rd|tosec)\("([^"]+)"\)', text)]
    found += re.findall(r'"((?:FinalBurn Neo|MAME)/[^"]+)"', text)
    return found


def match(db, report_path):
    found = matches(db)
    totals = dict(db.execute("select folder, count(*) from mfile group by folder"))
    report = []
    for folder, total in sorted(totals.items()):
        chosen, covered = pick(found.get(folder, {}), total)
        report.append({"folder": folder, "games": total, "covered": len(covered),
                       "items": [{"id": i, "games": len(found[folder][i])} for i in chosen]})
    by_folder = {r["folder"]: r for r in report}

    items = json.loads(ITEMS_JSON.read_text()) if ITEMS_JSON.exists() else {}
    for folder in relic_folders():
        r = by_folder.get(folder)
        if r and r["items"]:
            items[folder] = [i["id"] for i in r["items"]]
        elif r:
            items.pop(folder, None)
    ITEMS_JSON.write_text(json.dumps(items, indent=1, sort_keys=True, ensure_ascii=False) + "\n")

    if report_path:
        stats = {"items": db.execute("select count(*) from item").fetchone()[0],
                 "read": db.execute("select count(*) from item where files_at is not null").fetchone()[0],
                 "files": db.execute("select count(*) from file").fetchone()[0],
                 "at": time.strftime("%Y-%m-%d")}
        pathlib.Path(report_path).write_text(json.dumps({"stats": stats, "folders": report}, ensure_ascii=False))
    useful = sum(1 for r in report if r["items"])
    log(f"match: {useful:,} of {len(report):,} Minerva folders have a mirror; "
        f"{sum(1 for f in relic_folders() if f in items)} of Relic's {len(relic_folders())} folders")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("step", choices=["inventory", "files", "minerva", "match", "all"])
    parser.add_argument("--db", type=pathlib.Path, default=DEFAULT_DB)
    parser.add_argument("--limit", type=int, default=0, help="read at most this many items (files step)")
    parser.add_argument("--workers", type=int, default=3, help="items read at once (files step)")
    parser.add_argument("--minerva-days", type=int, default=30, help="re-read Minerva folders older than this")
    parser.add_argument("--minerva-root", default="", help="walk only this Minerva folder (minerva step)")
    parser.add_argument("--report", help="write the coverage report (JSON) here")
    args = parser.parse_args()
    db = db_open(args.db)
    if args.step in ("inventory", "all"):
        inventory(db)
    if args.step in ("files", "all"):
        files(db, args.limit, args.workers)
    if args.step in ("minerva", "all"):
        minerva(db, args.minerva_days, args.minerva_root)
    if args.step in ("match", "all"):
        match(db, args.report)


if __name__ == "__main__":
    sys.exit(main())
