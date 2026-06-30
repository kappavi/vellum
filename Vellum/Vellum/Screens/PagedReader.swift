import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// A computed page: either a slice of laid-out text or a full-page illustration.
private struct PageItem: Identifiable {
    let id: Int
    let chapterIndex: Int
    let chapterTitle: String
    enum Kind { case text(NSAttributedString); case image(src: String, w: Int, h: Int) }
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
        case .text(let attr):
            VStack(spacing: 0) {
                PageTextView(attributed: attr)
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
        store.save(position: .init(chapterIndex: pages[index].chapterIndex, blockIndex: 0), for: book.id)
    }

    // MARK: Pagination

    private struct BuildKey: Equatable { var w = 0.0; var h = 0.0; var size = 0; var face = ""; var theme = "" }

    private func rebuild(_ inner: CGSize) {
        let key = BuildKey(w: inner.width.rounded(), h: inner.height.rounded(),
                           size: settings.fontSize, face: settings.typeface.rawValue,
                           theme: settings.themeName.rawValue)
        guard key != builtFor, inner.width > 1, inner.height > 1 else { return }
        builtFor = key

        let restoreChapter = pages.indices.contains(index) ? pages[index].chapterIndex
            : store.position(for: book.id).chapterIndex
        var result: [PageItem] = []
        var pid = 0

        for (ci, chapter) in book.chapters.enumerated() {
            let run = NSMutableAttributedString()
            func flush() {
                guard run.length > 0 else { return }
                for range in Self.paginate(run, size: inner) {
                    result.append(PageItem(id: pid, chapterIndex: ci, chapterTitle: chapter.title,
                                           kind: .text(run.attributedSubstring(from: range))))
                    pid += 1
                }
                run.setAttributedString(NSAttributedString())
            }
            run.append(headingAttr(chapter))
            for block in chapter.blocks {
                switch block {
                case .paragraph(let t): run.append(paragraphAttr(t))
                case .sceneBreak:       run.append(sceneBreakAttr())
                case .image(let src, let w, let h):
                    flush()
                    result.append(PageItem(id: pid, chapterIndex: ci, chapterTitle: chapter.title,
                                           kind: .image(src: src, w: w, h: h)))
                    pid += 1
                }
            }
            flush()
        }

        pages = result
        index = result.firstIndex { $0.chapterIndex == restoreChapter } ?? 0
    }

    /// Split an attributed string into page-sized character ranges using TextKit.
    private static func paginate(_ attr: NSAttributedString, size: CGSize) -> [NSRange] {
        let storage = NSTextStorage(attributedString: attr)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        var ranges: [NSRange] = []
        var guardCount = 0
        while ranges.reduce(0, { $0 + $1.length }) < attr.length && guardCount < 5000 {
            guardCount += 1
            let container = NSTextContainer(size: size)
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            let glyphRange = layout.glyphRange(for: container)
            if glyphRange.length == 0 { break }
            let charRange = layout.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            ranges.append(charRange)
            if NSMaxRange(charRange) >= attr.length { break }
        }
        return ranges
    }

    // MARK: Attributed-string builders

    private func uiFont(_ pt: CGFloat, weight: UIFont.Weight = .regular, serif: Bool) -> UIFont {
        let base = UIFont.systemFont(ofSize: pt, weight: weight)
        if serif, let d = base.fontDescriptor.withDesign(.serif) { return UIFont(descriptor: d, size: pt) }
        return base
    }

    private func paragraphAttr(_ text: String) -> NSAttributedString {
        let size = CGFloat(settings.fontSize)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = size * 0.5
        style.paragraphSpacing = size * 0.5
        style.firstLineHeadIndent = size * 1.3
        style.alignment = .natural
        return NSAttributedString(string: text + "\n", attributes: [
            .font: uiFont(size, serif: settings.typeface == .serif),
            .foregroundColor: UIColor(theme.ink),
            .paragraphStyle: style,
        ])
    }

    private func sceneBreakAttr() -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.paragraphSpacing = 18; style.paragraphSpacingBefore = 14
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
/// Non-scrolling text view that renders exactly the slice it's given (matches pagination).
private struct PageTextView: UIViewRepresentable {
    let attributed: NSAttributedString
    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.isEditable = false
        tv.isScrollEnabled = true            // scroll layout path renders reliably in SwiftUI…
        tv.isUserInteractionEnabled = false  // …but let swipes/taps fall through to our pager
        tv.isSelectable = false
        tv.backgroundColor = .clear
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.contentInsetAdjustmentBehavior = .never
        tv.attributedText = attributed
        return tv
    }
    func updateUIView(_ tv: UITextView, context: Context) {
        tv.attributedText = attributed
        tv.setContentOffset(.zero, animated: false)
    }
}
#endif
