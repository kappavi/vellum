# Vellum — QA notes

Running list of issues found during real-device QA. Not yet implemented unless marked ✅.

## Open

_(none currently — all logged issues fixed; see Done)_

<details><summary>Fixed issues (kept for reference)</summary>

### #1 — Paged mode re-indents paragraph continuations
The first line of *every* page is indented, even when the page starts mid-paragraph
(a continuation from the previous page). Traditional books leave a continued
paragraph flush-left; only a genuinely new paragraph is indented.
- **Lives in:** paged renderer.
- **Cause:** we slice the chapter text into per-page chunks and render each chunk
  independently; the first-line indent gets applied to whatever sits at the top of
  each chunk, with no knowledge that it's a continuation.
- Continuous-scroll mode is unaffected (one unbroken layout).

### #2 — Dialogue/quotes run together instead of one line per utterance
Consecutive quotes (different speakers) are merged into one running paragraph,
e.g. `"I promise…" "…Me too…"` on one line. Traditional books put each utterance
on its own indented paragraph.
- **Lives in:** parser (it's a content/structure problem → fix once in JSON, both
  reading modes benefit).
- **Recover the boundary by:** (a) layout-aware — start a new paragraph when a
  block's line *begins* with an opening quote; or (b) text heuristic — split where a
  closing quote is immediately followed by an opening quote (`." "`, `?" "`, `" "`).
- **Risks:** single paragraph with two quoted fragments + narration between; scare
  quotes; nested quotes. Keep conservative.
- While here: also suppress the indent on the first paragraph after a scene break.

### #3 — Text at the very bottom of a page is sometimes cut off
Intermittent clipping of the last line in paged mode (recurs despite the earlier
safe-area padding fix).
- **Lives in:** paged renderer.
- **Cause (shared with #1, #4):** pagination *measures* page breaks with one TextKit
  layout, but *renders* each page by re-laying-out the slice in a fresh text view.
  The two layouts disagree slightly → a page occasionally renders one extra line that
  overflows the frame and clips.

### #4 — Inconsistent vertical text height per page
Some pages show noticeably more lines than others (uneven fill), beyond the normal
"last page of a chapter is short."
- **Lives in:** paged renderer.
- **Cause:** same measurement-vs-render mismatch as #3; paragraph spacing differences
  at slice boundaries also push fill around.

### ⭐ Root-cause note for #1 / #3 / #4
All three are symptoms of the **slice-and-re-render** pagination approach. The proper
fix: paginate with a *single* `NSLayoutManager` + one `NSTextContainer` per page, and
render each page from that same layout (draw the container, or a view backed by it).
Then measurement == rendering exactly → no clipping, consistent fill, and paragraph
continuations are known (no spurious indent). Recommend doing this rewrite once rather
than patching #1/#3/#4 separately.

</details>

## Cosmetic / known TODOs
- Auto-derived titles are ugly for the older PDFs ("COTE Y2V10 1", "COTE Y2V95
  LIGHT2"). EPUBs now get proper titles from metadata; newer PDFs with embedded
  titles do too. For the title-less ones: a `titles.json` map read by parse.py.
- **PDF over-splitting?** cote2_12 / cote2_12.5 parsed to 38 / 41 chapters — likely
  section headings counted as chapters. Worth QA vs the EPUB structure.
- Real "floated" drop-cap in paged mode (continuous has a raised initial).

## Done
- ✅ **EPUB chapters from the table of contents.** Several EPUBs have no usable `<h1>`
  chapters: pdftohtml→calibre conversions (fan translations), and the Seven Seas/Kobo
  MT 23–26 (chapter titles are bold `<p>`s, so the whole book became one chapter named
  "Table of Contents"). parse.py now also builds chapters from the EPUB's TOC (NCX/nav,
  anchored by file + fragment) and uses that when it finds ≥1.5× the chapters headings
  do; COTE Y3 EPUBs still take the heading path (output byte-identical). In TOC mode:
  title text repeated in the body is dropped (incl. run-in `<b>Chapter 2: X</b> There…`),
  short "Chapter N…" paragraphs the TOC missed start chapters, printed contents/outline
  pages are skipped, and sentences split by PDF page breaks are rejoined.
- ✅ **EPUB spacer images.** pdftohtml conversions carry thousands of 2×2 page-pixel
  PNGs ("Redundancy": 3,479 → "page 7 of 5407" of grey boxes). The EPUB path now skips
  images under `MIN_ILLO_PX`, same as the PDF path.
- ✅ **OCR for image-only PDFs.** Some sources (e.g. flipbook exports) have no text
  layer — every page is a rendered JPEG. parse.py auto-detects this (`_has_text_layer`
  samples the first pages) and routes to `parse_pdf_ocr`, which reads each page with
  **Apple Vision** (`ocrmac`, local/offline, ~conf 1.0 on clean type). Chapters come
  from the OCR'd Table of Contents (authoritative titles + printed start pages); each
  page's printed number is read from the footer, so breaks land exactly despite the
  pdf↔printed offset drifting. Sparse pages → full-page illustrations; page 0 → cover.
  Paragraphs are rebuilt from line gaps + first-line indents and run across page
  boundaries; header/footer/watermark stripped by y-band; dialogue-split reused.
  Result on Y3V4: 17 chapters, 4,031 paragraphs, 21 illustrations, 92k words.
  - **Illustration detection by ink/colour coverage** (not word count). Colour insert
    plates often carry an overlaid caption line, which the old word-count rule mistook
    for text and linearised. Now a page is an illustration if it is >15% saturated
    (colour art) or >8.5% inked with <40 words (greyscale art) — full-page art is saved
    as an image regardless of caption. Fixed the missing front colour plates (p1-3).
  - _Known minor (accepted):_ no scene-break dividers on the OCR path (chapters only);
    occasional false paragraph split when a paragraph's last line is short; inline
    point/reward **tables linearise** into a vertical list (Vision reads them cell by
    cell — true table reconstruction is out of scope; could render such pages as images
    instead); a couple of **Japanese** raw-text snippets in the translator's foreword
    OCR to junk (`ja-JP` tested, no improvement — too small/stylised).
- ✅ **EPUB support.** parse.py now dispatches on file extension (.pdf → PDF parser,
  .epub → EPUB parser). EPUB gives clean structure for free: real title + author from
  metadata, dialogue already one-per-`<p>` (no heuristic), `<h1>` chapters, inline
  images, cover. "Part N" `<h1>`s fold into their parent chapter as labelled dividers.
  Same book.json output → reader unchanged. reinstall.sh detects .epub too.
- ✅ **Mark-as-finished.** Long-press a cover → "Mark as Finished" / "Mark as Reading"
  (a book reads as done before 100%). Finished books move to the Finished shelf, show a
  checkmark badge, and hide the progress bar. Persisted in `completedIDs`.
- ✅ **Author + labelled dividers.** book.json now carries `author` (shown "Unknown"
  when absent); scene-break blocks render their label ("PART 1") instead of "* * *".
- ✅ **#5 — paged-mode progress not saved within a chapter.** We were persisting only
  the chapter (blockIndex hardcoded 0), so resuming mid-chapter jumped to the chapter
  start (and a font change did the same). Now each page records the block it starts on
  (`firstBlock`); we save `{chapter, firstBlock}` and restore to the page containing that
  block — robust across re-pagination/font changes, and consistent with continuous mode.
- ✅ **#1/#3/#4 — paged pagination rewrite.** Single shared TextKit layout, one
  container per page, drawn directly (`RunLayout` + `PageDrawView`). Measurement ==
  rendering, so: no bottom clipping, consistent page fill, and paragraph continuations
  across page boundaries are no longer re-indented. Also: first paragraph after a
  heading/scene-break/image is now flush-left (not indented), matching print.
- ✅ **#2 — dialogue split.** parse.py now splits a paragraph wherever a closing curly
  quote ” is followed by an opening curly quote “ (two utterances → two paragraphs).
  Verified 0 residual run-ons across the volume.
- ✅ Kindle-style interactive drag page-turn (finger-tracking + flick + spring-back).
- ✅ Chrome bars overflowing screen width in paged mode (clipped strip to one screen).
- ✅ Adaptive app icon (light A / dark F).
- ✅ Real cover + inline illustrations.
- ✅ Multi-book library (unique per-book resource names to avoid bundle collisions).
- ✅ Full-bleed pages; draggable progress scrubber.
- ✅ uv-based parsing + data/raw → data/parsed batch flow.
