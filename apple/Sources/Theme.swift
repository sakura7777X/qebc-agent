import SwiftUI

/// 白底黑字，唯一的彩色是出错时的红。
enum Theme {
    static let surface = Color(white: 0.98)
    static let surface2 = Color(white: 0.957)
    static let line = Color(red: 0.918, green: 0.918, blue: 0.925)
    static let line2 = Color(red: 0.84, green: 0.84, blue: 0.855)
    static let ink = Color(white: 0.067)
    static let ink2 = Color(red: 0.36, green: 0.36, blue: 0.385)
    static let ink3 = Color(red: 0.52, green: 0.52, blue: 0.55)
    static let faint = Color(red: 0.79, green: 0.79, blue: 0.81)
    static let red = Color(red: 0.82, green: 0.2, blue: 0.17)
    static let redSurface = Color(red: 0.99, green: 0.933, blue: 0.93)

    #if os(iOS)
    static let radius: CGFloat = 22
    static let title = Font.system(size: 22, weight: .semibold)
    static let body = Font.system(size: 15)
    static let small = Font.system(size: 13)
    #else
    static let radius: CGFloat = 14
    static let title = Font.system(size: 17, weight: .semibold)
    static let body = Font.system(size: 13)
    static let small = Font.system(size: 12)
    #endif
}

/// 圆环上的一段，两端切口平行。
private struct RingSegment: Shape {
    let start: Double, end: Double
    let cutStart: Double, cutEnd: Double

    func path(in rect: CGRect) -> Path {
        let s = Double(min(rect.width, rect.height))
        let c = CGPoint(x: rect.midX - s * 0.03, y: rect.midY - s * 0.03)
        let outer = s * 0.48, inner = s * 0.32
        func angle(_ base: Double, _ cut: Double, _ r: Double) -> Angle { .radians(base + asin(cut * s / r)) }
        var p = Path()
        p.addArc(center: c, radius: outer, startAngle: angle(start, cutStart, outer),
                 endAngle: angle(end, -cutEnd, outer), clockwise: false)
        p.addArc(center: c, radius: inner, startAngle: angle(end, -cutEnd, inner),
                 endAngle: angle(start, cutStart, inner), clockwise: true)
        p.closeSubpath()
        return p
    }
}

private struct Tail: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height)
        let c = CGPoint(x: rect.midX - s * 0.03, y: rect.midY - s * 0.03)
        let k = CGFloat(0.5).squareRoot(), w = s * 0.08
        let (a, b) = (s * 0.208, s * 0.547)
        func point(_ r: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(x: c.x + k * r - k * side, y: c.y + k * r + k * side)
        }
        return Path { $0.addLines([point(a, w), point(b, w), point(b, -w), point(a, -w)]); $0.closeSubpath() }
    }
}

/// QENC 的标志：三段圆环是三把私钥，两段实、一段虚，意思是任意两把就能打开。
struct Mark: View {
    var size: CGFloat
    var lit = false

    var body: some View {
        let half = 0.023, tail = 0.126
        ZStack {
            RingSegment(start: .pi / 4, end: .pi * 11 / 12, cutStart: tail, cutEnd: half).fill(Theme.ink)
            RingSegment(start: .pi * 11 / 12, end: .pi * 19 / 12, cutStart: half, cutEnd: half).fill(Theme.ink)
            RingSegment(start: .pi * 19 / 12, end: .pi * 9 / 4, cutStart: half, cutEnd: tail)
                .fill(lit ? Theme.ink : Theme.faint)
            Tail().fill(Theme.ink)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct KeyGlyph: View {
    var on: Bool
    var side: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: side * 0.3, style: .continuous)
            .fill(on ? Theme.ink : .white)
            .overlay {
                RoundedRectangle(cornerRadius: side * 0.3, style: .continuous)
                    .strokeBorder(on ? Theme.ink : Theme.line2)
            }
            .overlay {
                Image(systemName: "key")
                    .font(.system(size: side * 0.36, weight: .medium))
                    .foregroundStyle(on ? .white : Theme.faint)
            }
            .frame(width: side, height: side)
    }
}

struct SolidButton: ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        #if os(iOS)
        let (height, corner, font): (CGFloat, CGFloat, Font) = (52, 16, .system(size: 17, weight: .medium))
        #else
        let (height, corner, font): (CGFloat, CGFloat, Font) = (34, 10, .system(size: 13))
        #endif
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        return configuration.label
            .font(font)
            .lineLimit(1)
            .foregroundStyle(primary ? .white : Theme.ink)
            #if os(iOS)
            .frame(maxWidth: .infinity)
            #else
            .padding(.horizontal, 20)
            .frame(minWidth: 108)
            #endif
            .frame(height: height)
            .background(shape.fill(primary ? Theme.ink.opacity(hover ? 0.82 : 1) : hover ? Theme.surface2 : .white))
            .overlay { if !primary { shape.strokeBorder(Theme.line2) } }
            .opacity(configuration.isPressed ? 0.7 : enabled ? 1 : 0.35)
            .contentShape(shape)
            .onHover { hover = $0 }
    }
}

struct QuietButton: ButtonStyle {
    var color = Theme.ink3
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(hover || configuration.isPressed ? Theme.ink : color)
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                #if os(iOS)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 44, height: 44)
                #else
                .font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 26)
                #endif
                .foregroundStyle(hover ? Theme.ink : Theme.ink2)
                .background(RoundedRectangle(cornerRadius: 7).fill(hover ? Theme.surface2 : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

struct ProgressRing: View {
    var value: Double
    var size: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(Theme.line, lineWidth: size * 0.07)
            Circle().trim(from: 0, to: max(0.002, value))
                .stroke(Theme.ink, style: StrokeStyle(lineWidth: size * 0.07, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int(value * 100))%")
                .font(.system(size: size * 0.2, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.ink)
        }
        .frame(width: size, height: size)
    }
}

struct Badge: View {
    let good: Bool
    var size: CGFloat

    var body: some View {
        Circle().fill(good ? Theme.ink : Theme.redSurface)
            .overlay {
                Image(systemName: good ? "checkmark" : "exclamationmark")
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(good ? .white : Theme.red)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
