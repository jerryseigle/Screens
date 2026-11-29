"""Usage: python3 Tests/Scripture/build_resource.py /path/to/engwebp_vpl.zip output_directory"""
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
SOURCE = "https://ebible.org/Scriptures/engwebp_vpl.zip"


def build(archive, destination):
    destination.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(archive) as package:
        xml = ElementTree.fromstring(package.read("engwebp_vpl.xml"))
        lines = package.read("engwebp_vpl.txt").decode("utf-8-sig").splitlines()
        notice = package.read("engwebp_about.htm")
    assert list(dict.fromkeys(v.attrib["b"] for v in xml)) == CODES
    assert len(BOOKS) == len(CODES) == 66
    assert len(xml) == len(lines) == 31103
    books = {code: i + 1 for i, code in enumerate(CODES)}
    rows = []
    for verse, line in zip(xml, lines):
        # eBible's text format has alternate book abbreviations; chapter, verse and content agree.
        match = re.fullmatch(r"\S+ (\d+):(\d+) (.*)", line)
        text = (verse.text or "").strip()
        assert match and match.groups() == (verse.attrib["c"], verse.attrib["v"], text)
        rows.append((books[verse.attrib["b"]], int(verse.attrib["c"]), int(verse.attrib["v"]), text))
    assert len({row[:2] for row in rows}) == 1189
    assert sum(bool(row[3]) for row in rows) == 31098
    db_path = destination / "WorldEnglishBible.sqlite"
    with sqlite3.connect(db_path) as database:
        database.executescript("""
            DROP TABLE IF EXISTS verse; DROP TABLE IF EXISTS book; DROP TABLE IF EXISTS source;
            CREATE TABLE book (id INTEGER PRIMARY KEY, name TEXT NOT NULL, code TEXT NOT NULL UNIQUE);
            CREATE TABLE verse (book_id INTEGER, chapter INTEGER, number INTEGER, text TEXT NOT NULL,
                                PRIMARY KEY(book_id, chapter, number)) WITHOUT ROWID;
            CREATE TABLE source (edition TEXT, url TEXT, archive_sha256 TEXT);
        """)
        database.executemany("INSERT INTO book VALUES (?, ?, ?)",
                             ((books[code], name, code) for code, name in zip(CODES, BOOKS)))
        database.executemany("INSERT INTO verse VALUES (?, ?, ?, ?)", rows)
        database.execute("INSERT INTO source VALUES (?, ?, ?)",
                         ("World English Bible Protestant Edition", SOURCE, hashlib.sha256(archive.read_bytes()).hexdigest()))
    (destination / "WorldEnglishBible-Notice.html").write_bytes(notice)
    print("Verified 66 books, 1,189 chapters, 31,103 verse records and 31,098 nonempty verses.")


if __name__ == "__main__":
    build(Path(sys.argv[1]), Path(sys.argv[2]))
