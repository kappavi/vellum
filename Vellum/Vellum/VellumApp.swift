import SwiftUI

@main
struct VellumApp: App {
    @State private var settings = ReaderSettings()
    @State private var store = LibraryStore()

    var body: some Scene {
        WindowGroup {
            RootView(settings: settings, store: store)
        }
        #if os(macOS)
        .windowStyle(.hiddenTitleBar)
        #endif
    }
}

struct RootView: View {
    @Bindable var settings: ReaderSettings
    let store: LibraryStore
    @State private var path: [Book] = []

    var body: some View {
        NavigationStack(path: $path) {
            LibraryView(store: store)
                .navigationDestination(for: Book.self) { book in
                    ReaderView(book: book, store: store, settings: settings)
                }
        }
        .environment(\.theme, settings.theme)
        .environment(settings)
        .tint(settings.theme.accent)
        .preferredColorScheme(settings.theme.colorScheme)
        .task {
            loadLibrary()
            // Dev hooks for screenshotting: -ltr/-rtl/-scroll force a mode;
            // -openFirst deep-links into the first book.
            let args = CommandLine.arguments
            if args.contains("-ltr") { settings.scrollMode = .ltr }
            if args.contains("-rtl") { settings.scrollMode = .rtl }
            if args.contains("-scroll") { settings.scrollMode = .scroll }
            if args.contains("-openFirst"), let b = store.entries.first?.book { path = [b] }
        }
    }

    /// Build library entries from bundled parsed books. Author/tint/group are
    /// light metadata layered on top of the parsed content.
    private func loadLibrary() {
        guard store.entries.isEmpty else { return }
        let tints: [(UInt32, UInt32)] = [
            (0xB98A6E, 0xAC7C60), (0x8C9A82, 0x7E8C74), (0x8590A6, 0x788399),
            (0xC0A06A, 0xB3935E), (0x9C7E8E, 0x8E7080), (0x86838C, 0x797680),
        ]
        store.entries = BookLoader.loadBundled().enumerated().map { i, book in
            var entry = LibraryEntry(
                book: book,
                author: book.author ?? "Unknown",
                progress: 0, started: false, chapterLabel: "",
                tint: tints[i % tints.count])
            store.apply(store.position(for: book.id), started: store.hasPosition(for: book.id),
                        to: &entry)
            return entry
        }
    }
}
