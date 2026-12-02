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

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: vrPrimary,
    brightness: Brightness.light,
  ).copyWith(
    primary: vrPrimary,
    surface: vrSurface,
    onSurface: vrInk,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: vrBg,
    appBarTheme: const AppBarTheme(
      backgroundColor: vrBg,
      foregroundColor: vrInk,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: vrInk),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: vrSurface,
      indicatorColor: vrPrimary.withValues(alpha: 0.12),
      height: 62,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 11, color: vrMuted)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: vrSurface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: vrBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: vrBorder),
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
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: vrInk,
      contentTextStyle: TextStyle(color: Colors.white, fontSize: 13),
    ),
  );
}
