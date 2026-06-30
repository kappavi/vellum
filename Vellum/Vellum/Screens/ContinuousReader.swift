import SwiftUI

/// One flattened, scrollable item: a chapter heading or a content block.
struct ReaderItem: Identifiable {
    let id: Int
    let chapterIndex: Int
    let blockIndex: Int
    let chapter: Chapter
    let block: Block?
    let isFirstParagraph: Bool
    let indented: Bool

    static func flatten(_ book: Book) -> [ReaderItem] {
        var out: [ReaderItem] = []
        var idx = 0
        for (ci, chapter) in book.chapters.enumerated() {
            out.append(ReaderItem(id: idx, chapterIndex: ci, blockIndex: -1,
                                  chapter: chapter, block: nil,
                                  isFirstParagraph: false, indented: false))
            idx += 1
            var seenPara = false
            var prevWasPara = false
            for (bi, block) in chapter.blocks.enumerated() {
                var first = false
                var indent = false
                if case .paragraph = block {
                    if !seenPara { first = true; seenPara = true }
                    indent = prevWasPara          // indent only flowing prose
                    prevWasPara = true
                } else {
                    prevWasPara = false
                }
                out.append(ReaderItem(id: idx, chapterIndex: ci, blockIndex: bi,
                                      chapter: chapter, block: block,
                                      isFirstParagraph: first, indented: indent))
                idx += 1
            }
        }
        return out
    }
}

/// Continuous (infinite-scroll) reading mode.
struct ContinuousReader: View {
    let book: Book
    @Bindable var settings: ReaderSettings
    let store: LibraryStore
    @Binding var chromeVisible: Bool
    var openAa: () -> Void
    var onBack: () -> Void

    @State private var topID: Int?
    @State private var didRestore = false
    private let items: [ReaderItem]

    init(book: Book, settings: ReaderSettings, store: LibraryStore,
         chromeVisible: Binding<Bool>, openAa: @escaping () -> Void, onBack: @escaping () -> Void) {
        self.book = book; self.settings = settings; self.store = store
        self._chromeVisible = chromeVisible; self.openAa = openAa; self.onBack = onBack
        self.items = ReaderItem.flatten(book)
    }

    private var theme: Theme { settings.theme }
    private var currentIndex: Int { topID ?? 0 }
    private var progress: Double { items.count > 1 ? Double(currentIndex) / Double(items.count - 1) : 0 }
    private var currentChapter: Int { items.first { $0.id == currentIndex }?.chapterIndex ?? 0 }
    private var currentChapterTitle: String { items.first { $0.id == currentIndex }?.chapter.title ?? book.title }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(items) { item in
                    row(item).id(item.id)
                }
            }
            .scrollTargetLayout()
            .padding(.top, 74).padding(.horizontal, 30).padding(.bottom, 104)
        }
        .scrollPosition(id: $topID, anchor: .top)
        .background(theme.bg.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { chromeVisible.toggle() } }
        .onAppear(perform: restoreOnce)
        .onChange(of: topID) { _, _ in
            guard let item = items.first(where: { $0.id == currentIndex }) else { return }
            store.save(position: .init(chapterIndex: item.chapterIndex,
                                       blockIndex: max(item.blockIndex, 0)), for: book.id)
        }
        .overlay(alignment: .top) {
            if chromeVisible {
                ReaderTopBar(theme: theme, title: currentChapterTitle, onBack: onBack, onAa: openAa)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            if chromeVisible {
                ReaderBottomBar(theme: theme, progress: progress,
                                rightLabel: "chapter \(currentChapter + 1) of \(book.chapters.count)",
                                onScrub: scrub)
                    .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private func row(_ item: ReaderItem) -> some View {
        if let block = item.block {
            BlockView(block: block, isFirstParagraph: item.isFirstParagraph, indented: item.indented)
        } else {
            ChapterHeadingView(chapter: item.chapter)
        }
    }

    private func scrub(_ fraction: Double) {
        guard items.count > 1 else { return }
        let i = min(max(Int((fraction * Double(items.count - 1)).rounded()), 0), items.count - 1)
        topID = items[i].id
    }

    private func restoreOnce() {
        guard !didRestore else { return }
        didRestore = true
        let pos = store.position(for: book.id)
        let target = items.first { $0.chapterIndex == pos.chapterIndex && $0.blockIndex == pos.blockIndex }
            ?? items.first { $0.chapterIndex == pos.chapterIndex }
        if let target { topID = target.id }
    }
}
