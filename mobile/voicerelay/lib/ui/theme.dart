import 'package:flutter/material.dart';

import 'tokens.dart';

const Color vrPrimary = VRTokens.brandPrimary;
const Color vrPrimaryLight = VRTokens.brandPrimaryLight;
const Color vrBg = VRTokens.background;
const Color vrSurface = VRTokens.surface;
const Color vrInk = VRTokens.ink;
const Color vrMuted = VRTokens.muted;
const Color vrBorder = VRTokens.border;
const Color vrSuccess = VRTokens.success;
const Color vrRecording = VRTokens.recording;
const Color vrWarning = VRTokens.warning;

/// Warm paper palette, inverted for dark. Theme follows the system brightness
/// (v1.1 decision) — there is no in-app manual switch.
ThemeData buildTheme({Brightness brightness = Brightness.light}) {
  final isDark = brightness == Brightness.dark;
  final bg = isDark ? VRTokens.darkBackground : VRTokens.background;
  final surface = isDark ? VRTokens.darkSurface : VRTokens.surface;
  final ink = isDark ? VRTokens.darkInk : VRTokens.ink;
  final muted = isDark ? VRTokens.darkMuted : VRTokens.muted;
  final border = isDark ? VRTokens.darkBorder : VRTokens.border;

  final scheme = ColorScheme.fromSeed(
    seedColor: vrPrimary,
    brightness: brightness,
  ).copyWith(
    primary: vrPrimary,
    surface: surface,
    onSurface: ink,
  );

  // Serif display for headings; body stays system sans for readability (v1.1).
  const serifTitle = TextStyle(
    fontFamily: 'Songti SC',
    fontSize: 20,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.01,
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    dividerColor: border,
    scaffoldBackgroundColor: bg,
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: ink,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: serifTitle.copyWith(color: ink, fontSize: 20),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      indicatorColor: vrPrimary.withValues(alpha: 0.12),
      height: 62,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStatePropertyAll(TextStyle(fontSize: 11, color: muted)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: vrPrimary, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: vrPrimary,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: vrPrimary,
        minimumSize: const Size(48, 48),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ink,
      contentTextStyle: TextStyle(color: bg, fontSize: 13),
    ),
  );
}

/// Semantic color accessors that follow the active brightness. Use these in
/// shared components instead of the light-only const values above so dark mode
/// (ThemeMode.system, v1.1) renders correctly.
Color vrSurfaceOf(BuildContext context) => Theme.of(context).colorScheme.surface;
Color vrInkOf(BuildContext context) => Theme.of(context).colorScheme.onSurface;
Color vrMutedOf(BuildContext context) =>
    Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.62);
Color vrBorderOf(BuildContext context) => Theme.of(context).dividerColor;
Color vrBgOf(BuildContext context) => Theme.of(context).scaffoldBackgroundColor;
