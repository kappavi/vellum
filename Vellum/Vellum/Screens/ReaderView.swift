import SwiftUI

/// Hosts the reader chrome/sheet and switches between continuous & paged modes.
struct ReaderView: View {
    let book: Book
    let store: LibraryStore
    @Bindable var settings: ReaderSettings

    @Environment(\.dismiss) private var dismiss
    @State private var chromeVisible = false
    @State private var aaOpen = false

    private var theme: Theme { settings.theme }

    var body: some View {
        Group {
            if settings.scrollMode == .scroll {
                ContinuousReader(book: book, settings: settings, store: store,
                                 chromeVisible: $chromeVisible,
                                 openAa: { aaOpen = true }, onBack: { dismiss() })
            } else {
                PagedReader(book: book, settings: settings, store: store,
                            chromeVisible: $chromeVisible,
                            openAa: { aaOpen = true }, onBack: { dismiss() })
            }
        }
        .background(theme.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden()
        .environment(\.theme, theme)
        .environment(settings)
        .preferredColorScheme(theme.colorScheme)
        .sheet(isPresented: $aaOpen) {
            AaSheet(settings: settings) { aaOpen = false }
                .environment(\.theme, theme)
        }
    }
}
