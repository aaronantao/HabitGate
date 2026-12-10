import SwiftUI
import AppKit

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: - Groups

/// A titled group: a sentence-case heading above a white rounded box, like System Settings.
struct Module<Content: View>: View {
    let title: String
    var symbol: String?
    var trailing: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.uiStrong).accessibilityAddTraits(.isHeader)
                Spacer()
                if let trailing { Text(trailing).font(.callout).foregroundStyle(.secondary).monospacedDigit() }
            }
            .padding(.horizontal, 2)
            VStack(alignment: .leading, spacing: 12) { content() }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .card()
        }
    }
}

extension View {
    /// A grouped box: system surface colour with a hairline edge.
    func card(cornerRadius: CGFloat = 10) -> some View {
        modifier(Card(cornerRadius: cornerRadius))
    }
}

/// A raised group: surface colour, hairline edge and a soft shadow, so it lifts off the window like the mockup.
private struct Card: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(shape.fill(Theme.surface)
                .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.07), radius: 9, y: 4)
                .shadow(color: .black.opacity(scheme == .dark ? 0.25 : 0.05), radius: 1, y: 0.5))
            .overlay(shape.strokeBorder(Theme.line.opacity(scheme == .dark ? 0.7 : 0.6), lineWidth: 0.5))
    }
}

/// The window background: the desktop shows faintly through a frosted layer tinted with the canvas grey.
/// macOS turns it solid when Reduce Transparency is on.
struct WindowBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .underWindowBackground
        v.blendingMode = .behindWindow
        v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

// MARK: - Adaptive columns

/// Lays children out in equal columns: as many as fit at `minWidth` each (never more than there are children),
/// wrapping onto new rows. Everything reflows as the window is resized.
struct AdaptiveColumns: Layout {
    var minWidth: CGFloat
    var spacing: CGFloat = 16
    var maxColumns = Int.max

    private func columns(_ width: CGFloat, _ count: Int) -> Int {
        max(1, min(count, maxColumns, Int((width + spacing) / (minWidth + spacing))))
    }

    private func width(_ proposal: ProposedViewSize, _ count: Int) -> CGFloat {
        if let w = proposal.width, w.isFinite { return w }
        return minWidth * CGFloat(min(count, maxColumns, 3)) + spacing * CGFloat(max(0, min(count, 3) - 1))
    }

    private func rows(_ w: CGFloat, _ subviews: Subviews) -> (colWidth: CGFloat, cols: Int, heights: [CGFloat]) {
        let c = columns(w, subviews.count)
        let cw = (w - spacing * CGFloat(c - 1)) / CGFloat(c)
        let heights = stride(from: 0, to: subviews.count, by: c).map { start in
            subviews[start..<min(start + c, subviews.count)]
                .map { $0.sizeThatFits(ProposedViewSize(width: cw, height: nil)).height }.max() ?? 0
        }
        return (cw, c, heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let w = width(proposal, subviews.count)
        let r = rows(w, subviews)
        return CGSize(width: w, height: r.heights.reduce(0, +) + spacing * CGFloat(max(0, r.heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let r = rows(bounds.width, subviews)
        var y = bounds.minY
        for (rowIndex, h) in r.heights.enumerated() {
            for col in 0..<r.cols {
                let i = rowIndex * r.cols + col
                guard i < subviews.count else { break }
                subviews[i].place(at: CGPoint(x: bounds.minX + CGFloat(col) * (r.colWidth + spacing), y: y),
                                  anchor: .topLeading, proposal: ProposedViewSize(width: r.colWidth, height: h))
            }
            y += h + spacing
        }
    }
}

extension View {
    /// Groups nearby glass controls so they blend and morph into one another (macOS 26+).
    @ViewBuilder func glassGroup(spacing: CGFloat = 8) -> some View {
        if #available(macOS 26.0, *) { GlassEffectContainer(spacing: spacing) { self } } else { self }
    }

    /// Gives glass an identity so it morphs into its replacement when the layout changes (macOS 26+).
    @ViewBuilder func glassMorph(_ id: String, in ns: Namespace.ID) -> some View {
        if #available(macOS 26.0, *) { glassEffectID(id, in: ns) } else { self }
    }

}
