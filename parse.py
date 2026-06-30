#!/usr/bin/env python3
# /// script
# requires-python = ">=3.9"
# dependencies = ["pymupdf"]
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

    def __init__(self, title, source_pdf, book_id):
        self.doc = {"id": book_id, "title": title, "source_pdf": source_pdf,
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

    def add_divider(self, label):
        self._flush_heading()
        self._ensure_chapter()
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
        if text:
            self.cur["blocks"].append({"type": "para", "text": text})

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


def parse_pdf(pdf_path, out_dir, title=None):
    pdf_path = Path(pdf_path)
    doc = fitz.open(pdf_path)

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

    # Unique manifest name (per-book) so flattened app bundles don't collide.
    out_json = book_dir / f"{book_id}.json"
    out_json.write_text(json.dumps(builder.doc, ensure_ascii=False, indent=1))

    # ---- summary ----
    chapters = builder.doc["chapters"]
    n_para = sum(b["type"] == "para" for c in chapters for b in c["blocks"])
    n_img = sum(b["type"] == "image" for c in chapters for b in c["blocks"])
    n_div = sum(b["type"] == "scene_break" for c in chapters for b in c["blocks"])
    n_words = sum(len(b["text"].split()) for c in chapters for b in c["blocks"]
                  if b["type"] == "para")
    print(f"✓ {title}")
    print(f"  → {out_json}")
    print(f"  chapters: {len(chapters)} | paragraphs: {n_para} | "
          f"images: {n_img} | dividers: {n_div} | words: {n_words:,}")
    print(f"  json size: {out_json.stat().st_size/1024:.0f} KB | "
          f"images on disk: {len(saved)}")
    print("  chapter list:")
    for c in chapters:
        wc = sum(len(b["text"].split()) for b in c["blocks"] if b["type"] == "para")
        print(f"    - {c['title'][:60]:<60} ({wc:,} words, {len(c['blocks'])} blocks)")
    return out_json


def main(argv=None):
    base = Path(__file__).resolve().parent
    ap = argparse.ArgumentParser(
        description="Parse light-novel PDF(s) into reflowable JSON for the Vellum app. "
                    "With no PDF argument, batch-processes every PDF in data/raw/.")
    ap.add_argument("pdf", nargs="?", default=None,
                    help="a single PDF to parse (omit to batch-process data/raw/)")
    ap.add_argument("--out", default=str(base / "Vellum/Vellum/Resources"),
                    help="output dir for parsed books (default: the app's Resources/)")
    ap.add_argument("--raw", default=str(base / "data/raw"),
                    help="folder of unparsed PDFs for batch mode (default: data/raw/)")
    ap.add_argument("--archive", default=str(base / "data/parsed"),
                    help="where processed PDFs are moved after parsing (default: data/parsed/)")
    ap.add_argument("--title", default=None, help="override book title (single-PDF mode only)")
    args = ap.parse_args(argv)
    out = Path(args.out)

    # --- Single-PDF mode ---------------------------------------------------
    if args.pdf:
        if not Path(args.pdf).exists():
            print(f"error: {args.pdf} not found", file=sys.stderr)
            return 1
        parse_pdf(args.pdf, out, args.title)
        return 0

    # --- Batch mode: parse everything in data/raw/, then archive each PDF ---
    raw, archive = Path(args.raw), Path(args.archive)
    if not raw.exists():
        raw.mkdir(parents=True, exist_ok=True)
        print(f"Created {raw}\nDrop PDFs there and re-run:  uv run parse.py")
        return 0
    pdfs = sorted(raw.glob("*.pdf"))
    if not pdfs:
        print(f"No PDFs in {raw} — nothing to do.\nDrop some there and re-run:  uv run parse.py")
        return 0

    archive.mkdir(parents=True, exist_ok=True)
    print(f"Found {len(pdfs)} PDF(s) in {raw}\n")
    for pdf in pdfs:
        parse_pdf(pdf, out, None)                 # title derived from filename
        shutil.move(str(pdf), str(archive / pdf.name))
        print(f"  ↪ archived source → {archive / pdf.name}\n")
    print(f"Done — {len(pdfs)} book(s) parsed into {out}.")
    print("Rebuild + reinstall the app to read them.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
