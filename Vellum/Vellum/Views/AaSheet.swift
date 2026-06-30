import SwiftUI

/// The "Aa" reading-controls bottom sheet (build variant 5b — segmented scroll-mode picker).
struct AaSheet: View {
    @Bindable var settings: ReaderSettings
    var onClose: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            grabber
            header
            divider
            fontSizeSection
            divider
            themeSection
            divider
            typefaceSection
            divider
            scrollModeSection
        }
        .padding(.horizontal, 22)
        .padding(.top, 10)
        .padding(.bottom, 38)
        .background(theme.bg)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.hidden)
        .presentationBackground(theme.bg)
    }

    private var grabber: some View {
        Capsule().fill(theme.rule).frame(width: 38, height: 5).padding(.bottom, 8)
    }

    private var header: some View {
        HStack {
            Text("READING")
                .font(Fonts.ui(13, weight: .bold)).tracking(0.5)
                .foregroundStyle(theme.secondary)
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.secondary)
                    .frame(width: 30, height: 30)
                    .background(theme.faint, in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 12)
    }

    private var divider: some View {
        Rectangle().fill(theme.rule).frame(height: 1)
    }

    // MARK: Font size

    private var fontSizeSection: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                Text("A").font(Fonts.serif(15)).foregroundStyle(theme.secondary)
                Slider(
                    value: Binding(
                        get: { Double(settings.fontSize) },
                        set: { settings.fontSize = Int($0.rounded()) }),
                    in: Double(ReaderSettings.minFont)...Double(ReaderSettings.maxFont),
                    step: 1)
                .tint(theme.accent)
                Text("A").font(Fonts.serif(26)).foregroundStyle(theme.secondary)
            }
            Text("The lamps were singing in the rain.")
                .font(Fonts.body(CGFloat(settings.fontSize), settings.typeface))
                .foregroundStyle(theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 16)
    }

    // MARK: Theme swatches

    private var themeSection: some View {
        HStack(spacing: 12) {
            ForEach(ThemeName.allCases) { name in
                let t = Theme.make(name)
                let selected = settings.themeName == name
                VStack(spacing: 6) {
                    Text("Aa")
                        .font(Fonts.serif(17, weight: .medium))
                        .foregroundStyle(t.ink)
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .background(t.bg, in: RoundedRectangle(cornerRadius: 14))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14)
                                .strokeBorder(selected ? theme.accent : theme.rule,
                                              lineWidth: selected ? 2 : 1)
                        }
                    Text(name.label)
                        .font(Fonts.ui(12))
                        .foregroundStyle(selected ? theme.accent : theme.secondary)
                }
                .contentShape(Rectangle())
                .onTapGesture { settings.themeName = name }
            }
        }
        .padding(.vertical, 16)
    }

    // MARK: Typeface

    private var typefaceSection: some View {
        HStack {
            Text("Typeface").font(Fonts.ui(14)).foregroundStyle(theme.ink)
            Spacer()
            SegmentedControl(
                items: Typeface.allCases, selection: $settings.typeface,
                label: { $0.label }, theme: theme)
            .frame(width: 150)
        }
        .padding(.vertical, 16)
    }

    // MARK: Scroll mode (segmented + live preview)

    private var scrollModeSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SegmentedControl(
                items: ScrollMode.allCases, selection: $settings.scrollMode,
                label: { $0.segmentLabel }, theme: theme)

            HStack(spacing: 14) {
                ScrollModeDiagram(mode: settings.scrollMode, theme: theme)
                    .frame(width: 56, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(settings.scrollMode.title)
                        .font(Fonts.ui(14, weight: .semibold))
                        .foregroundStyle(theme.ink)
                    Text(settings.scrollMode.blurb)
                        .font(Fonts.ui(12))
                        .foregroundStyle(theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.top, 16)
    }
}

/// Reusable accent-fill segmented control over any identifiable enum.
struct SegmentedControl<T: Identifiable & Equatable>: View {
    let items: [T]
    @Binding var selection: T
    let label: (T) -> String
    let theme: Theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                let on = item == selection
                Text(label(item))
                    .font(Fonts.ui(13, weight: .semibold))
                    .foregroundStyle(on ? .white : theme.secondary)
                    .frame(maxWidth: .infinity).frame(height: 32)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: 9).fill(theme.accent)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { selection = item }
            }
        }
        .padding(4)
        .background(theme.faint, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Tiny glyph showing the selected navigation mode.
struct ScrollModeDiagram: View {
    let mode: ScrollMode
    let theme: Theme

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .strokeBorder(theme.rule, lineWidth: 1)
            .background(theme.faint, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(theme.accent)
            }
    }
    private var symbol: String {
        switch mode {
        case .ltr:    "arrow.right"
        case .rtl:    "arrow.left"
        case .scroll: "arrow.up.arrow.down"
        }
    }
}
