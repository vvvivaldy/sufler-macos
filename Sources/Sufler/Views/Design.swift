import SwiftUI

extension Color {
    static let pine = Color(red: 0.03, green: 0.49, blue: 0.42)
    static let sea = Color(
        nsColor: NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua {
                return NSColor(srgbRed: 0.38, green: 0.88, blue: 0.75, alpha: 1)
            }
            return NSColor(srgbRed: 0.015, green: 0.40, blue: 0.345, alpha: 1)
        })
    static let hairline = Color.primary.opacity(0.09)
}

struct ActionStyle: ButtonStyle {
    var featured = false
    var destructive = false
    var dense = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let color: Color = destructive ? .red : .pine
        configuration.label.font(.system(size: dense ? 12 : 13, weight: .semibold))
            .padding(.horizontal, dense ? 11 : 16)
            .frame(height: dense ? 30 : 38)
            .foregroundStyle(featured ? .white : destructive ? Color.red : Color.primary)
            .background(
                RoundedRectangle(cornerRadius: dense ? 9 : 11, style: .continuous).fill(
                    featured ? color : .primary.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: dense ? 9 : 11, style: .continuous).strokeBorder(
                    .primary.opacity(featured ? 0 : 0.06))
            )
            .opacity(enabled ? (configuration.isPressed ? 0.65 : 1) : 0.44)
            .contentShape(Rectangle())
    }
}

struct Heading<Actions: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let actions: Actions
    init(_ title: String, _ subtitle: String = "", @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.subtitle = subtitle
        self.actions = actions()
    }
    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 26, weight: .bold, design: .rounded))
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(
                        horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            actions
        }
    }
}

struct Tile<Content: View>: View {
    var inset: CGFloat = 17
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 13) { content }
            .padding(inset).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.background.opacity(0.69)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.hairline))
    }
}

struct RowLabel: View {
    let icon: String
    let title: String
    var detail: String?
    init(_ icon: String, _ title: String, _ detail: String? = nil) {
        self.icon = icon
        self.title = title
        self.detail = detail
    }
    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: icon).font(.system(size: 16, weight: .medium)).frame(width: 22).foregroundStyle(Color.sea)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold))
                if let detail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(
                        horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct Backdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.05, green: 0.16, blue: 0.22), Color(red: 0.06, green: 0.33, blue: 0.36),
                    Color(red: 0.12, green: 0.52, blue: 0.47),
                ], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(
                colors: [.mint.opacity(0.52), .clear], center: .bottomLeading, startRadius: 5, endRadius: 340)
            RadialGradient(colors: [.cyan.opacity(0.24), .clear], center: .topTrailing, startRadius: 5, endRadius: 310)
            Canvas { context, size in
                for i in 0..<38 {
                    let t = CGFloat(i) / 37
                    let w = size.width
                    let h = size.height
                    var p = Path()
                    p.move(to: CGPoint(x: -1, y: h * (0.62 + 0.38 * t)))
                    p.addCurve(
                        to: CGPoint(x: w + 1, y: h * (0.15 + 0.55 * t)),
                        control1: CGPoint(x: w * 0.32, y: -h * (0.44 - t * 0.34)),
                        control2: CGPoint(x: w * 0.56, y: h * (1.9 - t * 0.7)))
                    context.stroke(p, with: .color(.white.opacity(0.08 + Double(t) * 0.14)), lineWidth: 0.65)
                }
            }
        }
    }
}

struct Note: View {
    let text: String
    var icon = "info.circle"
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: icon)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }.font(.system(size: 12)).foregroundStyle(.secondary)
    }
}

struct Empty: View {
    let icon: String
    let title: String
    let details: String
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 36, weight: .light)).foregroundStyle(Color.sea)
            Text(title).font(.title3.bold())
            Text(details).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(3).frame(
                maxWidth: 355)
        }.frame(maxWidth: .infinity).padding(.vertical, 40)
    }
}

struct StatusDot: View {
    var color: Color
    var body: some View {
        Circle().fill(color).frame(width: 8, height: 8).padding(3).background(color.opacity(0.12), in: Circle())
    }
}

extension View {
    func page() -> some View {
        self.padding(.horizontal, 30).padding(.top, 30).padding(.bottom, 24).frame(
            maxWidth: 940, alignment: .topLeading
        ).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
