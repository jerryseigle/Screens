"""Usage: python3 -I Tests/Scripture/build_king_james.py eng-kjv2006_vpl.zip eng-kjv2006_usfm.zip output_directory

Builds the King James Version that comes with Screens. Paragraph marks are left out, and each psalm's title is taken off
its first verse, so a verse on screen is only the verse."""
import hashlib
import re
import sqlite3
import sys
import zipfile
from pathlib import Path
from xml.etree import ElementTree

BOOKS = """
Genesis|Exodus|Leviticus|Numbers|Deuteronomy|Joshua|Judges|Ruth|1 Samuel|2 Samuel|1 Kings|2 Kings
1 Chronicles|2 Chronicles|Ezra|Nehemiah|Esther|Job|Psalms|Proverbs|Ecclesiastes|Song of Solomon
Isaiah|Jeremiah|Lamentations|Ezekiel|Daniel|Hosea|Joel|Amos|Obadiah|Jonah|Micah|Nahum
Habakkuk|Zephaniah|Haggai|Zechariah|Malachi|Matthew|Mark|Luke|John|Acts|Romans|1 Corinthians
2 Corinthians|Galatians|Ephesians|Philippians|Colossians|1 Thessalonians|2 Thessalonians|1 Timothy
2 Timothy|Titus|Philemon|Hebrews|James|1 Peter|2 Peter|1 John|2 John|3 John|Jude|Revelation
""".strip().replace("\n", "|").split("|")
CODES = """GEN EXO LEV NUM DEU JOS JDG RUT 1SA 2SA 1KI 2KI 1CH 2CH EZR NEH EST JOB PSA PRO ECC SNG
ISA JER LAM EZK DAN HOS JOL AMO OBA JON MIC NAM HAB ZEP HAG ZEC MAL MAT MRK LUK JHN ACT ROM
1CO 2CO GAL EPH PHP COL 1TH 2TH 1TI 2TI TIT PHM HEB JAS 1PE 2PE 1JN 2JN 3JN JUD REV""".split()
SOURCE = "https://ebible.org/Scriptures/eng-kjv2006_vpl.zip"


def plain(markup):
    """USFM words without their markers and Strong's numbers."""
    markup = re.sub(r"\\f .*?\\f\*", "", markup)
    markup = re.sub(r'\|[^\\]*(?=\\)', "", markup)
    markup = re.sub(r"\\\+?[a-z0-9]+\*?", " ", markup)
    return re.sub(r"\s+([,.;:?!])", r"\1", " ".join(markup.split()))


def psalm_titles(archive):
    titles, chapter = {}, 0
    with zipfile.ZipFile(archive) as package:
        name = next(n for n in package.namelist() if "PSA" in n)
        for line in package.read(name).decode("utf-8-sig").splitlines():
            if line.startswith("\\c "):
                chapter = int(line.split()[1])
            elif line.startswith("\\d "):
                titles[chapter] = plain(line[3:])
    return titles


def build(words, markup, destination):
    with zipfile.ZipFile(words) as package:
        xml = ElementTree.fromstring(package.read("eng-kjv2006_vpl.xml"))
        notice = package.read("eng-kjv2006_about.htm")
    titles = psalm_titles(markup)
    books = {code: i + 1 for i, code in enumerate(CODES)}
    assert list(dict.fromkeys(v.attrib["b"] for v in xml)) == CODES and len(BOOKS) == 66
    squeeze = lambda text: re.sub(r"\W", "", text).lower()
    rows, taken = [], 0
    for verse in xml:
        book, chapter, number = verse.attrib["b"], int(verse.attrib["c"]), int(verse.attrib["v"])
        text = " ".join((verse.text or "").replace("¶", " ").split())
        if book == "PSA" and number == 1 and chapter in titles:
            title = squeeze(titles[chapter])
            end = next((i for i in range(1, len(text) + 1) if squeeze(text[:i]) == title), None)
            assert end, (chapter, titles[chapter], text)
            text = text[end:].lstrip(" .,;:")
            taken += 1
        assert text and not set(text) & set("[]<>{}\\¶*"), (book, chapter, number, text)
        rows.append((books[book], chapter, number, text))
    assert len(rows) == 31102 and len({row[:2] for row in rows}) == 1189 and taken == len(titles)
    path = destination / "KingJamesBible.sqlite"
    path.unlink(missing_ok=True)
    with sqlite3.connect(path) as database:
        database.executescript("""
            CREATE TABLE book (id INTEGER PRIMARY KEY, name TEXT NOT NULL, code TEXT NOT NULL UNIQUE);
            CREATE TABLE verse (book_id INTEGER, chapter INTEGER, number INTEGER, text TEXT NOT NULL,
                                PRIMARY KEY(book_id, chapter, number)) WITHOUT ROWID;
            CREATE TABLE source (edition TEXT, url TEXT, archive_sha256 TEXT);
        """)
        database.executemany("INSERT INTO book VALUES (?, ?, ?)", ((books[c], n, c) for c, n in zip(CODES, BOOKS)))
        database.executemany("INSERT INTO verse VALUES (?, ?, ?, ?)", rows)
        database.execute("INSERT INTO source VALUES (?, ?, ?)",
                         ("King James Version", SOURCE, hashlib.sha256(words.read_bytes()).hexdigest()))
    (destination / "KingJamesBible-Notice.html").write_bytes(notice)
    print(f"Verified 66 books, 1,189 chapters, 31,102 verses and {taken} psalm titles.")


if __name__ == "__main__":
    build(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]))
