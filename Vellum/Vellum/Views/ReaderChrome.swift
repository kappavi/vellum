import SwiftUI

/// Overlay-B top bar: back · chapter title · Aa.
struct ReaderTopBar: View {
    let theme: Theme
    let title: String
    var onBack: () -> Void
    var onAa: () -> Void

    var body: some View {
        HStack {
            Button(action: onBack) {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold))
                    Text("Library").font(Fonts.ui(14))
                }
                .foregroundStyle(theme.accent)
            }
            .buttonStyle(.plain)
            Spacer()
            Text(title)
                .font(Fonts.ui(13, weight: .semibold)).foregroundStyle(theme.ink)
                .lineLimit(1)
            Spacer()
            Button(action: onAa) {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text("A").font(Fonts.serif(15)); Text("a").font(Fonts.serif(21))
                }
                .foregroundStyle(theme.ink)
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 54).padding(.horizontal, 16).padding(.bottom, 12)
        .background(.ultraThinMaterial)
        .background(theme.chromeBar)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.chromeBorder).frame(height: 1) }
        .ignoresSafeArea(edges: .top)
    }
}

/// Overlay-B bottom bar: a **draggable** progress scrubber + labels.
struct ReaderBottomBar: View {
    let theme: Theme
    let progress: Double          // 0…1
    let rightLabel: String
    var onScrub: (Double) -> Void

    var body: some View {
        VStack(spacing: 8) {
            Slider(value: Binding(get: { progress.isFinite ? progress : 0 },
                                  set: { onScrub($0) }),
                   in: 0...1)
                .tint(theme.accent)
            HStack {
                Text("\(Int((progress.isFinite ? progress : 0) * 100))% read")
                    .font(Fonts.ui(12)).foregroundStyle(theme.secondary)
                Spacer()
                Text(rightLabel)
                    .font(Fonts.ui(12)).foregroundStyle(theme.secondary)
            }
        }
        .padding(.top, 10).padding(.horizontal, 22).padding(.bottom, 30)
        .background(.ultraThinMaterial)
        .background(theme.chromeBar)
        .overlay(alignment: .top) { Rectangle().fill(theme.chromeBorder).frame(height: 1) }
        .ignoresSafeArea(edges: .bottom)
    }
}
