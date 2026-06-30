# Design Brief — "Vellum" (working name): a reflowable light-novel reader

## What this is
A personal e-reader app for reading light novels that currently only exist as PDFs.
The PDFs render badly on a phone (tiny fixed text, no reflow). This app parses the PDF
into clean, structured content and renders it **Kindle / Apple Books style**: text reflows
to fill the screen at any size, illustrations are placed inline, and the app remembers where
you left off.

Built in **Flutter**. First runs as a **macOS desktop window** (development), then ships to
**iPhone**. Design should look native and elegant on both, but **phone is the primary target** —
design phone-first, then we adapt to desktop.

This is a single-user personal app, not a commercial product. Prioritize calm, focused reading
over feature density. Think Apple Books' reading view, not a busy app.

## The content it renders (so mocks are realistic)
Parsing produces, per book, an ordered list of "blocks." Only four block types exist:
- **Heading** — chapter / section title (large, centered).
- **Paragraph** — body text. The bulk of the content. Reflows freely.
- **Image** — a full-width illustration (light novels have many; some full-page).
- **Scene break** — a small centered divider (e.g. `* * *`) between scenes.

So a reading screen is mostly flowing paragraphs, occasionally interrupted by a centered
illustration or a chapter heading. Use real-feeling placeholder text (a few paragraphs of
narrative prose) and a placeholder illustration in mocks.

## Screens to mock

### 1. Library (home)
- A shelf/grid of books the user has loaded. Each book shows a **cover thumbnail**, **title**,
  and a **progress indicator** ("42%" or a thin progress bar / "Chapter 3").
- Tapping a book opens the Reader at the last-read position.
- Minimal chrome. A title bar ("Library") and maybe a settings gear.
- Show both an empty state (no books yet) and a populated state (3–6 books).

### 2. Reader (the core screen — most important)
A full-bleed reading surface: generous margins, comfortable line height, one column of
reflowed text with the occasional centered illustration and chapter heading.

Reading chrome is **hidden by default** — the page is just text. A **single tap** toggles
a minimal overlay:
- **Top bar:** back-to-library, book/chapter title, and a controls (Aa) button.
- **Bottom bar:** a scrubber showing position in the book + "page X of Y" or "% read".

Please mock:
- **Reading view, chrome hidden** (pure text — the default, most-seen state).
- **Reading view, chrome visible** (top + bottom bars overlaid).
- **A page that includes a centered illustration** mid-text.
- **A chapter-heading / chapter-opening page.**

### 3. Reading controls (the "Aa" panel)
A panel/sheet (bottom sheet on phone) with the reading settings. Controls needed:
- **Font size** — stepper or slider (small → large), live preview.
- **Theme** — Light, Sepia, Dark (three swatches).
- **Scroll mode** — three options, this is a key/unusual feature, make it visual:
  - **Horizontal, page-turn left→right** (tap/swipe to next page, like a book).
  - **Horizontal, page-turn right→left** (same but reversed direction).
  - **Vertical, continuous scroll** (infinite scroll, no page breaks).
- (Optional, nice-to-have) font family choice (serif / sans), line spacing, margin width.

Mock the panel open over a dimmed reading view.

## The scroll-mode feature (please make this legible in the design)
This is the headline interaction and worth a small explanatory diagram in the mocks:
- In **horizontal page modes**, content is paginated into discrete screens; swiping or tapping
  the screen edge turns the "page." One direction goes left→right, the other right→left.
- In **vertical mode**, it's one long continuous scroll, no page boundaries.
- All three render the *same* reflowed content — only navigation differs. The user can switch
  between them anytime from the controls.

## Visual direction
- **Typography-led.** Reading comfort first: serif body text option, restful line length,
  generous whitespace.
- **Three themes:** Light (warm white), Sepia (paper/cream), Dark (true-dark, low-blue).
  Show key screens in at least Light + Dark.
- **Minimal, quiet UI.** Controls fade away; nothing competes with the text. Apple Books /
  Kindle as references, but feel free to give it a little character (a nice accent color,
  refined progress scrubber).
- **Resume affordance:** the library progress + a subtle "Continue reading" entry point.

## Deliverables requested
1. Library — empty + populated.
2. Reader — chrome hidden, chrome visible, with-illustration, chapter-heading.
3. Reading-controls panel (with the three scroll modes shown visually).
4. The three themes applied to the Reader (at least Light + Dark; Sepia if time).
5. A small diagram illustrating the three scroll modes.

Phone frame for primary mocks; a note or variant on how the Reader adapts to a wider desktop
window is a plus but not required.
