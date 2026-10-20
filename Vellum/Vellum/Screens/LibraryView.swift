import SwiftUI

struct LibraryView: View {
    let store: LibraryStore
    @Environment(\.theme) private var theme

    private var groups: [ShelfGroup] {
        ShelfGroup.allCases.filter { g in store.entries.contains { store.group(for: $0) == g } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                if store.entries.isEmpty {
                    EmptyShelf()
                } else {
                    ForEach(groups, id: \.self) { group in
                        Shelf(group: group, store: store,
                              entries: store.entries.filter { store.group(for: $0) == group })
                    }
                }
            }
            .padding(.bottom, 40)
        }
        .background(theme.bg.ignoresSafeArea())
    }

    private var header: some View {
        let finished = store.entries.filter { store.group(for: $0) == .finished }.count
        return HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Library").font(Fonts.serif(30, weight: .medium)).foregroundStyle(theme.ink)
                Text(store.entries.isEmpty
                     ? "Nothing here yet"
                     : "\(store.entries.count) books · \(finished) finished")
                    .font(Fonts.ui(12.5)).foregroundStyle(theme.secondary)
            }
            Spacer()
            HStack(spacing: 10) {
                circleButton("magnifyingglass", bg: theme.faint, fg: theme.secondary)
                circleButton("square.grid.2x2", bg: theme.accentSoft, fg: theme.accent)
            }
        }
        .padding(.top, 58).padding(.horizontal, 22).padding(.bottom, 14)
    }

    private func circleButton(_ symbol: String, bg: Color, fg: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(fg)
            .frame(width: 36, height: 36)
            .background(bg, in: Circle())
    }
}

private struct Shelf: View {
    let group: ShelfGroup
    let store: LibraryStore
    let entries: [LibraryEntry]
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(group.rawValue.uppercased())
                    .font(Fonts.ui(13, weight: .bold)).tracking(0.12 * 13)
                    .foregroundStyle(theme.secondary)
                Spacer()
                Text("\(entries.count)")
                    .font(Fonts.ui(12)).foregroundStyle(theme.accent)
            }
            .padding(.horizontal, 22)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(entries) { entry in
                        NavigationLink(value: entry.book) {
                            CoverCard(entry: entry, store: store)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            let done = store.completedIDs.contains(entry.id)
                            Button {
                                store.toggleCompleted(entry.id)
                            } label: {
                                Label(done ? "Mark as Reading" : "Mark as Finished",
                                      systemImage: done ? "book" : "checkmark.circle")
                            }
                        }
                    }
                }
                .padding(.horizontal, 22)
            }
        }
    }
}

private struct CoverCard: View {
    let entry: LibraryEntry
    let store: LibraryStore
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BookImageView(src: entry.book.cover, fill: true) {
                StripedPlaceholder(a: Color(hex: entry.tint.0), b: Color(hex: entry.tint.1),
                                   label: "cover")
            }
                .frame(width: 118, height: 174)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.rule, lineWidth: 1))
                .overlay(alignment: .bottom) {
                    if store.group(for: entry) != .finished {
                        GeometryReader { geo in
                            Rectangle().fill(theme.accent)
                                .frame(width: geo.size.width * entry.progress, height: 4)
                        }
                        .frame(height: 4)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if store.group(for: entry) == .finished {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(theme.accent)
                            .background(Circle().fill(theme.bg).padding(1))
                            .padding(6)
                    }
                }
                .shadow(color: .black.opacity(0.10), radius: 8, x: 0, y: 6)

            Text(entry.book.title)
                .font(Fonts.serif(13.5)).foregroundStyle(theme.ink)
                .lineLimit(2).multilineTextAlignment(.leading)
            Text(store.progressLabel(for: entry))
                .font(Fonts.ui(11)).foregroundStyle(theme.secondary)
        }
        .frame(width: 118)
    }
}

private struct EmptyShelf: View {
    @Environment(\.theme) private var theme
    var body: some View {
        VStack(spacing: 18) {
            StripedPlaceholder(a: theme.stripeA, b: theme.stripeB)
                .frame(width: 118, height: 170)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay { Image(systemName: "plus").font(.system(size: 26)).foregroundStyle(theme.secondary) }
            Text("Your shelf is empty").font(Fonts.serif(24, weight: .medium)).foregroundStyle(theme.ink)
            Text("Parse a PDF on your Mac, then it appears here, ready to read.")
                .font(Fonts.ui(14.5)).foregroundStyle(theme.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 250)
            Label("Import a PDF", systemImage: "plus")
                .font(Fonts.ui(13, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 24).padding(.vertical, 13)
                .background(theme.accent, in: Capsule())
        }
        .frame(maxWidth: .infinity).padding(.top, 60)
    }
}
