#!/usr/bin/env python3
"""Release notes from an annotated tag's message: writes notes.md (GitHub Release) and notes.html
(Sparkle's update window). Lines starting with "- " become a list; other lines, paragraphs.
Usage: scripts/release-notes.py <tag> <out-dir>"""
import html, pathlib, subprocess, sys

tag, out = sys.argv[1], pathlib.Path(sys.argv[2])
kind = subprocess.run(["git", "cat-file", "-t", tag], capture_output=True, text=True).stdout.strip()
text = subprocess.run(["git", "tag", "-l", "--format=%(contents:body)", tag], capture_output=True, text=True).stdout.strip() if kind == "tag" else ""
subject = subprocess.run(["git", "tag", "-l", "--format=%(contents:subject)", tag], capture_output=True, text=True).stdout.strip() if kind == "tag" else ""
text = "\n".join(filter(None, [subject, text]))
(out / "notes.md").write_text(text)

parts, items = [], []
for line in text.splitlines() + [""]:
    if line.startswith("- "):
        items.append(f"<li>{html.escape(line[2:])}</li>")
        continue
    if items:
        parts.append("<ul>" + "".join(items) + "</ul>")
        items = []
    if line.strip():
        parts.append(f"<p>{html.escape(line)}</p>")
style = "<style>body{font:13px -apple-system,sans-serif;color-scheme:light dark;margin:12px}ul{padding-left:18px}</style>"
(out / "notes.html").write_text(style + "".join(parts) if parts else "")
