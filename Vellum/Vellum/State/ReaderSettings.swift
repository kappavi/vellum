import SwiftUI
import Observation

enum ScrollMode: String, CaseIterable, Identifiable, Codable {
    case ltr, rtl, scroll
    var id: String { rawValue }
    var segmentLabel: String {
        switch self {
        case .ltr:    "Page →"
        case .rtl:    "← Page"
        case .scroll: "Scroll"
        }
    }
    var title: String {
        switch self {
        case .ltr:    "Page — left to right"
        case .rtl:    "Page — right to left"
        case .scroll: "Continuous scroll"
        }
    }
    var blurb: String {
        switch self {
        case .ltr:
            "Content paginates into pages. Swipe right-to-left to advance, the familiar Western direction."
        case .rtl:
            "Pages advance leftward, matching the original right-to-left binding of Japanese editions."
        case .scroll:
            "One uninterrupted column. Flick vertically and the whole book flows past, never breaking."
        }
    }
}

/// Global reading settings — shared across all books, persisted to UserDefaults.
@Observable
final class ReaderSettings {
    static let minFont = 15
    static let maxFont = 26

    var themeName: ThemeName { didSet { d.set(themeName.rawValue, forKey: K.theme) } }
    var typeface: Typeface  { didSet { d.set(typeface.rawValue, forKey: K.face) } }
    var fontSize: Int       { didSet { d.set(fontSize, forKey: K.size) } }
    var scrollMode: ScrollMode { didSet { d.set(scrollMode.rawValue, forKey: K.mode) } }

    var theme: Theme { .make(themeName) }

    private let d = UserDefaults.standard
    private enum K {
        static let theme = "themeName", face = "typeface", size = "fontSize", mode = "scrollMode"
    }

    init() {
        let d = UserDefaults.standard
        themeName  = ThemeName(rawValue: d.string(forKey: K.theme) ?? "") ?? .light
        typeface   = Typeface(rawValue: d.string(forKey: K.face) ?? "") ?? .serif
        let s = d.integer(forKey: K.size)
        fontSize   = (s == 0) ? 19 : min(max(s, Self.minFont), Self.maxFont)
        scrollMode = ScrollMode(rawValue: d.string(forKey: K.mode) ?? "") ?? .scroll
    }
}

/// A resume anchor — robust across font-size / scroll-mode changes because it is a
/// content position (chapter + block), not a pixel offset or page number.
struct ReadingPosition: Codable, Equatable {
    var chapterIndex: Int
    var blockIndex: Int

    static let start = ReadingPosition(chapterIndex: 0, blockIndex: 0)
}

/// Per-book persisted state (last position + derived progress).
@Observable
final class LibraryStore {
    var entries: [LibraryEntry] = []

    private let d = UserDefaults.standard

    func position(for bookID: String) -> ReadingPosition {
        guard let data = d.data(forKey: "pos.\(bookID)"),
              let pos = try? JSONDecoder().decode(ReadingPosition.self, from: data)
        else { return .start }
        return pos
    }

    func save(position: ReadingPosition, for bookID: String) {
        if let data = try? JSONEncoder().encode(position) {
            d.set(data, forKey: "pos.\(bookID)")
        }
    }
}
