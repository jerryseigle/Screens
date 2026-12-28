#!/usr/bin/env python3
"""Adds a version to the list the versions page on churchpolished.com shows, newest first.

usage: make-version-list.py <list.json, or a file that isn't there yet> <version> <bytes> <YYYY-MM-DD> <WhatsNew.txt> <out.json>

A beta, such as 1.5.0-beta.1, has the notes of the version it will become. Putting a version in again replaces it.
"""
import json
import re
import subprocess
import sys
from pathlib import Path


def order(version):
    base, _, beta = version.partition("-beta.")
    # 1.5.0 comes after every beta of it.
    return [int(part) for part in base.split(".")] + [int(beta) if beta else sys.maxsize]


def main():
    current, version, size, date, notes, out = sys.argv[1:]
    if not re.fullmatch(r"\d+\.\d+\.\d+(-beta\.\d+)?", version) or not re.fullmatch(r"\d{4}-\d\d-\d\d", date):
        sys.exit("Give a version such as 1.5.0 or 1.5.0-beta.1, and a date such as 2026-12-28.")
    base, _, beta = version.partition("-")
    changes = subprocess.run([sys.executable, str(Path(__file__).with_name("make-update-feed.py")), "--notes", base, notes], check=True, capture_output=True, text=True).stdout
    versions = json.loads(Path(current).read_text())["versions"] if Path(current).exists() else []
    versions = [one for one in versions if one["version"] != version]
    versions.append({"version": version, "beta": bool(beta), "date": date, "bytes": int(size), "notes": [line[2:] for line in changes.splitlines()]})
    versions.sort(key=lambda one: order(one["version"]), reverse=True)
    Path(out).write_text(json.dumps({"versions": versions}, ensure_ascii=False, indent=1) + "\n")


main()
