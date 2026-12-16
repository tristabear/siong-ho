import SwiftUI
import UIKit

/// The app's look: native iOS grouped surfaces, with the icon's amber as
/// the accent and colour otherwise kept for meaning (over-limit counts,
/// timing warnings).
enum Theme {
    /// The icon's mustard yellow. Filled buttons use it with dark text in
    /// both light and dark mode, like the icon itself.
    static let brand = Color(uiBrand)
    static let uiBrand = UIColor(red: 0xF2 / 255, green: 0xC1 / 255, blue: 0x59 / 255, alpha: 1)
    static let onBrand = Color(red: 0x1A / 255, green: 0x1A / 255, blue: 0x1A / 255)
    /// Amber dark enough to read as text on light backgrounds; the icon's
    /// yellow in dark mode. Matches the AccentColor asset.
    static let uiAccent = uiDynamic(light: 0xA0660E, dark: 0xF2C159)
    static let accent = Color(uiAccent)

    /// Cream from the icon's corner in light mode; the system's dark
    /// grouped background in dark mode.
    static let uiCanvas = UIColor { traits in
        traits.userInterfaceStyle == .dark ? .systemGroupedBackground : rgb(0xF6F1E7)
    }
    static let canvas = Color(uiCanvas)
    /// A pale mango wash for icon tiles and the play button.
    static let mangoWash = dynamic(light: 0xFCEBC2, dark: 0x3A2F18)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let sunken = Color(uiColor: .tertiarySystemFill)
    /// An opaque grey for disabled buttons that sit over scrolling content.
    static let disabledFill = Color(UIColor { $0.userInterfaceStyle == .dark ? .systemGray5 : rgb(0xE8E0D0) })
    static let text = Color.primary
    static let muted = Color.secondary
    static let faint = Color(uiColor: .tertiaryLabel)

    static let dangerBG = dynamic(light: 0xFDEBEC, dark: 0x3A2223)
    static let dangerText = dynamic(light: 0xB3261E, dark: 0xF2A6A4)
    static let warnBG = dynamic(light: 0xFBF0D5, dark: 0x382F1C)
    static let warnText = dynamic(light: 0x8A5A00, dark: 0xE8C27A)
    static let infoBG = dynamic(light: 0xE6F2FB, dark: 0x1C2F3D)
    static let infoText = dynamic(light: 0x1F6C9F, dark: 0x91C7EA)

    static let uiText = UIColor.label
    static let uiWarnText = uiDynamic(light: 0x8A5A00, dark: 0xE8C27A)

    static let cardRadius: CGFloat = 20

    private static func uiDynamic(light: UInt32, dark: UInt32) -> UIColor {
        UIColor { traits in rgb(traits.userInterfaceStyle == .dark ? dark : light) }
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiDynamic(light: light, dark: dark))
    }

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
            .background(isEnabled ? Theme.brand.opacity(configuration.isPressed ? 0.8 : 1) : Theme.disabledFill,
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
            .foregroundStyle(Theme.accent)
            .frame(width: size, height: size)
            .background(Theme.mangoWash, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
    }
}

/// A step number: dark ink on a mango disc, like the icon.
struct StepNumber: View {
    let number: Int

    var body: some View {
        Text("\(number)")
            .font(.footnote.weight(.bold).monospacedDigit())
            .foregroundStyle(Theme.onBrand)
            .frame(width: 24, height: 24)
            .background(Theme.brand, in: Circle())
    }
}

extension View {
    /// Lists and forms on the cream background instead of system grey.
    func themedList() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.canvas)
            .presentationBackground(Theme.canvas)
    }
}
