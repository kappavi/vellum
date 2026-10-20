import SwiftUI

/// Renders one content block at the current reading settings.
struct BlockView: View {
    let block: Block
    let isFirstParagraph: Bool      // chapter's first paragraph → drop cap
    var indented: Bool = false      // continuation paragraph → first-line indent
    @Environment(\.theme) private var theme
    @Environment(ReaderSettings.self) private var settings

    private var size: CGFloat { CGFloat(settings.fontSize) }
    private var lineSpacing: CGFloat { size * 0.85 }   // roomier line-height

    var body: some View {
        switch block {
        case .paragraph(let text):
            paragraph(text)
        case .image(let src, let w, let h):
            illustration(src: src, w: w, h: h)
        case .sceneBreak(let label):
            sceneBreakView(label)
        }
    }

    // MARK: Paragraph (+ raised drop-cap for chapter openers)

    @ViewBuilder
    private func paragraph(_ text: String) -> some View {
        // Classic novel layout: indent continuation paragraphs, no indent on the
        // chapter's first (drop-cap) paragraph. Indent via an em-space prefix
        // since SwiftUI Text doesn't honor NSParagraphStyle firstLineHeadIndent.
        let shown = (indented && !isFirstParagraph) ? "\u{2003}" + text : text
        Text(isFirstParagraph ? dropCapped(text) : styledBody(shown))
            .font(Fonts.body(size, settings.typeface))
            .foregroundStyle(theme.ink)
            .lineSpacing(lineSpacing)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, size * 0.55)
    }

    private func styledBody(_ text: String) -> AttributedString {
        var a = AttributedString(text)
        a.font = Fonts.body(size, settings.typeface)
        a.foregroundColor = theme.ink
        return a
    }

    /// Raised initial: the first letter enlarged + accent-tinted within one Text so
    /// it still reflows. (A true floated drop-cap needs a custom Layout/TextKit pass —
    /// tracked as a follow-up once we can build & tune on device.)
    private func dropCapped(_ text: String) -> AttributedString {
        guard let first = text.first else { return styledBody(text) }
        var cap = AttributedString(String(first))
        cap.font = Fonts.serif(size * 2.6, weight: .medium)
        cap.foregroundColor = theme.accent

        var rest = AttributedString(String(text.dropFirst()))
        rest.font = Fonts.body(size, settings.typeface)
        rest.foregroundColor = theme.ink
        return cap + rest
    }

    // MARK: Illustration

    private func illustration(src: String, w: Int, h: Int) -> some View {
        let ar = (w > 0 && h > 0) ? CGFloat(w) / CGFloat(h) : 0.7
        return BookImageView(src: src, aspect: ar) {
            StripedPlaceholder(a: theme.stripeA, b: theme.stripeB, label: "illustration")
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.rule, lineWidth: 1))
        .padding(.vertical, size * 0.6)
    }

    // MARK: Scene break

    @ViewBuilder
    private func sceneBreakView(_ label: String?) -> some View {
        Group {
            if let label, !label.isEmpty {   // e.g. "Part 1" — a labelled section divider
                Text(label.uppercased())
                    .font(Fonts.ui(12, weight: .semibold))
                    .tracking(2)
                    .foregroundStyle(theme.accent)
            } else {
                Text("* * *")
                    .font(Fonts.body(15, settings.typeface))
                    .tracking(0.7 * 15)
                    .foregroundStyle(theme.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20).padding(.bottom, 22)
    }
}

/// The centered chapter-opening heading (number line + title + ornament rule).
struct ChapterHeadingView: View {
    let chapter: Chapter
    @Environment(\.theme) private var theme

    var body: some View {
        let h = chapter.heading
        VStack(spacing: 14) {
            if let number = h.number {
                Text(number)
                    .font(Fonts.serif(13))
                    .tracking(0.32 * 13)
                    .foregroundStyle(theme.accent)
            }
            Text(h.title)
                .font(Fonts.serif(31, weight: .medium))
                .foregroundStyle(theme.ink)
                .multilineTextAlignment(.center)

            HStack(spacing: 10) {
                Rectangle().fill(theme.rule).frame(width: 26, height: 1)
                Text("❦").font(Fonts.serif(13)).foregroundStyle(theme.accent)
                Rectangle().fill(theme.rule).frame(width: 26, height: 1)
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 26).padding(.bottom, 28)
    }
}
