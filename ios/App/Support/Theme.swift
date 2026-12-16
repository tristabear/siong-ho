import SwiftUI
import UIKit

/// The web app's palette (editor/app/globals.css): warm monochrome, with
/// colour reserved for meaning - over-limit counts and timing warnings.
enum Theme {
    static let canvas = dynamic(light: 0xFBFBFA, dark: 0x191918)
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x212120)
    static let sunken = dynamic(light: 0xF7F6F3, dark: 0x1C1C1B)
    static let border = dynamic(light: 0xEAEAEA, dark: 0x302F2D)
    static let text = dynamic(light: 0x2F3437, dark: 0xECEAE6)
    static let muted = dynamic(light: 0x787774, dark: 0x9D9B95)
    static let faint = dynamic(light: 0x9B9A97, dark: 0x7C7A74)
    static let dangerBG = dynamic(light: 0xFDEBEC, dark: 0x3A2223)
    static let dangerText = dynamic(light: 0x9F2F2D, dark: 0xF2A6A4)
    static let warnBG = dynamic(light: 0xFBF3DB, dark: 0x382F1C)
    static let warnText = dynamic(light: 0x956400, dark: 0xE3C07A)
    static let infoBG = dynamic(light: 0xE1F3FE, dark: 0x1C2F3D)
    static let infoText = dynamic(light: 0x1F6C9F, dark: 0x91C7EA)

    static let uiText = uiDynamic(light: 0x2F3437, dark: 0xECEAE6)
    static let uiWarnText = uiDynamic(light: 0x956400, dark: 0xE3C07A)

    static let cardRadius: CGFloat = 10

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

/// A flat card with a 1px rule, as the web app's `.panel`.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).stroke(Theme.border, lineWidth: 1))
    }
}

/// A notice line (`.notice` / `.error` on the web).
struct Notice: View {
    enum Kind { case info, warn, danger }
    var kind: Kind = .warn
    var text: Text

    var body: some View {
        text
            .font(.subheadline)
            .foregroundStyle(kind == .info ? Theme.infoText : kind == .warn ? Theme.warnText : Theme.dangerText)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(kind == .info ? Theme.infoBG : kind == .warn ? Theme.warnBG : Theme.dangerBG,
                        in: RoundedRectangle(cornerRadius: 6))
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(Theme.canvas)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(Theme.text.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline)
            .foregroundStyle(Theme.text)
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .background(Theme.sunken.opacity(configuration.isPressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 1))
    }
}
