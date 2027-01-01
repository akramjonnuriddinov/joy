#!/usr/bin/env python3
"""Checks Languages/*.lproj against every text the compiler finds in the code. Run it after changing a text:
   python3 Tools/languages.py"""
import glob, json, plistlib, re, subprocess, sys, tempfile
from pathlib import Path

root = Path(__file__).resolve().parent.parent
with tempfile.TemporaryDirectory() as temp:
    build = subprocess.run(["swift", "build", "--package-path", root, "--scratch-path", temp + "/build", "-Xswiftc", "-DSHARE",
                            "-Xswiftc", "-emit-localized-strings", "-Xswiftc", "-emit-localized-strings-path", "-Xswiftc", temp],
                           capture_output=True, text=True)
    if build.returncode: sys.exit(build.stdout[-2000:] + build.stderr[-2000:])
    keys = {entry["key"] for file in glob.glob(temp + "/**/*.stringsdata", recursive=True)
            for table in json.load(open(file)).get("tables", {}).values() for entry in table}

def places(text):  # "%2$@" is the second value, wherever it stands
    found, n = [], 0
    for position, kind in re.findall(r"%(?:(\d+)\$)?(@|lld|%)", text):
        if kind == "%": continue
        n += 1
        found.append((int(position) if position else n, kind))
    return sorted(found)

bad = 0
for file in sorted(root.glob("Languages/*.lproj/Localizable.strings")):
    language = file.parent.stem
    if language == "en": continue
    texts = plistlib.loads(subprocess.run(["plutil", "-convert", "xml1", "-o", "-", file], capture_output=True, check=True).stdout)
    problems = [f"missing: {k}" for k in sorted(keys - texts.keys())] + [f"not used any more: {k}" for k in sorted(texts.keys() - keys)]
    problems += [f"different values: {k} | {v}" for k, v in texts.items() if places(k) != places(v)]
    print(language, len(texts), "texts,", len(problems), "problems", *problems, sep="\n  " if problems else " ")
    bad += len(problems)
sys.exit(bad > 0)
