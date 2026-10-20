import Foundation

// MARK: - Content model
// Matches the JSON emitted by parse.py:
//   { id, title, source_pdf, cover, chapters:[ { title, blocks:[ ... ] } ] }
// where each block is one of:
//   { "type": "para",        "text": "..." }
//   { "type": "image",       "src": "images/img_75.jpeg", "w": 612, "h": 864 }
//   { "type": "scene_break", "label": "2" }            // label optional

enum Block: Identifiable {
    case paragraph(String)
    case image(src: String, w: Int, h: Int)
    case sceneBreak(label: String?)

    // Stable-ish id for ForEach; index is layered on at render time.
    var id: String {
        switch self {
        case .paragraph(let t):        return "p:\(t.prefix(24).hashValue)"
        case .image(let s, _, _):      return "i:\(s)"
        case .sceneBreak(let l):       return "s:\(l ?? "")"
        }
    }
}

extension Block: Decodable {
    private enum Keys: String, CodingKey { case type, text, src, w, h, label }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "para":
            self = .paragraph(try c.decode(String.self, forKey: .text))
        case "image":
            self = .image(src: try c.decode(String.self, forKey: .src),
                          w: (try? c.decode(Int.self, forKey: .w)) ?? 0,
                          h: (try? c.decode(Int.self, forKey: .h)) ?? 0)
        case "scene_break":
            self = .sceneBreak(label: try? c.decode(String.self, forKey: .label))
        case let other:
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: c, debugDescription: "unknown block type \(other)")
        }
    }
}

struct Chapter: Decodable, Identifiable {
    let title: String
    let blocks: [Block]
    let id = UUID()
    private enum Keys: String, CodingKey { case title, blocks }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        title = try c.decode(String.self, forKey: .title)
        blocks = try c.decode([Block].self, forKey: .blocks)
    }

    /// Split "Chapter 1: Signs of Momentum" into an uppercase number line + a title line.
    /// Returns (number?, title) — number is nil when there's no colon prefix.
    var heading: (number: String?, title: String) {
        if let r = title.range(of: ":") {
            let num = String(title[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            let name = String(title[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !num.isEmpty && !name.isEmpty {
                return (num.uppercased(), name)
            }
        }
        return (nil, title)
    }
}

struct Book: Decodable, Identifiable, Hashable {
    let id: String
    let title: String
    let author: String?
    let cover: String?
    let chapters: [Chapter]

    /// Directory inside the bundle that holds this book's images (set after load).
    var resourceDir: String = ""

    private enum Keys: String, CodingKey { case id, title, author, cover, chapters }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        author = try? c.decode(String.self, forKey: .author)
        cover = try? c.decode(String.self, forKey: .cover)
        chapters = try c.decode([Chapter].self, forKey: .chapters)
    }

    static func == (l: Book, r: Book) -> Bool { l.id == r.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    var totalParagraphs: Int { chapters.reduce(0) { $0 + $1.blocks.count } }
}

// MARK: - Library metadata (status group + progress) — persisted separately per book.

enum ShelfGroup: String, CaseIterable, Codable {
    case reading = "Reading"
    case upNext  = "Up next"
    case finished = "Finished"
}

struct LibraryEntry: Identifiable, Hashable {
    let book: Book
    var author: String
    var progress: Double        // 0…1
    var started: Bool           // a reading position has been saved
    var chapterLabel: String    // e.g. "Ch. 3"
    var tint: (UInt32, UInt32)  // cover placeholder stripe pair

    var id: String { book.id }
    static func == (l: LibraryEntry, r: LibraryEntry) -> Bool { l.id == r.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

// MARK: - Loading

enum BookLoader {
    /// Load every bundled book. Each book ships a `<id>.json` manifest; we decode
    /// every bundled JSON and keep the ones that are valid books.
    static func loadBundled() -> [Book] {
        guard let urls = Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: nil)
        else { return [] }
        var books: [Book] = []
        for url in urls {
            if var book = try? load(url) {
                book.resourceDir = url.deletingLastPathComponent().path
                books.append(book)
            }
        }
        return books.sorted { $0.id < $1.id }
    }

    static func load(_ url: URL) throws -> Book {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Book.self, from: data)
    }
}
