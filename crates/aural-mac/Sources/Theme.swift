import SwiftUI

enum Theme {
    static let bg = Color(red: 0.045, green: 0.05, blue: 0.09)
    static let teal = Color(red: 0.22, green: 0.90, blue: 0.80)
    static let violet = Color(red: 0.55, green: 0.42, blue: 1.0)
    static let magenta = Color(red: 1.0, green: 0.38, blue: 0.70)
    static let text2 = Color.white.opacity(0.55)
    static let stroke = Color.white.opacity(0.09)

    static let gradient = Gradient(colors: [teal, violet, magenta])
    static let aurora = LinearGradient(gradient: gradient, startPoint: .leading, endPoint: .trailing)
}

extension View {
    func panel(radius: CGFloat = 20) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.white.opacity(0.045)))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.14), .white.opacity(0.03)],
                                                 startPoint: .top, endPoint: .bottom)))
    }
}

struct Backdrop: View {
    var body: some View {
        ZStack {
            Theme.bg
            RadialGradient(colors: [Theme.violet.opacity(0.28), .clear], center: .topLeading, startRadius: 0, endRadius: 560)
            RadialGradient(colors: [Theme.teal.opacity(0.15), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 520)
        }
        .ignoresSafeArea()
    }
}

struct Pill: View {
    let title: String
    var icon: String? = nil
    var active = false

    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.system(size: 11, weight: .semibold)) }
            Text(title).font(.system(size: 12, weight: .medium))
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .foregroundStyle(active ? Color.black.opacity(0.85) : Color.white.opacity(0.85))
        .background(active ? AnyShapeStyle(Theme.aurora) : AnyShapeStyle(Color.white.opacity(0.08)), in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.stroke))
    }
}

struct AuroraButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.black.opacity(0.85))
            .padding(.horizontal, 18).padding(.vertical, 9)
            .background(Theme.aurora, in: Capsule())
            .shadow(color: Theme.violet.opacity(enabled ? 0.45 : 0), radius: 12, y: 4)
            .opacity(!enabled ? 0.35 : configuration.isPressed ? 0.8 : 1)
    }
}

struct GhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.9))
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background(Color.white.opacity(configuration.isPressed ? 0.14 : 0.08), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.stroke))
    }
}
