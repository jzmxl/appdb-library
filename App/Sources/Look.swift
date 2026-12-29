import ShelfKit
import SwiftUI

enum Look {
    static let night = Color(red: 0.063, green: 0.075, blue: 0.110)
    static let card = Color(red: 0.114, green: 0.133, blue: 0.188)
    static let raised = Color(red: 0.176, green: 0.204, blue: 0.282)
    static let pine = Color(red: 0.071, green: 0.212, blue: 0.192)
    static let soft = Color(red: 0.690, green: 0.722, blue: 0.808)
    static let ink = Color(red: 0.040, green: 0.060, blue: 0.100)
    static let coral = Color(red: 1.0, green: 0.62, blue: 0.53)

    static let tiles: [Color] = [
        Color(red: 0.498, green: 0.467, blue: 0.867), Color(red: 0.780, green: 0.302, blue: 0.160), Color(red: 0.086, green: 0.520, blue: 0.392),
        Color(red: 0.180, green: 0.480, blue: 0.800), Color(red: 0.780, green: 0.290, blue: 0.460), Color(red: 0.640, green: 0.400, blue: 0.070)]

    static func size(_ bytes: Int64) -> String { bytes > 0 ? ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) : "" }

    static func day(_ date: Date) -> String {
        let c = Calendar.current
        if c.isDateInToday(date) { return "today" }
        if c.isDateInYesterday(date) { return "yesterday" }
        let sameYear = c.component(.year, from: date) == c.component(.year, from: .now)
        return sameYear ? date.formatted(.dateTime.day().month(.abbreviated)) : date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}

enum Accent: String, CaseIterable {
    case mint = "Mint", violet = "Violet", sky = "Sky", coral = "Coral", gold = "Gold"
    var color: Color {
        switch self {
        case .mint: return Color(red: 0.365, green: 0.792, blue: 0.647)
        case .violet: return Color(red: 0.706, green: 0.678, blue: 0.965)
        case .sky: return Color(red: 0.490, green: 0.745, blue: 0.965)
        case .coral: return Color(red: 0.965, green: 0.627, blue: 0.510)
        case .gold: return Color(red: 0.941, green: 0.757, blue: 0.376)
        }
    }
}

private struct AccentKey: EnvironmentKey { static let defaultValue = Accent.mint.color }
extension EnvironmentValues { var accent: Color { get { self[AccentKey.self] } set { self[AccentKey.self] = newValue } } }

/// The app's own icon, or its first letter on a colour when appdb has none.
struct Icon: View {
    var build: Build
    var side: CGFloat

    private var letter: some View {
        let n = build.name.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 997 }
        return Look.tiles[n % Look.tiles.count]
            .overlay(Text(build.name.prefix(1).uppercased()).font(.system(size: side * 0.46, weight: .semibold, design: .rounded)).foregroundColor(.white))
    }

    var body: some View {
        Group {
            if let url = build.icon {
                AsyncImage(url: url) { if let i = $0.image { i.resizable().scaledToFill() } else { letter } }
            } else { letter }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.225, style: .continuous))
        .accessibilityHidden(true)
    }
}

extension String { var opened: String { prefix(1).uppercased() + dropFirst() } }

struct Wide: ButtonStyle {
    var quiet = false
    @Environment(\.accent) private var accent
    @Environment(\.isEnabled) private var on
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).frame(maxWidth: .infinity, minHeight: 50).padding(.horizontal, 12)
            .foregroundColor(!on ? Look.soft : quiet ? .white : Look.ink).background(quiet || !on ? Look.raised : accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct Pill: ButtonStyle {
    var quiet = false
    @Environment(\.accent) private var accent
    @Environment(\.isEnabled) private var on
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize().padding(.horizontal, 14).padding(.vertical, 8)
            .foregroundColor(!on ? Look.soft : quiet ? .white : Look.ink).background(quiet || !on ? Look.raised : accent, in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1).frame(minHeight: 44).contentShape(Rectangle())
    }
}

extension View {
    func panel(_ color: Color = Look.card) -> some View { background(color, in: RoundedRectangle(cornerRadius: 18, style: .continuous)) }
}

struct Bar: View {
    var value: Double
    @Environment(\.accent) private var accent
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        GeometryReader { g in
            Capsule().fill(Look.raised).overlay(alignment: .leading) { Capsule().fill(accent).frame(width: g.size.width * min(1, max(0, value))) }
        }
        .frame(height: 6).animation(still ? nil : .easeOut(duration: 0.4), value: value).accessibilityHidden(true)
    }
}
