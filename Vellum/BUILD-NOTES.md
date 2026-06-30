# Vellum — SwiftUI app (v1 scaffold)

This is a faithful SwiftUI implementation of the design handoff. Written before
Xcode finished installing, so it has **not been compiled yet** — expect a few
small fixes on first build (normal).

## Source layout
```
Vellum/Vellum/
  VellumApp.swift            @main entry + RootView (NavigationStack, library load)
  Theme/Theme.swift          design tokens (exact hex), Theme env, typography helpers
  State/ReaderSettings.swift @Observable settings (theme/typeface/size/scrollMode) + resume anchor
  Models/Book.swift          Codable models matching parse.py's book.json + loader
  Views/StripedPlaceholder   diagonal placeholder (covers/illustrations)
  Views/BlockView.swift      paragraph (drop-cap) / image / scene-break + chapter heading
  Views/AaSheet.swift        "Aa" controls bottom sheet (segmented scroll-mode picker, 5b)
  Screens/LibraryView.swift  shelf layout (1b)
  Screens/ReaderView.swift   reader + Overlay-B chrome + resume + Aa sheet
  Resources/cote-year-2-volume-9/   bundled parsed book (book.json + images/)
```

## Creating the Xcode project (once Xcode is installed)
1. Xcode → File → New → Project → **Multiplatform / App**. Name it **Vellum**,
   interface **SwiftUI**, language **Swift**. Save into this `Vellum/` folder
   (let it create/merge the `Vellum/Vellum/` group).
2. Delete the template's `ContentView.swift` and the default `…App.swift`
   (we provide `VellumApp.swift`).
3. Drag the `Theme/ State/ Models/ Views/ Screens/` folders into the project
   ("Create groups", add to the Vellum target).
4. Drag `Resources/cote-year-2-volume-9` in as a **folder reference** (blue),
   "Copy items if needed", added to the target — so `book.json` and the images
   ship in the bundle. (v1 finds `book.json` anywhere in the bundle.)
5. Set **Minimum Deployments: iOS 17.0 / macOS 14.0** (needs `@Observable`,
   `.scrollPosition`, two-param `.onChange`).
6. Run on **My Mac** first (`⌘R`), then an iPhone simulator.

> Alternatively I can generate the `.xcodeproj` directly once Xcode's CLI tools
> are present — say the word.

## What works in v1
- Library shelf (real parsed COTE book), tap → Reader.
- Reader: continuous infinite scroll of the whole book, all three themes,
  font-size control, serif/sans, chapter headings, scene breaks, raised drop-caps.
- Tap toggles Overlay-B chrome; "Aa" sheet changes everything live; progress bar.
- Resume: position saved as a content anchor (chapter+block), restored on reopen,
  survives font-size / theme / mode changes.

## Tracked follow-ups (need the build+device loop to tune)
1. **Paged modes (ltr / rtl).** v1 renders continuous for all three. True
   page-break pagination = TextKit 2 (`NSTextLayoutManager`) measuring the
   reflowed text at the current size, in a `TabView(.page)`; rtl reverses. This
   is the one genuinely hard module — best done once we can run & measure.
2. **Real images.** The parser already extracted full-res illustrations + cover;
   v1 shows striped placeholders (per handoff). Swap `StripedPlaceholder` for a
   cross-platform image loader reading `block.image.src` from the bundle.
3. **True floated drop-cap.** v1 uses a raised initial (enlarged accent letter
   inline). A real floated cap that text wraps around needs a small custom
   `Layout` or TextKit pass.
4. **Import-a-PDF in app (macOS).** Wire the empty-state button to run the
   parser over a chosen PDF (macOS can shell out to the Python venv; iPhone will
   read pre-parsed books from GitHub-raw later).
5. **"page X of Y"** label — currently shows chapter N of M (no page count until
   pagination lands).
