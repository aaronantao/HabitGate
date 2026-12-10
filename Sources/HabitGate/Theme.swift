import SwiftUI
import AppKit

// MARK: - Tokens

extension Color {
    /// A colour that follows light / dark appearance and, when given, the Increase Contrast setting.
    init(light: UInt32, dark: UInt32, contrastLight: UInt32? = nil, contrastDark: UInt32? = nil) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua,
                                                    .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
            let hex: UInt32
            switch match {
            case .accessibilityHighContrastDarkAqua?: hex = contrastDark ?? dark
            case .accessibilityHighContrastAqua?: hex = contrastLight ?? light
            case .darkAqua?: hex = dark
            default: hex = light
            }
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                           green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

enum Theme {
    /// Window background and raised groups, Apple's system greys.
    static let paper = Color(light: 0xF5F5F7, dark: 0x1E1E20)
    static let surface = Color(light: 0xFFFFFF, dark: 0x2C2C2E)
    static let ink = Color.primary
    static let inkSoft = Color.secondary
    /// Hairlines between rows and around groups. Clearly visible with Increase Contrast.
    static let line = Color(light: 0xD8D8DE, dark: 0x46464A, contrastLight: 0x8E8E93, contrastDark: 0x98989D)
    /// The empty part of progress bars and the gate.
    static let track = Color(light: 0xDCDCE1, dark: 0x4A4A4E, contrastLight: 0x8E8E93, contrastDark: 0x98989D)
    /// Progress follows the accent colour chosen in System Settings.
    static let fill = Color.accentColor
    /// Done, and open blocks.
    static let done = Color(light: 0x1F8A55, dark: 0x3DD68C, contrastLight: 0x16683F, contrastDark: 0x5BE3A0)
    /// Keys: unlocks you have earned.
    static let key = Color(light: 0xD98A00, dark: 0xF2B233)
    static let keyInk = Color(light: 0x3A2A00, dark: 0x1A1400)
    static let keyWash = Color(light: 0xFFF3D6, dark: 0x3A2E12)
    /// Locked: something is blocked right now.
    static let lock = Color(light: 0xC9353B, dark: 0xFF6B70, contrastLight: 0x9E1F25, contrastDark: 0xFF8A8E)
    static let lockWash = Color(light: 0xFBE6EC, dark: 0x3A1C26)
    /// Hover and unfocused selection in lists.
    static let hover = Color.primary.opacity(0.04)
    static let selectionIdle = Color.primary.opacity(0.08)
    /// Keyboard focus ring.
    static let focus = Color(nsColor: .keyboardFocusIndicatorColor)
}

// MARK: - Text size

/// App-wide text size (100–200%), set in Settings. Fonts and fixed layout sizes scale with it.
enum TextScale {
    static let key = "textScale"
    static var value: CGFloat {
        let v = UserDefaults.standard.double(forKey: key)
        return v == 0 ? 1 : CGFloat(min(2, max(1, v)))
    }
    static func pt(_ size: CGFloat) -> CGFloat { (size * value).rounded() }
}

/// macOS text styles (Large Title 26, Title 3 15, Headline / Body 13, Callout 12, Subheadline 11),
/// times HabitGate's text-size setting.
extension Font {
    static func display(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: TextScale.pt(size), weight: weight)
    }
    static var largeTitleHG: Font { .system(size: TextScale.pt(26), weight: .bold) }
    static var title3HG: Font { .system(size: TextScale.pt(15), weight: .semibold) }
    static var ui: Font { .system(size: TextScale.pt(13)) }
    static var uiStrong: Font { .system(size: TextScale.pt(13), weight: .semibold) }
    static var callout: Font { .system(size: TextScale.pt(12)) }
    static var uiSmall: Font { .system(size: TextScale.pt(11)) }
    static var uiLarge: Font { .system(size: TextScale.pt(15), weight: .semibold) }
    static var body15: Font { .system(size: TextScale.pt(15)) }
    static func emoji(_ size: CGFloat) -> Font { .system(size: TextScale.pt(size)) }
    /// Rounded numerals for the few big numbers.
    static func number(_ size: CGFloat) -> Font { .system(size: TextScale.pt(size), weight: .semibold, design: .rounded) }
}

// MARK: - Motion

extension View {
    /// Animates `value` changes, or cross-fades only when Reduce Motion is on.
    func motion<V: Equatable>(_ animation: Animation = .smooth(duration: 0.35), value: V) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }
}

private struct MotionModifier<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: V
    func body(content: Content) -> some View {
        content.animation(reduceMotion ? .easeInOut(duration: 0.15) : animation, value: value)
    }
}

// MARK: - Buttons
//
// Standard macOS capsule buttons: macOS supplies hover, press, focus and disabled states.
// Liquid Glass is left to the toolbar and sidebar, which macOS draws itself.

/// The main action of a view, in the accent colour.
struct FillButtonStyle: PrimitiveButtonStyle {
    var tint: Color? = nil
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration).font(.uiStrong)
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(tint)
    }
}

/// Spending an earned key: a bordered button washed in marigold.
struct KeyButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            HStack(spacing: 5) { Image(systemName: "key.fill").foregroundStyle(Theme.key); configuration.label }
        }
        .font(.ui.weight(.medium))
        .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(Theme.key)
    }
}

/// Secondary and in-row actions: a plain bordered capsule.
struct QuietButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration).font(.ui.weight(.medium))
            .buttonStyle(.bordered).buttonBorderShape(.capsule)
    }
}

/// Small round icon buttons (+, −).
struct IconButtonStyle: PrimitiveButtonStyle {
    var filled = false
    func makeBody(configuration: Configuration) -> some View {
        let button = Button(role: configuration.role, action: configuration.trigger) {
            configuration.label.frame(width: TextScale.pt(14), height: TextScale.pt(14))
        }
        .font(.system(size: TextScale.pt(11), weight: .bold))
        .buttonBorderShape(.circle)
        if filled { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered) }
    }
}

// MARK: - Shared pieces

/// Page scaffold: an optional line of explanation, then the content, centred at a readable width.
/// The page's main action goes in the window toolbar, where Mac apps keep it.
struct Page<Content: View, Actions: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var actions: () -> Actions
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let subtitle {
                    Text(subtitle).font(.ui).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                content()
            }
            .pageFrame()
        }
        .navigationTitle(title)
        .toolbar { ToolbarItem(placement: .automatic) { actions() } }
    }
}

extension View {
    /// Readable width (about 680 pt, more with larger text), centred in the window.
    func pageFrame(maxWidth: CGFloat = 680) -> some View {
        padding(.horizontal, 32).padding(.top, 20).padding(.bottom, 40)
            .frame(maxWidth: maxWidth * TextScale.value)
            .frame(maxWidth: .infinity)
    }
}

extension Page where Actions == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.subtitle = subtitle; self.actions = { EmptyView() }; self.content = content
    }
}

struct SectionHeading: View {
    let text: String
    var detail: String?
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(.display(20)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).font(.ui).foregroundStyle(Theme.inkSoft) }
            Spacer()
        }
    }
}

struct AppIcon: View {
    let bundleID: String
    var size: CGFloat = 20
    var body: some View {
        Image(nsImage: AppCatalog.icon(bundleID)).resizable().interpolation(.high)
            .frame(width: TextScale.pt(size), height: TextScale.pt(size))
            .accessibilityHidden(true)
    }
}

// MARK: - Feedback for significant moments

@MainActor
enum Feedback {
    static let soundKey = "playSounds"
    static var soundsOn: Bool { UserDefaults.standard.object(forKey: soundKey) as? Bool ?? true }

    /// A habit just reached its goal.
    static func habitDone(_ name: String) {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        announce("\(name) done")
    }

    /// A block just opened. The most important moment in the app, so it also gets a sound.
    static func blockOpened(_ name: String) {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        if soundsOn { NSSound(named: "Glass")?.play() }
        announce("\(name) is open")
    }

    static func announce(_ text: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}
