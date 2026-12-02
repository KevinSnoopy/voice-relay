import SwiftUI

/// Single source: shared/design-tokens.json (checked by tools/tokens/verify_tokens.py).
/// Keep values in sync with the JSON and with the Flutter VRTokens.
enum VRDesign {
    // Colors
    static let accent = Color(red: 0x0A / 255.0, green: 0x6B / 255.0, blue: 0xFF / 255.0)
    static let success = Color(red: 0x10 / 255.0, green: 0xB9 / 255.0, blue: 0x81 / 255.0)
    static let recording = Color(red: 0xF4 / 255.0, green: 0x3F / 255.0, blue: 0x5E / 255.0)
    static let warning = Color(red: 0xF5 / 255.0, green: 0x9E / 255.0, blue: 0x0B / 255.0)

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
}