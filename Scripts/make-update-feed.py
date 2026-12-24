#!/usr/bin/env python3
"""Makes the list of versions Screens reads to update itself, from the notes in WhatsNew.txt.

usage: make-update-feed.py <version> <build> <download address> <bytes> <signature> <WhatsNew.txt> <out.xml>
       make-update-feed.py --notes <version> <WhatsNew.txt>      prints one version's notes, for GitHub

Sign the file it writes with Sparkle's sign_update: Screens refuses a list that isn't signed.
"""
import re
import sys
from email.utils import formatdate
from xml.sax.saxutils import escape, quoteattr


def releases(path):
    found = {}
    current = None
    for line in open(path, encoding="utf-8"):
        line = line.strip()
        if line.startswith("## "):
            current = found.setdefault(line[3:], [])
        elif line.startswith("- ") and current is not None:
            current.append(line)
    return found


def number(version):
    return [int(part) for part in version.split(".")]


def main():
    if sys.argv[1:2] == ["--notes"]:
        version, path = sys.argv[2:]
        notes = releases(path).get(version)
        if not notes:
            sys.exit(f"Write what's new in {version} in {path} first.")
        print("\n".join(notes))
        return
    version, build, address, size, signature, path, out = sys.argv[1:]
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        sys.exit("A version is three numbers, such as 1.1.0.")
    all_notes = releases(path)
    if not all_notes.get(version):
        sys.exit(f"Write what's new in {version} in {path} first.")
    # Every version's notes go in, because someone several versions behind sees everything that changed since theirs.
    text = "\n".join(f"## {name}\n" + "\n".join(lines) for name, lines in all_notes.items() if number(name) <= number(version))
    with open(out, "w", encoding="utf-8") as file:
        file.write(f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>ChurchPolished Screens</title>
    <item>
      <title>Screens {version}</title>
      <link>https://churchpolished.com/screens/</link>
      <pubDate>{formatdate()}</pubDate>
      <sparkle:version>{escape(build)}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <description sparkle:format="plain-text">{escape(text)}</description>
      <enclosure url={quoteattr(address)} length={quoteattr(size)} type="application/octet-stream" sparkle:edSignature={quoteattr(signature)} />
    </item>
  </channel>
</rss>
""")


main()
