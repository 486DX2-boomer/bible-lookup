"""Generate mhc.tsv from CrossWire's public-domain Matthew Henry module.

Source: Matthew Henry's Complete Commentary on the Whole Bible, SWORD
module MHC (public domain, prepared from CCEL's text):
https://www.crosswire.org/ftpmirror/pub/sword/packages/rawzip/MHC.zip
Extract it and pass the directory holding ot.bzs, ot.bzv, ot.bzz and
the nt.* files.  Usage:

    python make-mhc-tsv.py modules/comments/zcom4/mhc ../kjv.tsv ../mhc.tsv

kjv.tsv supplies the KJV versification the module is indexed by.

Output is UTF-8, LF line endings, one row per section of commentary:

    book<TAB>ch1<TAB>v1<TAB>ch2<TAB>v2<TAB>title<TAB>para<TAB>para...

A section covers ch1:v1 through ch2:v2.  A chapter's introduction has
v1 = v2 = 0, and the book's introduction (with any volume preface) has
all four numbers 0.  Each paragraph is its own field.  Inline markup:

    _italic_                      emphasis, quotations, Greek and Hebrew
    *bold*                        headings within introductions
    {John 3:21|John iii. 21}      cross-reference: target, then the
                                  text as Henry wrote it

Henry's printed text of the KJV passage that opens each section is
dropped, since the reader shows it alongside.
"""

import html
import re
import struct
import sys
import zlib

OSIS_BOOKS = [
    ("Gen", "Genesis"), ("Exod", "Exodus"), ("Lev", "Leviticus"),
    ("Num", "Numbers"), ("Deut", "Deuteronomy"), ("Josh", "Joshua"),
    ("Judg", "Judges"), ("Ruth", "Ruth"), ("1Sam", "1 Samuel"),
    ("2Sam", "2 Samuel"), ("1Kgs", "1 Kings"), ("2Kgs", "2 Kings"),
    ("1Chr", "1 Chronicles"), ("2Chr", "2 Chronicles"), ("Ezra", "Ezra"),
    ("Neh", "Nehemiah"), ("Esth", "Esther"), ("Job", "Job"),
    ("Ps", "Psalms"), ("Prov", "Proverbs"), ("Eccl", "Ecclesiastes"),
    ("Song", "Song of Solomon"), ("Isa", "Isaiah"), ("Jer", "Jeremiah"),
    ("Lam", "Lamentations"), ("Ezek", "Ezekiel"), ("Dan", "Daniel"),
    ("Hos", "Hosea"), ("Joel", "Joel"), ("Amos", "Amos"),
    ("Obad", "Obadiah"), ("Jonah", "Jonah"), ("Mic", "Micah"),
    ("Nah", "Nahum"), ("Hab", "Habakkuk"), ("Zeph", "Zephaniah"),
    ("Hag", "Haggai"), ("Zech", "Zechariah"), ("Mal", "Malachi"),
    ("Matt", "Matthew"), ("Mark", "Mark"), ("Luke", "Luke"),
    ("John", "John"), ("Acts", "Acts"), ("Rom", "Romans"),
    ("1Cor", "1 Corinthians"), ("2Cor", "2 Corinthians"),
    ("Gal", "Galatians"), ("Eph", "Ephesians"), ("Phil", "Philippians"),
    ("Col", "Colossians"), ("1Thess", "1 Thessalonians"),
    ("2Thess", "2 Thessalonians"), ("1Tim", "1 Timothy"),
    ("2Tim", "2 Timothy"), ("Titus", "Titus"), ("Phlm", "Philemon"),
    ("Heb", "Hebrews"), ("Jas", "James"), ("1Pet", "1 Peter"),
    ("2Pet", "2 Peter"), ("1John", "1 John"), ("2John", "2 John"),
    ("3John", "3 John"), ("Jude", "Jude"), ("Rev", "Revelation"),
]
OSIS_NAMES = dict(OSIS_BOOKS)
OT_BOOKS = [name for _, name in OSIS_BOOKS[:39]]
NT_BOOKS = [name for _, name in OSIS_BOOKS[39:]]

TAG_RE = re.compile(r"<(/?)([\w:]+)([^>]*?)(/?)>")
ATTR_RE = re.compile(r'(\w+)="([^"]*)"')
OSIS_REF_RE = re.compile(r"^([1-3]?[A-Za-z]+)\.(\d+)(?:\.(\d+))?$")

warnings = []


def warn(msg):
    warnings.append(msg)


# --- SWORD zCom4 module --------------------------------------------------

def read_testament(moddir, name):
    """Return a list of entry strings ('' if empty) for one testament.

    The .bzv index has one 12-byte entry per key: block number, offset
    in the decompressed block, and length.  Linked verses (one comment
    covering several verses) share the same triple; return those as
    (triple, text) so callers can group them."""
    def load(ext):
        with open("%s/%s.%s" % (moddir, name, ext), "rb") as f:
            return f.read()
    bzs, bzv, bzz = load("bzs"), load("bzv"), load("bzz")
    blocks = {}

    def block(n):
        if n not in blocks:
            off, size, _ = struct.unpack_from("<III", bzs, n * 12)
            blocks[n] = zlib.decompress(bzz[off:off + size])
        return blocks[n]

    entries = []
    for i in range(0, len(bzv), 12):
        key = struct.unpack_from("<III", bzv, i)
        b, start, size = key
        text = block(b)[start:start + size].decode("utf-8") if size else ""
        entries.append((key, text))
    return entries


def keyed_entries(entries, books, verse_counts):
    """Label testament ENTRIES with KJV keys.

    Layout: module header, testament header, then per book a book
    header and per chapter a chapter header followed by its verses.
    Yield (book, chapter, verse, triple, text); chapter headers have
    verse 0 and book headers chapter 0."""
    i = 2
    for book in books:
        yield (book, 0, 0) + entries[i]
        i += 1
        for ch, count in enumerate(verse_counts[book], 1):
            yield (book, ch, 0) + entries[i]
            i += 1
            for v in range(1, count + 1):
                yield (book, ch, v) + entries[i]
                i += 1
    if i != len(entries):
        sys.exit("Index has %d entries, versification expects %d"
                 % (len(entries), i))


# --- OSIS to our markup --------------------------------------------------

def convert_ref(osis_ref):
    """Turn an osisRef such as Gen.1.31-Gen.2.3 into "Genesis 1:31-2:3"."""
    parts = osis_ref.split()[0].split("-") if osis_ref.strip() else [""]
    m = OSIS_REF_RE.match(parts[0])
    if not m or m.group(1) not in OSIS_NAMES:
        return None
    book, ch, v = OSIS_NAMES[m.group(1)], m.group(2), m.group(3)
    out = "%s %s" % (book, ch) + (":%s" % v if v else "")
    if len(parts) == 2:
        e = OSIS_REF_RE.match(parts[1])
        if not e:
            return None
        if OSIS_NAMES.get(e.group(1)) != book:
            return out              # cross-book range: keep its start
        ech, ev = e.group(2), e.group(3)
        if v and ev:
            out += "-%s" % ev if ech == ch else "-%s:%s" % (ech, ev)
        elif not v and not ev and ech != ch:
            out += "-%s" % ech
    return out


def clean(text):
    text = text.replace(" ", " ")
    return " ".join(text.split())


class Converter:
    """Turn a run of OSIS into paragraphs of our markup.

    Paragraph boundaries are the milestone <div sID/eID type="x-p"/>
    pairs, titles, and poetry lines.  A paragraph that opens with a
    superscript verse number is Henry's quotation of the KJV text; it
    is dropped and its verse numbers are recorded in .quoted."""

    def __init__(self, where):
        self.where = where
        self.paras = []         # list of (kind, text); kind is p or title
        self.quoted = []
        self.stack = []         # open inline elements: [tag, attrs, buf]
        self.buf = []
        self.starts_super = None

    def out(self, s):
        (self.stack[-1][2] if self.stack else self.buf).append(s)

    def flush(self, kind="p"):
        while self.stack:       # unclosed inline element: close it
            warn("%s: unclosed <%s>" % (self.where, self.stack[-1][0]))
            self.close(self.stack[-1][0])
        text = clean("".join(self.buf))
        self.buf = []
        # End-of-book debris: "<<<" after the last paragraph, and an
        # "Unabridged" title.
        text = re.sub(r"\s*<+$", "", text)
        if text == "Unabridged":
            text = ""
        if text:
            if kind == "p" and self.starts_super:
                self.quoted += [int(n) for n in
                                re.findall(r"\x01(\d+)\x02", text)]
            else:
                self.paras.append((kind, re.sub(r"\x01\d+\x02", "", text)))
        self.starts_super = None

    def close(self, tag):
        if not self.stack or self.stack[-1][0] != tag:
            warn("%s: stray </%s>" % (self.where, tag))
            return
        tag, attrs, buf = self.stack.pop()
        inner = "".join(buf)
        kind = attrs.get("type")
        if tag == "hi" and kind in ("italic", "bold", "underline"):
            # Bold only wraps transliterated Greek; treat as italic.
            nested = any(t == "hi" and a.get("type") in
                         ("italic", "bold", "underline")
                         for t, a, _ in self.stack)
            s = inner if nested or not inner.strip() else "_%s_" % inner
        elif tag == "hi" and kind == "small-caps":
            s = inner.upper()
        elif tag == "hi" and kind == "super":
            s = "\x01%s\x02" % inner.strip()
        elif tag == "reference":
            target = convert_ref(attrs.get("osisRef", ""))
            shown = clean(inner).replace("_", "")
            if target is None:     # Apocrypha (1Macc, Sir): plain text
                s = inner
            else:
                s = "{%s|%s}" % (target, shown)
        elif tag == "note":
            s = " [%s]" % inner.strip()
        elif tag == "title":
            s = inner
        else:
            s = inner
        if tag == "title":
            self.buf.append(s)
            self.flush("title")
        else:
            self.out(s)

    def feed(self, osis):
        pos = 0
        for m in TAG_RE.finditer(osis):
            self.text(osis[pos:m.start()])
            pos = m.end()
            closing, tag, rest, empty = m.groups()
            attrs = dict(ATTR_RE.findall(rest))
            if tag in ("div", "lg", "l", "chapter", "milestone"):
                if tag == "l" and closing:
                    self.flush()
                elif tag in ("div", "lg") or (tag == "l" and not closing):
                    if self.stack and tag == "div":
                        continue    # milestone inside inline: ignore
                    self.flush()
            elif tag == "title":
                if closing:
                    self.close("title")
                else:
                    self.flush()
                    self.stack.append(["title", attrs, []])
            elif tag in ("hi", "reference", "note"):
                if closing:
                    self.close(tag)
                elif not empty:
                    if (tag == "hi" and attrs.get("type") == "super"
                            and not self.stack
                            and not clean("".join(self.buf))):
                        self.starts_super = True
                    self.stack.append([tag, attrs, []])
            else:
                warn("%s: unknown tag <%s>" % (self.where, tag))
        self.text(osis[pos:])
        self.flush()
        return self

    def text(self, s):
        if s:
            # The module double-escapes a few entities (&amp;#167;).
            self.out(html.unescape(html.unescape(s)))


# --- Splitting entries into intros and sections -------------------------

PV_START = re.compile(r'<div[^>]*subType="x-preverse"[^>]*sID="[^"]*"[^>]*/>')
PV_END = re.compile(r'<div[^>]*subType="x-preverse"[^>]*eID="[^"]*"[^>]*/>')
# A section opens with its title and then the quoted verses.
SECTION_START = re.compile(r'<title type="x-s3">(?:(?!</title>).)*</title>'
                           r'(?:\s|<div[^>]*/>)*<hi type="super">')
INTRO_START = re.compile(r'<div[^>]*sID="[^"]*"[^>]*type="introduction"[^>]*/>')


def split_preverse(text):
    """Return (preverse, rest) of a verse entry's OSIS.

    The preverse block holds introductions, but in a few chapters it
    runs on over the first section; that part stays in REST."""
    s = PV_START.search(text)
    if not s:
        return "", text
    e = PV_END.search(text, s.end())
    if not e:
        sys.exit("Unterminated preverse block")
    pre = text[s.end():e.start()]
    rest = text[:s.start()] + text[e.end():]
    sec = SECTION_START.search(pre)
    if sec:
        pre, rest = pre[:sec.start()], pre[sec.start():] + rest
    return pre, rest


def paragraphs(paras):
    """Render (kind, text) pairs as paragraph fields."""
    return [("*%s*" % t.replace("_", "")) if k == "title" else t
            for k, t in paras]


def build(moddir, verse_counts):
    rows = []
    for name, books in (("ot", OT_BOOKS), ("nt", NT_BOOKS)):
        entries = read_testament(moddir, name)
        keyed = list(keyed_entries(entries, books, verse_counts))
        sections = []       # [book, ch1, v1, ch2, v2, triple, text]
        front = {}          # (book, ch) -> OSIS before the first section
        empty = set()       # (book, ch, v) of verses with no entry
        for book, ch, v, triple, text in keyed:
            if v == 0:
                front[(book, ch)] = front.get((book, ch), "") + text
                continue
            if triple[2] == 0:
                empty.add((book, ch, v))
                continue
            if sections and sections[-1][5] == triple \
                    and sections[-1][0] == book:
                sections[-1][3:5] = [ch, v]
                continue
            pre, rest = split_preverse(text)
            if pre:
                front[(book, ch)] = front.get((book, ch), "") + pre
            sections.append([book, ch, v, ch, v, triple, rest])
        seen = {}
        for s in sections:
            if s[5] in seen:
                warn("%s %d:%d: entry repeats %s %d:%d (non-adjacent link)"
                     % (s[0], s[1], s[2], *seen[s[5]]))
            seen[s[5]] = tuple(s[:3])

        # Front matter: book header + chapter header + preverse.  What
        # precedes the introduction div is book-level; the rest is the
        # chapter introduction.
        for book in books:
            book_osis = front.get((book, 0), "")
            for ch in range(1, len(verse_counts[book]) + 1):
                osis = front.get((book, ch), "")
                m = INTRO_START.search(osis)
                head, intro = (osis[:m.start()], osis[m.start():]) if m \
                    else (osis, "")
                if ch == 1:
                    book_osis += head
                else:
                    # Some intros lack the introduction div.
                    intro = head + intro
                paras = Converter("%s %d intro" % (book, ch)).feed(intro).paras
                if paras:
                    rows.append((book, ch, 0, ch, 0, "", paragraphs(paras)))
                elif ch != 1:
                    warn("%s %d: no chapter introduction" % (book, ch))
            paras = Converter("%s intro" % book).feed(book_osis).paras
            rows.append((book, 0, 0, 0, 0, "", paragraphs(paras)))

        pending = None
        for book, ch1, v1, ch2, v2, _, osis in sections:
            where = "%s %d:%d" % (book, ch1, v1)
            c = Converter(where).feed(osis)
            paras = c.paras
            # Henry titles a run of sections once; the rest have none.
            title = ""
            if paras and paras[0][0] == "title":
                title = paras.pop(0)[1].replace("_", "")
            body = paragraphs(paras)
            # A few sections are indexed a verse short, leaving that
            # verse with no entry; the verses quoted show the true range.
            # (Not every quoted verse number is marked, so a section
            # may quote fewer verses than it covers.)
            if c.quoted and ch1 == ch2:
                lo, hi = min(c.quoted), max(c.quoted)
                if lo < v1 and all((book, ch1, x) in empty
                                   for x in range(lo, v1)):
                    v1 = lo
                if hi > v2 and all((book, ch1, x) in empty
                                   for x in range(v2 + 1, hi + 1)):
                    v2 = hi
                if not v1 <= lo <= hi <= v2:
                    warn("%s-%d:%d: quotes verses %d-%d"
                         % (where, ch2, v2, lo, hi))
            if pending:
                # A section that was only quotation: its commentary
                # opens this one, so this one covers both.
                pb, pch, pv, ptitle = pending
                if pb == book:
                    ch1, v1, title = pch, pv, ptitle or title
                pending = None
            if not body:
                warn("%s: no commentary; merged into next section" % where)
                pending = (book, ch1, v1, title)
                continue
            rows.append((book, ch1, v1, ch2, v2, title, body))

    order = {b: i for i, b in enumerate(OT_BOOKS + NT_BOOKS)}
    rows.sort(key=lambda r: (order[r[0]], r[1], r[2]))
    return rows


def read_versification(kjv):
    counts = {}
    with open(kjv, encoding="utf-8") as f:
        for line in f:
            book, ch, v, _ = line.split("\t", 3)
            chapters = counts.setdefault(book, [])
            ch, v = int(ch), int(v)
            if len(chapters) < ch:
                chapters.append(0)
            chapters[ch - 1] = max(chapters[ch - 1], v)
    return counts


def validate(rows, verse_counts):
    problems = []
    books = {r[0] for r in rows}
    if len(books) != 66:
        problems.append("books: %d" % len(books))
    for r in rows:
        if any("\t" in f or "\n" in f for f in [r[5]] + r[6]):
            problems.append("%s %d:%d: tab or newline in text" % r[:3])
        if not r[6]:
            problems.append("%s %d:%d: empty row" % r[:3])
        for f in [r[5]] + r[6]:
            if f.count("{") != f.count("}") or re.search(r"[<>\x01\x02]", f):
                problems.append("%s %d:%d: leftover markup" % r[:3])
                break
    # Sections must not overlap; record coverage.
    covered = 0
    last = {}
    for book, ch1, v1, ch2, v2, _, _ in rows:
        if v1 == 0:
            continue
        if last.get(book, (0, 0)) >= (ch1, v1):
            problems.append("%s %d:%d: overlaps previous section"
                            % (book, ch1, v1))
        last[book] = (ch2, v2)
        if ch1 == ch2:
            covered += v2 - v1 + 1
        else:
            covered += verse_counts[book][ch1 - 1] - v1 + 1 + v2
            covered += sum(verse_counts[book][ch1:ch2 - 1])
    total = sum(sum(c) for c in verse_counts.values())
    return problems, covered, total


def main(moddir, kjv, dest):
    verse_counts = read_versification(kjv)
    rows = build(moddir, verse_counts)
    problems, covered, total = validate(rows, verse_counts)
    for w in warnings:
        print("warning:", w, file=sys.stderr)
    if problems:
        sys.exit("Validation failed:\n  " + "\n  ".join(problems[:50]))
    with open(dest, "w", encoding="utf-8", newline="\n") as out:
        for book, ch1, v1, ch2, v2, title, body in rows:
            out.write("\t".join([book, str(ch1), str(v1), str(ch2), str(v2),
                                 title] + body) + "\n")
    sections = sum(1 for r in rows if r[2] > 0)
    print("Wrote %d rows (%d sections covering %d of %d verses, %d warnings)"
          " to %s" % (len(rows), sections, covered, total, len(warnings),
                      dest))


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
