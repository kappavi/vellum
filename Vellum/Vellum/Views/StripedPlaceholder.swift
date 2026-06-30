import SwiftUI

/// Diagonal striped placeholder used for covers & illustrations until real
/// images are wired in. Mirrors the CSS `repeating-linear-gradient(45deg,…)`.
struct StripedPlaceholder: View {
    let a: Color
    let b: Color
    var stripe: CGFloat = 8
    var label: String? = nil   // "cover" / "illustration" chip

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(a))
            let step = stripe * 2
            var x = -size.height
            while x < size.width {
                var p = Path()
                p.move(to: CGPoint(x: x, y: 0))
                p.addLine(to: CGPoint(x: x + stripe, y: 0))
                p.addLine(to: CGPoint(x: x + stripe + size.height, y: size.height))
                p.addLine(to: CGPoint(x: x + size.height, y: size.height))
                p.closeSubpath()
                ctx.fill(p, with: .color(b))
                x += step
            }
        }
        .overlay(alignment: .topLeading) {
            if let label {
                Text(label)
                    .font(Fonts.mono(10))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(.black.opacity(0.28), in: Capsule())
                    .padding(8)
            }
        }
    }
}
