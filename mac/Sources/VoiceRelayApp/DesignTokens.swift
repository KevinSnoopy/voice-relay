import SwiftUI

/// Single source: shared/design-tokens.json (checked by tools/tokens/verify_tokens.py).
/// Keep values in sync with the JSON and with the Flutter VRTokens.
enum VRDesign {
    // Interactive controls: keep macOS system semantic colors (verified against json macAccent).
    static let accent = Color(red: 0x0A / 255.0, green: 0x6B / 255.0, blue: 0xFF / 255.0)
    static let success = Color(red: 0x10 / 255.0, green: 0xB9 / 255.0, blue: 0x81 / 255.0)
    static let recording = Color(red: 0xF4 / 255.0, green: 0x3F / 255.0, blue: 0x5E / 255.0)
    static let warning = Color(red: 0xF5 / 255.0, green: 0x9E / 255.0, blue: 0x0B / 255.0)

    // Brand / content layer: warm paper palette + serif titles (v1.1).
    // Applied to popover/settings titles and display cards only; menu bar template
    // images and interactive controls intentionally keep system semantic colors.
    static let paper = Color(red: 0xFB / 255.0, green: 0xFA / 255.0, blue: 0xF7 / 255.0)
    static let brandInk = Color(red: 0x1C / 255.0, green: 0x19 / 255.0, blue: 0x17 / 255.0)
    static let brandMuted = Color(red: 0x57 / 255.0, green: 0x53 / 255.0, blue: 0x4E / 255.0)
    static let brandBorder = Color(red: 0xE8 / 255.0, green: 0xE4 / 255.0, blue: 0xDC / 255.0)
    static let brandPrimary = Color(red: 0x43 / 255.0, green: 0x38 / 255.0, blue: 0xCA / 255.0)
    static let accentSoft = Color(red: 0xEE / 255.0, green: 0xF0 / 255.0, blue: 0xFF / 255.0)
    static let serifTitle = Font.system(size: 20, weight: .semibold, design: .serif)
    static let serifSmall = Font.system(size: 15, weight: .semibold, design: .serif)

    // Radius
    static let radiusPanel: CGFloat = 12
    static let radiusCard: CGFloat = 14
    static let radiusSheet: CGFloat = 16

    // Spacing
    static let spaceXS: CGFloat = 4
    static let spaceSM: CGFloat = 8
    static let spaceMD: CGFloat = 12
    static let spaceLG: CGFloat = 16
    static let spaceXL: CGFloat = 24

    // Typography baseline (verified against json; SwiftUI uses semantic fonts in views)
    static let fontTitle: CGFloat = 20
    static let fontSection: CGFloat = 14
    static let fontBody: CGFloat = 14
    static let fontCaption: CGFloat = 11
}

/// Brand-layer title style: warm ink + serif. Applied to display headings and
/// section titles only; interactive controls keep their system semantic look.
struct VRBrandTitle: ViewModifier {
    var size: CGFloat = 20
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .font(.system(size: size, weight: .semibold, design: .serif))
            // Warm ink on light; warm paper on dark so the serif title stays legible.
            .foregroundStyle(colorScheme == .dark ? VRDesign.paper : VRDesign.brandInk)
    }
}

extension View {
    func vrBrandTitle(size: CGFloat = 20) -> some View {
        modifier(VRBrandTitle(size: size))
    }
}
