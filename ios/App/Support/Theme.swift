import SwiftUI
import UIKit

/// The app's look, shared with its sibling 有影 (~/code/uiann,
/// docs/design/palette.md): always dark, warm charcoal surfaces and warm
/// off-white text. Where 有影's accent is 柿色 orange, 上好's is the icon's
/// 檨仔黃 mango yellow. Colour is otherwise kept for meaning (over-limit
/// counts, timing warnings).
enum Theme {
    /// The icon's mango yellow: filled buttons (with dark text), links,
    /// progress and small marks. 11.4:1 on the background.
    static let brand = Color(uiBrand)
    static let uiBrand = rgb(0xF2C159)
    static let onBrand = Color(rgb(0x1A1A1A))
    static let uiAccent = uiBrand
    static let accent = brand

    // 有影's surfaces and text.
    static let canvas = Color(rgb(0x0E0F11))
    static let surface = Color(rgb(0x17191C))
    static let sunken = Color(rgb(0x22252A))
    static let hairline = Color(rgb(0x2E3238))
    /// Card outlines: 有影's borderStrong, visible on the charcoal.
    static let border = Color(rgb(0x3A3F46))
    static let text = Color(uiText)
    static let muted = Color(rgb(0xA3A7AE))
    static let faint = Color(rgb(0x8C9199))

    static let dangerBG = Color(rgb(0x3A2223))
    static let dangerText = Color(rgb(0xFF7B7F))
    static let warnBG = Color(rgb(0x382F1C))
    static let warnText = Color(rgb(0xE8C27A))
    static let infoBG = Color(rgb(0x1C2F3D))
    static let infoText = Color(rgb(0x91C7EA))

    static let uiText = rgb(0xF2F1EE)
    static let uiWarnText = rgb(0xE8C27A)

    static let cardRadius: CGFloat = 20

    private static func rgb(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// A rounded grouped-style card.
struct Card<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1))
    }
}

/// A coloured notice with an icon.
struct Notice: View {
    enum Kind { case info, warn, danger }
    var kind: Kind = .warn
    var text: Text

    var body: some View {
        Label {
            text.fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: kind == .info ? "info.circle.fill" : kind == .warn ? "exclamationmark.triangle.fill" : "xmark.octagon.fill")
        }
        .font(.subheadline)
        .foregroundStyle(kind == .info ? Theme.infoText : kind == .warn ? Theme.warnText : Theme.dangerText)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(kind == .info ? Theme.infoBG : kind == .warn ? Theme.warnBG : Theme.dangerBG,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// The big amber button, like the icon: yellow with near-black text.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            // Disabled is a solid grey, never see-through: it often sits
            // over a scrolling list.
            .foregroundStyle(isEnabled ? Theme.onBrand : Theme.faint)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity)
            .background(isEnabled ? Theme.brand.opacity(configuration.isPressed ? 0.8 : 1) : Theme.sunken,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A secondary full-width button on a tinted fill.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(Theme.text)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity)
            .background(Theme.sunken.opacity(configuration.isPressed ? 0.6 : 1),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// An icon on a quiet neutral tile. Amber is kept for the main button,
/// links and state, so tiles stay ink on grey.
struct IconTile: View {
    var systemName: String
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.44, weight: .medium))
            .foregroundStyle(Theme.text)
            .frame(width: size, height: size)
            .background(Theme.sunken, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
    }
}

/// A step number: ink on a hairline ring.
struct StepNumber: View {
    let number: Int

    var body: some View {
        Text("\(number)")
            .font(.footnote.weight(.semibold).monospacedDigit())
            .foregroundStyle(Theme.text)
            .frame(width: 24, height: 24)
            .overlay(Circle().stroke(Theme.text.opacity(0.25), lineWidth: 1))
    }
}

extension View {
    /// Lists and forms on the app's charcoal instead of the system greys.
    func themedList() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.canvas)
            // Sheets otherwise get the system's lighter grey.
            .presentationBackground(Theme.canvas)
    }
}
