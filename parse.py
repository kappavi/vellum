#!/usr/bin/env python3
# /// script
# requires-python = ">=3.9"
# dependencies = ["pymupdf", "ebooklib", "beautifulsoup4", "lxml", "pillow", "ocrmac"]
# ///
"""
parse.py — Convert a light-novel PDF into a clean, reflowable JSON document
(plus extracted illustration images) for the Vellum reader app.

Output layout (under --out, default ./parsed):
    parsed/<book-id>/book.json        # text + structure, small
    parsed/<book-id>/images/*.{jpg,png}

The JSON shape (consumed by the Flutter app):
    {
      "id": "cote-year-2-volume-9",
      "title": "...",
      "source_pdf": "COTE-Year-2-Volume-9-LIGHT.pdf",
      "cover": "images/img_5791.jpg",        # may be null
      "chapters": [
        { "title": "Chapter 1: Signs of Momentum",
          "blocks": [
            { "type": "para",  "text": "..." },
            { "type": "image", "src": "images/img_75.jpg", "w": 612, "h": 864 },
            { "type": "scene_break", "label": "2" }   # label optional
          ] }
      ]
    }

Usage:
    python parse.py data/COTE-Year-2-Volume-9-LIGHT.pdf
    python parse.py book.pdf --out parsed --title "My Title"

Tuning constants live in the CONFIG block below — they are calibrated for this
COTE volume but exposed so other books can be adjusted without touching logic.
"""
import argparse
import json
import re
import shutil
import sys
from pathlib import Path

import fitz  # PyMuPDF


# ---------------------------------------------------------------------------
# CONFIG — heuristics. Calibrated against the COTE volumes (Times 14pt body,
# 17pt headings, 30pt drop-caps/dividers, footer watermark at the page bottom).
# ---------------------------------------------------------------------------
HEADING_MIN_SIZE = 16.5   # >= this (but < BIG) => chapter/section heading line
BIG_SIZE         = 24.0   # >= this => drop-cap letter (body) or lone-digit divider
FOOTER_BAND_PT   = 64     # strip text/images whose top is within this of page bottom
MIN_ILLO_PX      = 150    # images smaller than this (either dim) are decorative, skip
WORD_END_RE      = re.compile(r"[A-Za-z]-$")   # trailing hyphen => de-hyphenate join
# A closing curly quote ” immediately followed (any spacing) by an opening curly quote “
# marks two separate spoken lines — split them into separate paragraphs, the way a
# printed book gives each utterance its own indented line. (Narration→quote is ". “",
# never "” “", so this doesn't break quote-plus-narration paragraphs.)
DIALOGUE_SPLIT   = re.compile(r"(?<=”)\s*(?=“)")
# EPUB volumes split a chapter into a landing page + "Part N" files, each with its own
# <h1>. Treat a "Part N" / "Section N" heading as an in-chapter divider, not a new chapter.
PART_HEADING     = re.compile(r"(?i)^(part|section)\s+[\divxlc]+\b")
# Table-of-contents entries whose content is navigation/boilerplate, not reading material.
# A short standalone paragraph like this is a chapter title (fan EPUBs often lack headings).
CHAPTER_LINE     = re.compile(r"(?i)^(chapter\s*\d+|prologue|epilogue|interlude|extra chapter)\b")
SENTENCE_END     = re.compile(r"[.!?…\"”’)\]』】~—\-:*]\s*$")
SKIP_TOC_TITLE   = re.compile(r"(?i)^(table of contents( page)?|contents|document outline|newsletter)$")

# --- OCR path (image-only PDFs, e.g. flipbook exports with no text layer) -----
# Apple's Vision framework (via ocrmac) reads each rendered page. Vision returns
# normalized boxes (x, y, w, h) with the origin at the BOTTOM-LEFT, so a larger y
# is higher up the page. Constants below are calibrated against this COTE volume
# (running header at y≈0.96, footer watermark + page number at y≈0.035).
OCR_DPI          = 150     # render resolution; Vision reads this clean type at conf ~1.0
OCR_HEADER_Y     = 0.93    # body region is BELOW the running header …
OCR_FOOTER_Y     = 0.07    # … and ABOVE the footer band
# Full-page illustration detection by ink/colour coverage of the rendered page —
# more reliable than word count, because colour art often carries an overlaid
# caption. Text pages measure ≤6% inked / ~0% saturated; colour plates 60-85%
# saturated; greyscale interior art ~11% inked but with little text. So: lots of
# colour ⇒ art, OR heavily inked with few words ⇒ art (dense prose never both).
OCR_ILLO_COLOR   = 0.15    # saturated-pixel fraction above this ⇒ colour illustration
OCR_ILLO_DARK    = 0.085   # inked-pixel fraction above this (with few words) ⇒ illustration
OCR_ILLO_WORDS   = 40      # …"few words": an art page's caption stays under this
OCR_PARA_GAP     = 1.4     # new paragraph when the gap to the previous line exceeds this×median
OCR_INDENT_DELTA = 0.012   # …or when the line is first-line-indented past the flush-left margin
OCR_HEADING_H    = 1.30    # a top-of-page line this much taller than the median body line is
OCR_HEADING_TOP  = 0.75    #   the rendered chapter title/number (skip it; TOC supplies the text)
PAGENUM_RE       = re.compile(r"\d+")
# TOC rows and chapter openers are prefixed with a decorative bullet glyph that OCRs as
# stray junk ("E Chapter 1", "• Epilogue", "2 Prologue"). Strip leading 1-char / non-letter
# tokens until the real title word.
TOC_SECTION_LABELS = ("main story", "short stories", "closing notes", "year 3", "contents")


def prettify_title(stem: str) -> str:
    """Turn a filename stem into a human title (best-effort default)."""
    s = stem.replace("_", " ").replace("-", " ")
    s = re.sub(r"\bLIGHT\b", "", s, flags=re.I)
    return re.sub(r"\s+", " ", s).strip()


def slugify(stem: str) -> str:
    s = re.sub(r"\bLIGHT\b", "", stem, flags=re.I)
    s = re.sub(r"[^A-Za-z0-9]+", "-", s).strip("-").lower()
    return s or "book"


def line_text_and_size(line):
    """Concatenate a line's spans; return (text, max_font_size)."""
    text = "".join(s["text"] for s in line["spans"])
    size = max((s["size"] for s in line["spans"]), default=0.0)
    return text, size


def classify_line(text, size):
    """Return one of: 'heading', 'divider', 'body' (or None to drop)."""
    stripped = text.strip()
    if not stripped:
        return None
    if size >= BIG_SIZE:
        # 30pt: a lone digit is a section divider; anything else is a drop-cap
        # letter that belongs to the body text that follows it.
        return "divider" if stripped.isdigit() else "body"
    if size >= HEADING_MIN_SIZE:
        return "heading"
    return "body"


class BookBuilder:
    """Accumulates chapters/blocks while honoring heading/divider boundaries."""

    def __init__(self, title, source, book_id, author=None):
        self.doc = {"id": book_id, "title": title, "author": author, "source": source,
                    "cover": None, "chapters": []}
        self.cur = None                 # current chapter dict
        self.pending_heading = []        # accrued consecutive heading lines

    # -- chapter / heading management -------------------------------------
    def _ensure_chapter(self):
        if self.cur is None:
            self.cur = {"title": "Front Matter", "blocks": []}
            self.doc["chapters"].append(self.cur)

    def _flush_heading(self):
        """Consecutive heading lines collected so far start a NEW chapter."""
        if self.pending_heading:
            title = " ".join(t.strip() for t in self.pending_heading).strip()
            title = re.sub(r"\s+", " ", title)
            self.cur = {"title": title, "blocks": []}
            self.doc["chapters"].append(self.cur)
            self.pending_heading = []

    def add_heading_line(self, text):
        # Don't flush yet: a title may span several lines ("Chapter 1:" /
        # "Signs of Momentum"). They accumulate until real body text arrives.
        self.pending_heading.append(text)

    def start_chapter(self, title):
        """Begin a chapter explicitly (EPUB table-of-contents mode)."""
        self.pending_heading = []
        self.cur = {"title": title, "blocks": []}
        self.doc["chapters"].append(self.cur)

    def add_divider(self, label):
        self._flush_heading()
        self._ensure_chapter()
        last = self.cur["blocks"][-1] if self.cur["blocks"] else None
        if label is None and last is None:
            return                      # a bare rule right under a chapter title
        if (label and last and last["type"] == "scene_break"
                and (last.get("label") or "").lower() == label.lower()):
            return                      # same labelled divider twice in a row (TOC + body heading)
        block = {"type": "scene_break"}
        if label:
            block["label"] = label
        self.cur["blocks"].append(block)

    def add_paragraph(self, lines):
        if not lines:
            return
        self._flush_heading()   # body after a heading => commit that chapter
        self._ensure_chapter()
        text = join_lines(lines)
        # One block may hold several run-together utterances; give each its own paragraph.
        for part in (p.strip() for p in DIALOGUE_SPLIT.split(text)):
            if part:
                self.cur["blocks"].append({"type": "para", "text": part})

    def add_image(self, src, w, h):
        self._flush_heading()
        self._ensure_chapter()
        self.cur["blocks"].append({"type": "image", "src": src,
                                   "w": int(w), "h": int(h)})


def join_lines(lines):
    """Join the visual lines of one paragraph, de-hyphenating line breaks."""
    out = ""
    for ln in lines:
        ln = ln.strip()
        if not ln:
            continue
        if not out:
            out = ln
        elif WORD_END_RE.search(out):
            out = out[:-1] + ln          # de-hyphenate
        else:
            out = out + " " + ln
    return re.sub(r"\s+", " ", out).strip()


def collect_page_items(page, page_h):
    """Return reading-ordered items for a page:
       ('text_block', y, [(class, text)])  or  ('image', y, xref, w, h)."""
    items = []
    footer_y = page_h - FOOTER_BAND_PT
    data = page.get_text("dict")

    for b in data["blocks"]:
        if b["type"] != 0:
            continue
        y0 = b["bbox"][1]
        if y0 >= footer_y:                 # footer watermark / page number
            continue
        classified = []
        for line in b["lines"]:
            text, size = line_text_and_size(line)
            cls = classify_line(text, size)
            if cls:
                classified.append((cls, text))
        if classified:
            items.append(("text_block", y0, classified))

    # images, positioned by their on-page rectangle
    for img in page.get_images(full=True):
        xref = img[0]
        for rect in page.get_image_rects(xref):
            if rect.width < MIN_ILLO_PX or rect.height < MIN_ILLO_PX:
                continue                   # decorative / footer rule
            if rect.y0 >= footer_y:
                continue
            items.append(("image", rect.y0, xref, rect.width, rect.height))

    items.sort(key=lambda it: it[1])
    return items


def process_text_block(builder, classified):
    """Emit headings/dividers/paragraphs from one block's classified lines."""
    body_buf = []
    for cls, text in classified:
        if cls == "body":
            body_buf.append(text)
            continue
        # a non-body line ends the current paragraph run
        builder.add_paragraph(body_buf)
        body_buf = []
        if cls == "heading":
            builder.add_heading_line(text)
        elif cls == "divider":
            builder.add_divider(text.strip())
    builder.add_paragraph(body_buf)


def extract_image(doc, xref, images_dir, saved, book_id):
    """Extract an image xref once; return (relpath, ext). Cached via `saved`.

    Filenames are prefixed with the book id so they stay unique once the app
    flattens every book's resources into one bundle (no cross-book collisions)."""
    if xref in saved:
        return saved[xref]
    info = doc.extract_image(xref)
    ext = info.get("ext", "png")
    name = f"{book_id}-img{xref}.{ext}"
    (images_dir / name).write_bytes(info["image"])
    rel = f"images/{name}"
    saved[xref] = (rel, ext)
    return saved[xref]


# ---------------------------------------------------------------------------
# OCR path — for PDFs with no text layer (scanned / flipbook-rendered pages).
# ---------------------------------------------------------------------------
def _median(xs, default=0.0):
    s = sorted(xs)
    return s[len(s) // 2] if s else default


def _has_text_layer(doc, sample=15):
    """True if the PDF carries selectable text (so the fast text path applies)."""
    pages = min(sample, doc.page_count)
    chars = sum(len(doc[i].get_text("text").strip()) for i in range(pages))
    return chars > 40 * pages          # a handful of chars/page ⇒ real text layer


def _render(doc, pno, dpi=OCR_DPI):
    """Render a page to a Pillow image (Vision reads Pillow images directly)."""
    from PIL import Image
    pix = doc[pno].get_pixmap(dpi=dpi)
    return Image.frombytes("RGB", (pix.width, pix.height), pix.samples)


def _coverage(img):
    """(inked_fraction, saturated_fraction) of a page — cheap proxy for 'is this a
    picture?'. Downsampled first; text pages are near-white, art pages are not."""
    small = img.resize((100, 140))
    gray = small.convert("L").getdata()
    sat = [p[1] for p in small.convert("HSV").getdata()]
    n = len(gray)
    dark = sum(1 for v in gray if v < 160) / n
    color = sum(1 for s in sat if s > 60) / n
    return dark, color


def ocr_lines(doc, pno):
    """OCR one page. Returns (body, footer_num, dark, color): body is the list of
    (x, y, w, h, text) lines between header and footer, sorted top→bottom;
    footer_num is the printed page number from the footer band (or None); dark/color
    are the page's ink/colour coverage used to spot full-page illustrations."""
    from ocrmac import ocrmac
    img = _render(doc, pno)
    dark, color = _coverage(img)
    raw = ocrmac.OCR(img, recognition_level="accurate").recognize()
    body, footer_num = [], None
    for text, _conf, (x, y, w, h) in raw:
        if y >= OCR_HEADER_Y:                      # running header — drop
            continue
        if y <= OCR_FOOTER_Y:                      # footer: page number lives here
            if footer_num is None and x > 0.55:    # number sits in the outer margin
                m = PAGENUM_RE.search(text)
                if m:
                    footer_num = int(m.group())
            continue
        body.append((x, y, w, h, text))
    body.sort(key=lambda r: -r[1])                 # bottom-left origin ⇒ top = high y
    return body, footer_num, dark, color


def _clean_toc_title(text):
    """Strip the leading decorative-bullet OCR junk from a TOC row / heading."""
    toks = text.split()
    while toks and (len(toks[0]) <= 1 or not toks[0][0].isalpha()):
        toks.pop(0)
    return " ".join(toks).strip()


def parse_toc(body):
    """If this page is the Table of Contents, return an ordered list of
    (printed_page, title); else None. Titles sit in the left column, page
    numbers in the right — pair them by nearest row (y)."""
    joined = " ".join(t for *_, t in body).lower()
    if "table of contents" not in joined and "contents" not in joined:
        return None
    titles = [(y, t) for (x, y, w, h, t) in body
              if x < 0.55 and any(c.isalpha() for c in t)]
    nums = []
    for (x, y, w, h, t) in body:
        if x > 0.75:
            m = PAGENUM_RE.search(t)
            if m:
                nums.append((y, int(m.group())))
    out, seen = [], set()
    for y, t in titles:
        if not nums:
            break
        ny, nval = min(nums, key=lambda n: abs(n[0] - y))
        if abs(ny - y) > 0.02:                      # no page number on this row → section label
            continue
        title = _clean_toc_title(t)
        low = title.lower()
        if not title or nval in seen or any(lbl in low for lbl in TOC_SECTION_LABELS):
            continue
        seen.add(nval)
        out.append((nval, title))
    return out or None


def parse_pdf_ocr(pdf_path, out_dir, title=None):
    """Parse an image-only PDF by OCR-ing every page (Apple Vision via ocrmac).

    Chapters come from the OCR'd Table of Contents (authoritative titles + printed
    start pages); each page's printed number is read from its footer, so chapter
    breaks land exactly even when the pdf↔printed page offset drifts. Sparse pages
    are treated as full-page illustrations; paragraphs are rebuilt from line gaps
    and first-line indents, and run across page boundaries."""
    pdf_path = Path(pdf_path)
    doc = fitz.open(pdf_path)
    book_id = slugify(pdf_path.stem)
    title = title or (doc.metadata.get("title") or "").strip() or prettify_title(pdf_path.stem)

    book_dir = out_dir / book_id
    images_dir = book_dir / "images"
    images_dir.mkdir(parents=True, exist_ok=True)

    print(f"  OCR: image-only PDF, reading {doc.page_count} pages with Apple Vision…")
    pages = []                        # per page: (body_lines, footer_num, dark, color)
    toc = None
    for pno in range(doc.page_count):
        body, fnum, dark, color = ocr_lines(doc, pno)
        pages.append((body, fnum, dark, color))
        if toc is None and pno < 30:
            toc = parse_toc(body)
            if toc:
                toc_page = pno
        if pno % 25 == 24:
            print(f"       …{pno + 1}/{doc.page_count}")
    chapter_at = dict(toc or [])       # printed_page → clean title
    if toc:
        print(f"       TOC: {len(toc)} chapters "
              f"({', '.join(t for _, t in toc[:3])}…)")
    else:
        print("       (no TOC found — one continuous chapter)")

    builder = BookBuilder(title, pdf_path.name, book_id)
    run = []                           # running paragraph, carried across pages
    used_starts = set()

    def flush():
        if run:
            builder.add_paragraph(list(run))
            run.clear()

    for pno, (body, fnum, dark, color) in enumerate(pages):
        if toc and pno == toc_page:
            continue                   # don't fold the contents page into the body
        words = sum(len(t.split()) for *_, t in body)
        is_start = fnum in chapter_at and fnum not in used_starts
        is_illo = color > OCR_ILLO_COLOR or (dark > OCR_ILLO_DARK and words < OCR_ILLO_WORDS)

        if pno == 0 or (is_illo and not is_start):
            flush()                    # cover / full-page illustration
            name = f"{book_id}-p{pno}.png"
            _render(doc, pno).save(images_dir / name)
            im = doc[pno].rect
            if pno != 0:
                builder.add_image(f"images/{name}", int(im.width), int(im.height))
            else:
                builder.doc["cover"] = f"images/{name}"
            continue

        if is_start:
            used_starts.add(fnum)
            flush()
            builder.add_heading_line(chapter_at[fnum])

        med_h = _median([r[3] for r in body], 0.02)
        gaps = [body[i - 1][1] - body[i][1] for i in range(1, len(body))]
        med_gap = _median([g for g in gaps if g > 0], 0.02)
        left = min((x for (x, y, w, h, t) in body), default=0.1)
        prev_y = None
        for (x, y, w, h, t) in body:
            if is_start and y > OCR_HEADING_TOP and h > OCR_HEADING_H * med_h:
                continue               # rendered chapter title/number — TOC supplies it
            new_para = False
            if prev_y is None:
                if run and x > left + OCR_INDENT_DELTA:
                    new_para = True    # first line of page, indented ⇒ new paragraph
            elif (prev_y - y) > med_gap * OCR_PARA_GAP or x > left + OCR_INDENT_DELTA:
                new_para = True
            if new_para:
                flush()
            run.append(t)
            prev_y = y
    flush()

    if not builder.doc["cover"]:
        name = f"{book_id}-p0.png"
        _render(doc, 0).save(images_dir / name)
        builder.doc["cover"] = f"images/{name}"
    n_images = sum(b["type"] == "image" for c in builder.doc["chapters"] for b in c["blocks"])
    return write_and_summarize(builder, book_dir, book_id, n_images)


def parse_pdf(pdf_path, out_dir, title=None):
    pdf_path = Path(pdf_path)
    doc = fitz.open(pdf_path)

    if not _has_text_layer(doc):
        doc.close()
        return parse_pdf_ocr(pdf_path, out_dir, title)

    book_id = slugify(pdf_path.stem)
    title = title or (doc.metadata.get("title") or "").strip() or prettify_title(pdf_path.stem)

    book_dir = out_dir / book_id
    images_dir = book_dir / "images"
    images_dir.mkdir(parents=True, exist_ok=True)

    builder = BookBuilder(title, pdf_path.name, book_id)
    saved = {}
    first_image_rel = None

    for pno in range(doc.page_count):
        page = doc[pno]
        page_h = page.rect.height
        for item in collect_page_items(page, page_h):
            if item[0] == "text_block":
                process_text_block(builder, item[2])
            else:                          # image
                _, _, xref, w, h = item
                rel, _ = extract_image(doc, xref, images_dir, saved, book_id)
                if first_image_rel is None:
                    first_image_rel = rel
                builder.add_image(rel, w, h)

    # use the very first illustration (page 0) as the cover thumbnail
    builder.doc["cover"] = first_image_rel
    return write_and_summarize(builder, book_dir, book_id, len(saved))


def write_and_summarize(builder, book_dir, book_id, n_images):
    """Write <book_id>.json (unique per-book name so flattened app bundles don't
    collide) and print a summary. Shared by the PDF and EPUB parsers."""
    out_json = book_dir / f"{book_id}.json"
    out_json.write_text(json.dumps(builder.doc, ensure_ascii=False, indent=1))

    chapters = builder.doc["chapters"]
    n_para = sum(b["type"] == "para" for c in chapters for b in c["blocks"])
    n_img = sum(b["type"] == "image" for c in chapters for b in c["blocks"])
    n_div = sum(b["type"] == "scene_break" for c in chapters for b in c["blocks"])
    n_words = sum(len(b["text"].split()) for c in chapters for b in c["blocks"]
                  if b["type"] == "para")
    byline = f" — {builder.doc['author']}" if builder.doc.get("author") else ""
    print(f"✓ {builder.doc['title']}{byline}")
    print(f"  → {out_json}")
    print(f"  chapters: {len(chapters)} | paragraphs: {n_para} | "
          f"images: {n_img} | dividers: {n_div} | words: {n_words:,}")
    print(f"  json size: {out_json.stat().st_size/1024:.0f} KB | images on disk: {n_images}")
    for c in chapters:
        wc = sum(len(b["text"].split()) for b in c["blocks"] if b["type"] == "para")
        print(f"    - {c['title'][:60]:<60} ({wc:,} words, {len(c['blocks'])} blocks)")
    return out_json


def parse_epub(epub_path, out_dir, title=None):
    """Parse a (DRM-free) EPUB into the same reflowable JSON the app reads.
    EPUB is already structured HTML, so paragraphs, dialogue lines, headings,
    images, title and author come through cleanly — no PDF-style heuristics."""
    import io
    import os
    import posixpath
    import warnings
    from urllib.parse import unquote
    import ebooklib
    from ebooklib import epub as epublib
    from bs4 import BeautifulSoup, XMLParsedAsHTMLWarning
    from PIL import Image
    warnings.filterwarnings("ignore", category=XMLParsedAsHTMLWarning)

    epub_path = Path(epub_path)
    book = epublib.read_epub(str(epub_path))

    def meta(ns, name):
        vals = book.get_metadata(ns, name)
        return vals[0][0].strip() if vals and vals[0][0] else None

    book_id = slugify(epub_path.stem)
    title = title or meta("DC", "title") or prettify_title(epub_path.stem)
    author = meta("DC", "creator")

    book_dir = out_dir / book_id
    images_dir = book_dir / "images"
    images_dir.mkdir(parents=True, exist_ok=True)

    saved = {}          # href -> (rel, w, h); None for skipped decorative images
    first_image = [None]

    def save_image(href, min_px=0):
        href = href.split("#")[0]
        if href in saved:
            return saved[href]
        item = book.get_item_with_href(href)
        if item is None:
            return None
        data = item.get_content()
        try:
            w, h = Image.open(io.BytesIO(data)).size
        except Exception:
            w, h = 0, 0
        if w and h and min(w, h) < min_px:
            saved[href] = None          # spacer/ornament (e.g. pdftohtml's 2×2 page pixels)
            return None
        stem = Path(href).stem
        ext = (Path(href).suffix.lstrip(".") or "jpg").lower()
        name = f"{book_id}-{stem}.{ext}"
        (images_dir / name).write_bytes(data)
        rel = f"images/{name}"
        saved[href] = (rel, w, h)
        if first_image[0] is None:
            first_image[0] = rel
        return saved[href]

    def norm(s):
        return re.sub(r"[\W_]+", "", s).lower()

    # Table of contents, flattened in reading order: (file, fragment-or-None) -> [titles].
    # Parents come before children, so the last title at an anchor is the deepest entry.
    def flatten_toc(items):
        for it in items:
            if isinstance(it, tuple):
                sec, kids = it
                if getattr(sec, "href", None):
                    yield sec.title, sec.href
                yield from flatten_toc(kids)
            else:
                yield it.title, it.href

    toc = {}
    for t, href in flatten_toc(book.toc):
        t = " ".join((t or "").split())
        if not t or not href:
            continue
        f, _, frag = unquote(href).partition("#")
        toc.setdefault((posixpath.normpath(f), frag or None), []).append(t)

    def is_link_list(body):
        """A generated contents/outline page: nearly all of its text is links."""
        total = len(" ".join(body.get_text().split()))
        linked = sum(len(" ".join(a.get_text().split())) for a in body.find_all("a", href=True))
        return total > 0 and linked / total > 0.6

    docs = []
    SKIP = ("toc.xhtml", "table-of-contents.xhtml", "nav.xhtml")
    for idref, _linear in book.spine:
        item = book.get_item_with_id(idref)
        if item is None or item.get_type() != ebooklib.ITEM_DOCUMENT:
            continue
        name = item.get_name().lower()
        if "nav" in (item.properties or []) or name.endswith(SKIP) or "cover" in name:
            continue                    # skip nav/toc + full-page cover/title pages
        soup = BeautifulSoup(item.get_content(), "lxml")
        body = soup.find("body") or soup
        if is_link_list(body):
            continue
        for br in body.find_all("br"):
            br.replace_with("\n")       # "Chapter 1:<br/>Title" → two words, not "1:Title"
        docs.append((posixpath.normpath(item.get_name()), body))

    def build(use_toc):
        """Walk the spine into a BookBuilder. use_toc: chapters come from the table of
        contents (anchored by file/fragment) plus short "Chapter N…" paragraphs it
        missed; otherwise from <h1>–<h6> headings."""
        builder = BookBuilder(title, epub_path.name, book_id, author=author)
        st = {"skip": False, "expect": ""}   # expect: normalized TOC title still to swallow

        def fire(titles):
            chapter = [t for t in titles if not PART_HEADING.match(t)]
            if chapter:
                t = chapter[-1]
                st["skip"] = bool(SKIP_TOC_TITLE.match(t))
                if st["skip"]:
                    return
                builder.start_chapter(t)
                st["expect"] = norm(t)
            for p in (t for t in titles if PART_HEADING.match(t)):
                if not st["skip"]:
                    builder.add_divider(p)
                    st["expect"] = norm(p)

        def swallow(text):
            """Drop whatever part of `text` repeats the title the TOC just started (it's
            already shown as the chapter heading/divider); return what's left."""
            e, n = st["expect"], norm(text)
            if not e:
                return text
            if not n:                       # punctuation-only title fragment, e.g. "【"
                return ""
            if e.startswith(n):             # (the next piece of) the title on its own line
                st["expect"] = e[len(n):]
                return ""
            st["expect"] = ""
            if n.startswith(e):             # title run into the text: "<b>Ch 2: X</b> There was…"
                seen = 0
                for i, ch in enumerate(text):
                    seen += len(norm(ch))
                    if seen >= len(e):
                        return text[i + 1:].strip()
            return text

        def add_img(tag, base):
            src = tag.get("src")
            if not src:
                return
            href = os.path.normpath(os.path.join(base, src)).replace(os.sep, "/")
            res = save_image(href, MIN_ILLO_PX)
            if res:
                rel, w, h = res
                builder.add_image(rel, w, h)

        def add_text(text):
            if use_toc:
                text = swallow(text)
            if not text:
                return
            if use_toc and CHAPTER_LINE.match(text) and len(text.split()) <= 15:
                builder.start_chapter(text)     # a title the TOC missed, as a plain paragraph
                return
            prev = builder.cur["blocks"][-1] if builder.cur and builder.cur["blocks"] else None
            if (use_toc and prev and prev["type"] == "para" and text[:1].islower()
                    and not SENTENCE_END.search(prev["text"])):
                prev["text"] += " " + text      # sentence split by a PDF page break (pdftohtml)
                return
            builder.add_paragraph([text])

        def is_link_entry(p):
            """A printed contents entry: the paragraph's text is entirely internal links."""
            links = [a for a in p.find_all("a", href=True) if "://" not in a["href"]]
            text = " ".join(p.get_text().split())
            return bool(links) and text == " ".join(" ".join(a.get_text() for a in links).split())

        def walk(node, base, anchors):
            for child in getattr(node, "children", []):
                name = getattr(child, "name", None)
                if name is None:
                    continue
                if anchors:
                    ids = [child.get("id"), child.get("name")]
                    if name not in ("div", "section", "article", "main", "blockquote", "figure"):
                        ids += [d.get("id") for d in child.find_all(id=True)]
                        ids += [a.get("name") for a in child.find_all("a", attrs={"name": True})]
                    for i in ids:
                        if i in anchors:
                            fire(anchors.pop(i))
                if st["skip"]:
                    continue
                if name in ("h1", "h2", "h3", "h4", "h5", "h6"):
                    htext = " ".join(child.get_text(separator=" ").split())
                    if use_toc:
                        htext = swallow(htext)
                        if htext:
                            builder.add_divider(htext)  # sub-heading inside a TOC chapter
                    elif PART_HEADING.match(htext):
                        builder.add_divider(htext)      # in-chapter part break, not a new chapter
                    else:
                        for line in child.get_text(separator="\n").split("\n"):
                            line = " ".join(line.split())
                            if line:
                                builder.add_heading_line(line)
                elif name == "p":
                    if is_link_entry(child):
                        continue
                    add_text(" ".join(child.get_text().split()))
                    for im in child.find_all("img"):
                        add_img(im, base)
                elif name == "img":
                    add_img(child, base)
                elif name == "hr":
                    if not builder.pending_heading:      # skip the decorative rule under a title
                        builder.add_divider(None)
                elif name in ("div", "section", "article", "main", "blockquote", "figure"):
                    walk(child, base, anchors)
                else:
                    add_text(" ".join(child.get_text().split()))

        for path, body in docs:
            anchors = {}
            if use_toc:
                present = {e.get("id") for e in body.find_all(id=True)}
                present |= {a.get("name") for a in body.find_all("a", attrs={"name": True})}
                for (f, frag), titles in toc.items():
                    if f != path:
                        continue
                    if frag in present and frag != body.get("id"):
                        anchors[frag] = titles
                    else:                        # whole-file entry (or unresolvable anchor)
                        fire(titles)
            walk(body, posixpath.dirname(path), anchors)

        # Drop chapters left empty (e.g. a "Cover" entry whose only image was skipped).
        builder.doc["chapters"] = [c for c in builder.doc["chapters"] if c["blocks"]]
        return builder

    # Headings are the natural structure; the TOC wins only when it finds clearly more chapters
    # (pdftohtml/calibre conversions and some retail EPUBs have no chapter headings).
    builder = build(use_toc=False)
    by_toc = build(use_toc=True)
    if len(by_toc.doc["chapters"]) >= 1.5 * len(builder.doc["chapters"]):
        builder = by_toc

    # Cover: EPUBs mark it explicitly (ITEM_COVER), with metadata/properties/name
    # fallbacks; only then fall back to the first inline image.
    def find_cover_item():
        for it in book.get_items_of_type(ebooklib.ITEM_COVER):
            return it
        cov = book.get_metadata("OPF", "cover")
        if cov:
            it = book.get_item_with_id(cov[0][1].get("content", ""))
            if it:
                return it
        for it in book.get_items():
            if "cover-image" in (getattr(it, "properties", None) or []):
                return it
        for it in book.get_items_of_type(ebooklib.ITEM_IMAGE):
            if "cover" in it.get_name().lower():
                return it
        return None

    citem = find_cover_item()
    cover_rel = None
    if citem is not None:
        res = save_image(citem.get_name())
        if res:
            cover_rel = res[0]
    builder.doc["cover"] = cover_rel or first_image[0]

    return write_and_summarize(builder, book_dir, book_id, len(saved))


def parse_file(path, out_dir, title=None):
    """Dispatch on file extension: .pdf → PDF parser, .epub → EPUB parser."""
    ext = Path(path).suffix.lower()
    if ext == ".pdf":
        return parse_pdf(path, out_dir, title)
    if ext == ".epub":
        return parse_epub(path, out_dir, title)
    print(f"skip (unsupported extension): {path}")
    return None


SUPPORTED = (".pdf", ".epub")


def main(argv=None):
    base = Path(__file__).resolve().parent
    ap = argparse.ArgumentParser(
        description="Parse light-novel PDF/EPUB files into reflowable JSON for the Vellum "
                    "app. With no file argument, batch-processes everything in data/raw/.")
    ap.add_argument("file", nargs="?", default=None,
                    help="a single .pdf/.epub to parse (omit to batch-process data/raw/)")
    ap.add_argument("--out", default=str(base / "Vellum/Vellum/Resources"),
                    help="output dir for parsed books (default: the app's Resources/)")
    ap.add_argument("--raw", default=str(base / "data/raw"),
                    help="folder of unparsed books for batch mode (default: data/raw/)")
    ap.add_argument("--archive", default=str(base / "data/parsed"),
                    help="where processed sources are moved after parsing (default: data/parsed/)")
    ap.add_argument("--title", default=None, help="override book title (single-file mode only)")
    args = ap.parse_args(argv)
    out = Path(args.out)

    # --- Single-file mode --------------------------------------------------
    if args.file:
        if not Path(args.file).exists():
            print(f"error: {args.file} not found", file=sys.stderr)
            return 1
        parse_file(args.file, out, args.title)
        return 0

    # --- Batch mode: parse every supported file in data/raw/, then archive it ---
    raw, archive = Path(args.raw), Path(args.archive)
    if not raw.exists():
        raw.mkdir(parents=True, exist_ok=True)
        print(f"Created {raw}\nDrop PDF/EPUB files there and re-run:  uv run parse.py")
        return 0
    files = sorted(p for p in raw.iterdir() if p.suffix.lower() in SUPPORTED)
    if not files:
        print(f"No PDF/EPUB files in {raw} — nothing to do.\nDrop some there and re-run:  uv run parse.py")
        return 0

    archive.mkdir(parents=True, exist_ok=True)
    print(f"Found {len(files)} file(s) in {raw}\n")
    for f in files:
        parse_file(f, out, None)                  # title from metadata/filename
        shutil.move(str(f), str(archive / f.name))
        print(f"  ↪ archived source → {archive / f.name}\n")
    print(f"Done — {len(files)} book(s) parsed into {out}.")
    print("Rebuild + reinstall the app to read them.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
