import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voicerelay/ui/theme.dart';
import 'package:voicerelay/ui/tokens.dart';

void main() {
  test('light and dark themes carry distinct warm-paper backgrounds', () {
    final light = buildTheme(brightness: Brightness.light);
    final dark = buildTheme(brightness: Brightness.dark);

    expect(light.colorScheme.brightness, Brightness.light);
    expect(dark.colorScheme.brightness, Brightness.dark);
    expect(light.scaffoldBackgroundColor, VRTokens.background);
    expect(dark.scaffoldBackgroundColor, VRTokens.darkBackground);
    expect(light.scaffoldBackgroundColor, isNot(dark.scaffoldBackgroundColor));

    // Headings use serif in both themes.
    expect(light.appBarTheme.titleTextStyle?.fontFamily, 'Songti SC');
    expect(dark.appBarTheme.titleTextStyle?.fontFamily, 'Songti SC');
  });

  test('semantic colors invert between light and dark themes', () {
    final light = buildTheme(brightness: Brightness.light);
    final dark = buildTheme(brightness: Brightness.dark);

    expect(light.colorScheme.onSurface, VRTokens.ink);
    expect(dark.colorScheme.onSurface, VRTokens.darkInk);
    expect(light.dividerColor, isNot(dark.dividerColor));
    expect(light.colorScheme.surface, VRTokens.surface);
    expect(dark.colorScheme.surface, VRTokens.darkSurface);
  });

  testWidgets('vrInkOf reads the onSurface of the active theme', (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(brightness: Brightness.dark),
      home: Scaffold(body: SizedBox(key: key)),
    ));
    expect(vrInkOf(key.currentContext!), VRTokens.darkInk);
    expect(vrBorderOf(key.currentContext!), isNotNull);
  });
}
