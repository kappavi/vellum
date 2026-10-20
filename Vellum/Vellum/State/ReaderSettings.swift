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
    /// Books the user has manually marked finished (a book can read as "done" well
    /// before 100% — afterwords, short stories, etc.). Persisted.
    var completedIDs: Set<String> = []

    private let d = UserDefaults.standard

    init() {
        if let saved = d.array(forKey: "completedIDs") as? [String] {
            completedIDs = Set(saved)
        }
    }

    func toggleCompleted(_ id: String) {
        if completedIDs.contains(id) { completedIDs.remove(id) } else { completedIDs.insert(id) }
        d.set(Array(completedIDs), forKey: "completedIDs")
    }

    /// Shelf a book belongs to: manually-finished OR ≥100% → Finished; opened → Reading; else Up next.
    func group(for entry: LibraryEntry) -> ShelfGroup {
        if completedIDs.contains(entry.id) || entry.progress >= 1 { return .finished }
        return entry.started ? .reading : .upNext
    }

    func progressLabel(for entry: LibraryEntry) -> String {
        group(for: entry) == .finished ? "Finished" : "\(Int(entry.progress * 100))% · \(entry.chapterLabel)"
    }

    func position(for bookID: String) -> ReadingPosition {
        guard let data = d.data(forKey: "pos.\(bookID)"),
              let pos = try? JSONDecoder().decode(ReadingPosition.self, from: data)
        else { return .start }
        return pos
    }

    func hasPosition(for bookID: String) -> Bool {
        d.object(forKey: "pos.\(bookID)") != nil
    }

    /// Persist the position and update the book's entry live, so the shelf is current
    /// as soon as the reader is dismissed (not just after a relaunch).
    func save(position: ReadingPosition, for bookID: String) {
        if let data = try? JSONEncoder().encode(position) {
            d.set(data, forKey: "pos.\(bookID)")
        }
        guard let i = entries.firstIndex(where: { $0.id == bookID }) else { return }
        var entry = entries[i]
        apply(position, started: true, to: &entry)
        if entry.progress != entries[i].progress || !entries[i].started {
            entries[i] = entry
        }
    }

    /// Set an entry's progress + chapter label from a reading position.
    func apply(_ pos: ReadingPosition, started: Bool, to entry: inout LibraryEntry) {
        entry.progress = Self.progress(of: pos, in: entry.book)
        entry.started = started
        entry.chapterLabel = "Ch. \(pos.chapterIndex + 1)"
    }

    /// Fraction read: whole chapters before the position, plus the share of the current
    /// chapter's blocks — so progress moves within the first chapter too.
    static func progress(of pos: ReadingPosition, in book: Book) -> Double {
        let chapters = book.chapters.count
        guard chapters > 0 else { return 0 }
        let ci = min(max(pos.chapterIndex, 0), chapters - 1)
        let blocks = book.chapters[ci].blocks.count
        let within = blocks > 0 ? Double(min(max(pos.blockIndex, 0), blocks)) / Double(blocks) : 0
        return (Double(ci) + within) / Double(chapters)
    }
}
