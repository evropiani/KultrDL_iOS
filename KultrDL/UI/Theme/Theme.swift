import KultrDLCore
import SwiftUI
import UIKit

extension Color {
    /** An opaque colour from packed 0xRRGGBB (or 0xAARRGGBB, alpha ignored). */
    init(argb: UInt32) {
        self.init(
            .sRGB,
            red: Double((argb >> 16) & 0xff) / 255,
            green: Double((argb >> 8) & 0xff) / 255,
            blue: Double(argb & 0xff) / 255,
            opacity: 1
        )
    }
}

/** The K apps' orange. */
let defaultAccent: UInt32 = 0xFF7A3D

/**
 * The K apps' palette, as in Kultr: cream pages and warm black text in
 * light mode, warm charcoal in dark, and one orange for whatever you can
 * tap. Colour is flat everywhere; the artwork is the only colourful thing
 * on screen. With "Colour from artwork" on, the accent comes from what is
 * playing instead.
 */
struct KultrColors: Equatable {
    var dark: Bool
    var accent: Color
    var onAccent: Color
    var background: Color
    var elevated: Color
    var ink: Color
    var ink2: Color
    var ink3: Color
    var ink4: Color
    var glass: Color
    var glassStrong: Color
    var edge: Color
    var line: Color
    var danger = Color(argb: 0xFF5F57)
    var warning = Color(argb: 0xFFBD2E)
    var success = Color(argb: 0x45D67A)

    var accentSoft: Color { accent.opacity(0.18) }
    var accentGlow: Color { accent.opacity(0.35) }
    /** The fill of a button inside a page: sand, with an accent label. */
    var sand: Color { dark ? ink.opacity(0.1) : Color(argb: 0xEADFCC) }

    static func make(dark: Bool, accent picked: UInt32) -> KultrColors {
        // A pale colour from the artwork washes out on cream, so in light mode
        // it is darkened just enough to stay readable.
        let argb = dark ? picked : ArtworkColor.readableOnLight(picked)
        let accent = Color(argb: argb)
        let inkBase = Color(argb: dark ? 0xF3EDE2 : 0x1F1A14)
        // Kultr's borders: the ink, at 45 % of full strength.
        let edge = inkBase.opacity(0.45 * (dark ? 0.5 : 0.35))
        // Whichever of white and ink reads better on the accent.
        let onAccent: Color = ArtworkColor.luminance(argb) > 0.2 ? Color(argb: 0x1F1A14) : .white
        if dark {
            return KultrColors(
                dark: true,
                accent: accent,
                onAccent: onAccent,
                background: Color(argb: 0x1C1A17),
                elevated: Color(argb: 0x26231F),
                ink: inkBase,
                ink2: inkBase.opacity(0.7),
                ink3: inkBase.opacity(0.5),
                ink4: inkBase.opacity(0.26),
                glass: inkBase.opacity(0.07),
                glassStrong: inkBase.opacity(0.12),
                edge: edge,
                line: inkBase.opacity(0.1)
            )
        }
        let paper = Color(argb: 0xFFFCF6)
        return KultrColors(
            dark: false,
            accent: accent,
            onAccent: onAccent,
            background: Color(argb: 0xF6F0E5),
            elevated: paper,
            ink: inkBase,
            ink2: Color(argb: 0x5A5046),
            ink3: Color(argb: 0x6E6255),
            ink4: Color(argb: 0xA89C8D),
            glass: paper.opacity(0.8),
            glassStrong: paper,
            edge: edge,
            line: inkBase.opacity(0.12)
        )
    }
}

struct KultrRadii: Equatable {
    var xs: CGFloat = 8
    var sm: CGFloat = 12
    var md: CGFloat = 18
    var lg: CGFloat = 26
    var xl: CGFloat = 34
}

struct KultrTheme: Equatable {
    var colors: KultrColors
    var radii = KultrRadii()
    var settings: Settings

    static let fallback = KultrTheme(colors: .make(dark: true, accent: defaultAccent), settings: Settings())
}

private struct KultrThemeKey: EnvironmentKey {
    static let defaultValue = KultrTheme.fallback
}

extension EnvironmentValues {
    var kultr: KultrTheme {
        get { self[KultrThemeKey.self] }
        set { self[KultrThemeKey.self] = newValue }
    }
}

/**
 * The type scale of the K apps, on iOS's own text styles, so every size
 * follows Larger Text in the iPhone's settings.
 */
enum KFont {
    static let headlineLarge = Font.largeTitle.bold()
    static let headlineMedium = Font.title.bold()
    static let headlineSmall = Font.title2.bold()
    static let titleLarge = Font.title2.bold()
    static let titleMedium = Font.headline
    static let titleSmall = Font.subheadline.weight(.medium)
    static let bodyLarge = Font.body
    static let bodyMedium = Font.subheadline
    static let bodySmall = Font.footnote
    static let labelLarge = Font.subheadline.weight(.semibold)
    static let labelMedium = Font.footnote.weight(.medium)
    static let labelSmall = Font.caption.weight(.medium)
    /** A small label above a heading. */
    static let eyebrow = Font.subheadline.weight(.semibold)
}

extension View {
    /** The shared object graph, for any screen that needs it. */
    var graph: AppGraph { AppGraph.shared }
}
