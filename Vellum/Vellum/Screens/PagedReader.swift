import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// A whole chapter text-run laid out *once* into page-sized containers via a single
/// TextKit layout (one container == one page). Pages are drawn straight from this
/// layout, so measurement and rendering can never disagree — which fixes the bottom
/// clipping, the uneven page fill, and the re-indented continuation lines (a paragraph
/// spilling across a page boundary is no longer treated as a new paragraph).
private final class RunLayout {
    let manager = NSLayoutManager()
    private let storage: NSTextStorage
    private(set) var containers: [NSTextContainer] = []

    init(_ attr: NSAttributedString, pageSize: CGSize) {
        storage = NSTextStorage(attributedString: attr)
        storage.addLayoutManager(manager)
        var guardCount = 0
        while guardCount < 5000 {
            guardCount += 1
            let c = NSTextContainer(size: pageSize)
            c.lineFragmentPadding = 0
            manager.addTextContainer(c)
            let gr = manager.glyphRange(for: c)          // forces incremental layout
            if gr.length == 0 && !containers.isEmpty {   // trailing empty container
                manager.removeTextContainer(at: manager.textContainers.count - 1)
                break
            }
            containers.append(c)
            if NSMaxRange(gr) >= manager.numberOfGlyphs { break }
        }
        if containers.isEmpty {                          // empty-run safety
            let c = NSTextContainer(size: pageSize); c.lineFragmentPadding = 0
            manager.addTextContainer(c); containers.append(c)
        }
    }
    var pageCount: Int { containers.count }

    /// Character offset (into the run's text) of the first glyph on a given page.
    func firstCharOffset(of containerIndex: Int) -> Int {
        guard containerIndex < containers.count else { return 0 }
        let gr = manager.glyphRange(for: containers[containerIndex])
        return manager.characterRange(forGlyphRange: gr, actualGlyphRange: nil).location
    }
}

/// One page: a single container of a chapter run, or a full-page illustration.
/// `firstBlock` = index (within the chapter's blocks) of the block this page starts on,
/// so we can persist/restore a content position that survives re-pagination.
private struct PageItem: Identifiable {
    let id: Int
    let chapterIndex: Int
    let chapterTitle: String
    let firstBlock: Int
    enum Kind { case text(run: RunLayout, container: Int); case image(src: String, w: Int, h: Int) }
    let kind: Kind
}

/// Paged reading mode (ltr / rtl). Real pagination via TextKit; renders one page
/// at a time with swipe + arrow-key navigation (reliable & light vs. a 700-page TabView).
struct PagedReader: View {
    let book: Book
    @Bindable var settings: ReaderSettings
    let store: LibraryStore
    @Binding var chromeVisible: Bool
    var openAa: () -> Void
    var onBack: () -> Void

    @State private var pages: [PageItem] = []
    @State private var index = 0
    @State private var dragOffset: CGFloat = 0
    @State private var builtFor = BuildKey()
    @FocusState private var focused: Bool

    // Text fills (almost) the whole safe area; the translucent chrome bars overlay
    // it only when toggled. Top/bottom padding is derived from the live safe-area
    // insets (see body) so text never slips under the Dynamic Island / home indicator.
    private let hPad: CGFloat = 30, edgePad: CGFloat = 10
    private var theme: Theme { settings.theme }
    private var rtl: Bool { settings.scrollMode == .rtl }
    private var progress: Double { pages.count > 1 ? Double(index) / Double(pages.count - 1) : 0 }
    private var currentChapter: Int { pages.indices.contains(index) ? pages[index].chapterIndex : 0 }
    private var currentTitle: String { pages.indices.contains(index) ? pages[index].chapterTitle : book.title }

    var body: some View {
        GeometryReader { geo in
            let topPad = geo.safeAreaInsets.top + edgePad
            let botPad = geo.safeAreaInsets.bottom + edgePad
            let w = geo.size.width
            let inner = CGSize(width: max(w - 2 * hPad, 1),
                               height: max(geo.size.height - topPad - botPad, 1))
            ZStack {
                theme.bg.ignoresSafeArea()
                // Three live pages — left neighbour · current · right neighbour — in a
                // strip the finger drags horizontally (Kindle-style interactive turn).
                HStack(spacing: 0) {
                    slot(leftIdx,  inner: inner, topPad: topPad, width: w)
                    slot(index,    inner: inner, topPad: topPad, width: w)
                    slot(rightIdx, inner: inner, topPad: topPad, width: w)
                }
                .frame(width: w * 3)
                .offset(x: -w + dragOffset)
                .frame(width: w, alignment: .leading)   // constrain footprint to one screen…
                .clipped()                               // …so neighbours stay off-screen
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { v in
                        var t = v.translation.width
                        if t < 0 && rightIdx == nil { t *= 0.25 }   // resist past the last page
                        if t > 0 && leftIdx == nil  { t *= 0.25 }   // resist past the first page
                        dragOffset = t
                    }
                    .onEnded { v in onDragEnded(v, width: w) }
            )
            .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { chromeVisible.toggle() } }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(.rightArrow) { turn(toRight: true, width: w); return .handled }
            .onKeyPress(.leftArrow)  { turn(toRight: false, width: w); return .handled }
            .onKeyPress(.space)      { turn(toRight: !rtl, width: w); return .handled }
            .onAppear { rebuild(inner); focused = true }
            .onChange(of: geo.size) { _, _ in rebuild(inner) }
            .onChange(of: settings.fontSize) { _, _ in rebuild(inner) }
            .onChange(of: settings.typeface) { _, _ in rebuild(inner) }
            .onChange(of: settings.themeName) { _, _ in rebuild(inner) }
            .onChange(of: index) { _, _ in savePosition() }
            .overlay(alignment: .top) {
                if chromeVisible {
                    ReaderTopBar(theme: theme, title: currentTitle, onBack: onBack, onAa: openAa)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .bottom) {
                if chromeVisible {
                    ReaderBottomBar(theme: theme, progress: progress,
                                    rightLabel: pages.isEmpty ? "" : "page \(index + 1) of \(pages.count)",
                                    onScrub: scrub)
                        .transition(.opacity)
                }
            }
        }
    }

    // Neighbouring page indices in *visual* (left/right) terms; RTL swaps them.
    private var leftIdx: Int?  { let i = rtl ? index + 1 : index - 1; return pages.indices.contains(i) ? i : nil }
    private var rightIdx: Int? { let i = rtl ? index - 1 : index + 1; return pages.indices.contains(i) ? i : nil }

    @ViewBuilder
    private func slot(_ i: Int?, inner: CGSize, topPad: CGFloat, width: CGFloat) -> some View {
        Group {
            if let i, pages.indices.contains(i) {
                pageView(pages[i], inner: inner, topPad: topPad)
            } else {
                Color.clear
            }
        }
        .frame(width: width)
    }

    // MARK: Page rendering

    @ViewBuilder
    private func pageView(_ page: PageItem, inner: CGSize, topPad: CGFloat) -> some View {
        switch page.kind {
        case .text(let run, let containerIndex):
            VStack(spacing: 0) {
                TextKitPageView(layout: run, containerIndex: containerIndex)
                    .frame(width: inner.width, height: inner.height)
                Spacer(minLength: 0)
            }
            .padding(.top, topPad).padding(.horizontal, hPad)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

        case .image(let src, let w, let h):
            let aspect = (w > 0 && h > 0) ? CGFloat(w) / CGFloat(h) : 0.7
            BookImageView(src: src, aspect: aspect) {
                StripedPlaceholder(a: theme.stripeA, b: theme.stripeB, label: "illustration")
            }
                .frame(maxWidth: inner.width, maxHeight: inner.height)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.rule, lineWidth: 1))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Navigation

    /// Finger lifted: a flick or a past-threshold drag commits the turn; else snap back.
    private func onDragEnded(_ v: DragGesture.Value, width w: CGFloat) {
        let predicted = v.predictedEndTranslation.width   // includes flick velocity
        let threshold = w * 0.22
        if predicted <= -threshold, let r = rightIdx {            // dragged left → right page
            slide(to: -w) { index = r; dragOffset = 0 }
        } else if predicted >= threshold, let l = leftIdx {       // dragged right → left page
            slide(to:  w) { index = l; dragOffset = 0 }
        } else {
            withAnimation(.interactiveSpring(response: 0.3, dampingFraction: 0.86)) { dragOffset = 0 }
        }
    }

    /// Keyboard / programmatic turn toward the right (or left) neighbour.
    private func turn(toRight: Bool, width w: CGFloat) {
        if toRight, let r = rightIdx { slide(to: -w) { index = r; dragOffset = 0 } }
        else if !toRight, let l = leftIdx { slide(to: w) { index = l; dragOffset = 0 } }
    }

    /// Animate the strip to `dest`, then atomically swap in the new page at offset 0.
    private func slide(to dest: CGFloat, then commit: @escaping () -> Void) {
        withAnimation(.easeOut(duration: 0.26)) { dragOffset = dest } completion: { commit() }
    }

    private func scrub(_ fraction: Double) {
        guard pages.count > 1 else { return }
        index = min(max(Int((fraction * Double(pages.count - 1)).rounded()), 0), pages.count - 1)
        dragOffset = 0
    }
    private func savePosition() {
        guard pages.indices.contains(index) else { return }
        store.save(position: .init(chapterIndex: pages[index].chapterIndex,
                                   blockIndex: pages[index].firstBlock), for: book.id)
    }

    // MARK: Pagination

    private struct BuildKey: Equatable { var w = 0.0; var h = 0.0; var size = 0; var face = ""; var theme = "" }

    private func rebuild(_ inner: CGSize) {
        let key = BuildKey(w: inner.width.rounded(), h: inner.height.rounded(),
                           size: settings.fontSize, face: settings.typeface.rawValue,
                           theme: settings.themeName.rawValue)
        guard key != builtFor, inner.width > 1, inner.height > 1 else { return }
        builtFor = key

        // Preserve the current reading position across the rebuild (e.g. font change),
        // or fall back to the persisted position on first load.
        let target: ReadingPosition = pages.indices.contains(index)
            ? .init(chapterIndex: pages[index].chapterIndex, blockIndex: pages[index].firstBlock)
            : store.position(for: book.id)

        var result: [PageItem] = []
        var pid = 0

        for (ci, chapter) in book.chapters.enumerated() {
            let run = NSMutableAttributedString()
            var starts: [(offset: Int, block: Int)] = []   // content-block char offsets in this run
            func flush() {
                guard run.length > 0 else { starts = []; return }
                let layout = RunLayout(run, pageSize: inner)
                for c in 0..<layout.pageCount {
                    let fb = Self.block(at: layout.firstCharOffset(of: c), in: starts)
                    result.append(PageItem(id: pid, chapterIndex: ci, chapterTitle: chapter.title,
                                           firstBlock: fb, kind: .text(run: layout, container: c)))
                    pid += 1
                }
                run.setAttributedString(NSAttributedString()); starts = []
            }
            run.append(headingAttr(chapter))
            var fresh = true   // first paragraph after a heading/scene-break/image: no indent
            for (bi, block) in chapter.blocks.enumerated() {
                switch block {
                case .paragraph(let t):
                    starts.append((run.length, bi))
                    run.append(paragraphAttr(t, indent: !fresh)); fresh = false
                case .sceneBreak(let label):
                    starts.append((run.length, bi))
                    run.append(sceneBreakAttr(label)); fresh = true
                case .image(let src, let w, let h):
                    flush()
                    result.append(PageItem(id: pid, chapterIndex: ci, chapterTitle: chapter.title,
                                           firstBlock: bi, kind: .image(src: src, w: w, h: h)))
                    pid += 1
                    fresh = true
                }
            }
            flush()
        }

        pages = result
        index = Self.pageIndex(in: result, for: target)
    }

    /// Block whose text begins at or before `offset` — the page's first block.
    private static func block(at offset: Int, in starts: [(offset: Int, block: Int)]) -> Int {
        var result = starts.first?.block ?? 0
        for s in starts where s.offset <= offset { result = s.block }
        return result
    }

    /// Best page for a saved position: the last page in that chapter whose first block
    /// is ≤ the saved block (the page that contains it). Falls back to the chapter start.
    private static func pageIndex(in pages: [PageItem], for pos: ReadingPosition) -> Int {
        var chapterFirst: Int? = nil
        var best: Int? = nil
        for (i, p) in pages.enumerated() where p.chapterIndex == pos.chapterIndex {
            if chapterFirst == nil { chapterFirst = i }
            if p.firstBlock <= pos.blockIndex { best = i }
        }
        return best ?? chapterFirst ?? 0
    }

    // MARK: Attributed-string builders

    private func uiFont(_ pt: CGFloat, weight: UIFont.Weight = .regular, serif: Bool) -> UIFont {
        let base = UIFont.systemFont(ofSize: pt, weight: weight)
        if serif, let d = base.fontDescriptor.withDesign(.serif) { return UIFont(descriptor: d, size: pt) }
        return base
    }

    private func paragraphAttr(_ text: String, indent: Bool) -> NSAttributedString {
        let size = CGFloat(settings.fontSize)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = size * 0.5
        style.paragraphSpacing = size * 0.5
        style.firstLineHeadIndent = indent ? size * 1.3 : 0
        style.alignment = .natural
        return NSAttributedString(string: text + "\n", attributes: [
            .font: uiFont(size, serif: settings.typeface == .serif),
            .foregroundColor: UIColor(theme.ink),
            .paragraphStyle: style,
        ])
    }

    private func sceneBreakAttr(_ label: String?) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.paragraphSpacing = 20; style.paragraphSpacingBefore = 16
        if let label, !label.isEmpty {          // e.g. "Part 1" — labelled section divider
            return NSAttributedString(string: label.uppercased() + "\n", attributes: [
                .font: uiFont(12, weight: .semibold, serif: false),
                .foregroundColor: UIColor(theme.accent),
                .kern: 2, .paragraphStyle: style,
            ])
        }
        return NSAttributedString(string: "* * *\n", attributes: [
            .font: uiFont(15, serif: settings.typeface == .serif),
            .foregroundColor: UIColor(theme.secondary),
            .kern: 8, .paragraphStyle: style,
        ])
    }

    private func headingAttr(_ chapter: Chapter) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let h = chapter.heading
        if let number = h.number {
            let s = NSMutableParagraphStyle(); s.alignment = .center; s.paragraphSpacing = 8
            out.append(NSAttributedString(string: number + "\n", attributes: [
                .font: uiFont(13, weight: .semibold, serif: false),
                .foregroundColor: UIColor(theme.accent), .kern: 4, .paragraphStyle: s]))
        }
        let ts = NSMutableParagraphStyle(); ts.alignment = .center; ts.paragraphSpacing = 24
        out.append(NSAttributedString(string: h.title + "\n", attributes: [
            .font: uiFont(31, weight: .medium, serif: true),
            .foregroundColor: UIColor(theme.ink), .paragraphStyle: ts]))
        return out
    }
}

#if canImport(UIKit)
/// Draws one page straight from the chapter's shared TextKit layout, so what's drawn
/// is exactly what pagination measured (no clipping, no re-wrapping, no re-indent).
private struct TextKitPageView: UIViewRepresentable {
    let layout: RunLayout
    let containerIndex: Int
    func makeUIView(context: Context) -> PageDrawView { PageDrawView() }
    func updateUIView(_ v: PageDrawView, context: Context) {
        v.configure(layout: layout, containerIndex: containerIndex)
    }
}

private final class PageDrawView: UIView {
    private var layout: RunLayout?
    private var containerIndex = 0

    override init(frame: CGRect) { super.init(frame: frame); commonInit() }
    required init?(coder: NSCoder) { super.init(coder: coder); commonInit() }
    private func commonInit() {
        backgroundColor = .clear
        isOpaque = false
        contentMode = .topLeft        // redraw (not stretch) on bounds change
    }

    func configure(layout: RunLayout, containerIndex: Int) {
        self.layout = layout
        self.containerIndex = containerIndex
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let layout, containerIndex < layout.containers.count else { return }
        let container = layout.containers[containerIndex]
        let glyphs = layout.manager.glyphRange(for: container)
        // Each container lays out from its own top-left, so draw at the view origin.
        layout.manager.drawBackground(forGlyphRange: glyphs, at: .zero)
        layout.manager.drawGlyphs(forGlyphRange: glyphs, at: .zero)
    }
}
#endif
