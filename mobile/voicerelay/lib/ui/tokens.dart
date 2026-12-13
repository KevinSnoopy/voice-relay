import 'dart:ui';

/// Single source: shared/design-tokens.json (checked by tools/tokens/verify_tokens.py).
/// Keep values in sync with the JSON and with mac VRDesign tokens.
class VRTokens {
  const VRTokens._();

  // Colors
  static const Color brandPrimary = Color(0xFF4338CA);
  static const Color brandPrimaryLight = Color(0xFF6366F1);
  static const Color background = Color(0xFFFBFAF7);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color ink = Color(0xFF1C1917);
  static const Color muted = Color(0xFF57534E);
  static const Color border = Color(0xFFE8E4DC);
  static const Color accentSoft = Color(0xFFEEF0FF);

  // Dark theme (warm paper inverted), follows system brightness (v1.1).
  static const Color darkBackground = Color(0xFF1C1917);
  static const Color darkSurface = Color(0xFF292524);
  static const Color darkInk = Color(0xFFFBFAF7);
  static const Color darkMuted = Color(0xFFA8A29E);
  static const Color darkBorder = Color(0xFF44403C);
  static const Color success = Color(0xFF10B981);
  static const Color recording = Color(0xFFF43F5E);
  static const Color warning = Color(0xFFF59E0B);

  // Screen sharing dark overlay
  static const Color screenPanel = Color(0xFF0B1220);
  static const Color screenSurface = Color(0xFF111827);
  static const Color screenBorder = Color(0xFF1F2937);
  static const Color screenRail = Color(0xFF374151);
  static const Color screenTextMuted = Color(0xFF9CA3AF);
  static const Color screenTextSubtle = Color(0xFF7C8698);
  static const Color screenTextBright = Color(0xFFD1D5DB);
  static const Color screenAccent = Color(0xFF1F6FEB);
  static const Color danger = Color(0xFFF87171);
  static const Color amber = Color(0xFFFBBF24);
  static const Color emerald = Color(0xFF34D399);

  // Semantic shades used on light cards
  static const Color recordDeep = Color(0xFFE11D48);
  static const Color recordLight = Color(0xFFFB7185);
  static const Color warningText = Color(0xFF92400E);
  static const Color warningLabel = Color(0xFFB45309);
  static const Color successText = Color(0xFF047857);

  // Radius
  static const double radiusPanel = 12;
  static const double radiusCard = 14;
  static const double radiusSheet = 16;
  static const double radiusChip = 20;

  // Spacing
  static const double spaceXs = 4;
  static const double spaceSm = 8;
  static const double spaceMd = 12;
  static const double spaceLg = 16;
  static const double spaceXl = 24;

  // Typography
  static const double fontTitle = 20;
  static const double fontSection = 14;
  static const double fontBody = 14;
  static const double fontCaption = 11;
}