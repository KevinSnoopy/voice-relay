#!/usr/bin/env python3
"""Fail when shared/design-tokens.json drifts from the Dart or Swift tokens."""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
TOKENS = json.loads((ROOT / "shared/design-tokens.json").read_text())
DARTS = (ROOT / "mobile/voicerelay/lib/ui/tokens.dart").read_text()
SWIFT = (ROOT / "mac/Sources/VoiceRelayApp/DesignTokens.swift").read_text()

errors: list[str] = []


def norm(hex_value: str) -> str:
    value = hex_value.lstrip("#").upper()
    if len(value) == 8 and value.startswith("FF"):
        value = value[2:]
    return value


colors = TOKENS["color"]
for key in [
    "accentSoft",
    "darkBackground",
    "darkSurface",
    "darkInk",
    "darkMuted",
    "darkBorder",
    "brandPrimary",
    "brandPrimaryLight",
    "background",
    "surface",
    "ink",
    "muted",
    "border",
    "success",
    "recording",
    "warning",
    "screenPanel",
    "screenSurface",
    "screenBorder",
    "screenRail",
    "screenTextMuted",
    "screenTextSubtle",
    "screenTextBright",
    "screenAccent",
    "screenScrim",
    "screenScrimActive",
    "screenHairline",
    "danger",
    "amber",
    "emerald",
    "emeraldDeep",
    "recordDeep",
    "recordLight",
    "warningText",
    "warningLabel",
    "successText",
]:
    match = re.search(rf"{key}\s*=\s*Color\(0x([0-9A-Fa-f]{{8}})\)", DARTS)
    if not match:
        errors.append(f"dart missing color {key}")
        continue
    if norm(match.group(1)) != norm(colors[key]):
        errors.append(f"dart {key}={norm(match.group(1))} != json {norm(colors[key])}")

swift_colors = {
    "macAccent": "accent",
    "success": "success",
    "recording": "recording",
    "warning": "warning",
    "background": "paper",
    "ink": "brandInk",
    "muted": "brandMuted",
    "border": "brandBorder",
    "brandPrimary": "brandPrimary",
    "accentSoft": "accentSoft",
}
for json_key, swift_key in swift_colors.items():
    match = re.search(
        rf"static let {swift_key} = Color\(red: (0x[0-9A-Fa-f]+) / 255\.0, "
        r"green: (0x[0-9A-Fa-f]+) / 255\.0, blue: (0x[0-9A-Fa-f]+) / 255\.0\)",
        SWIFT,
    )
    if not match:
        errors.append(f"swift missing color {swift_key}")
        continue
    value = "".join(f"{int(part, 16):02X}" for part in match.groups())
    if value != norm(colors[json_key]):
        errors.append(f"swift {swift_key}={value} != json {norm(colors[json_key])}")

for key in ["panel", "card", "sheet"]:
    expected = TOKENS["radius"][key]
    dart_match = re.search(rf"radius{key.capitalize()}\s*=\s*([0-9.]+)", DARTS)
    swift_match = re.search(rf"radius{key.capitalize()}:\s*CGFloat\s*=\s*([0-9.]+)", SWIFT)
    if not dart_match or float(dart_match.group(1)) != expected:
        errors.append(f"dart radius{key.capitalize()} mismatch")
    if not swift_match or float(swift_match.group(1)) != expected:
        errors.append(f"swift radius{key.capitalize()} mismatch")

for json_key, dart_key, swift_key in [("sm", "spaceSm", "spaceSM"), ("md", "spaceMd", "spaceMD"), ("lg", "spaceLg", "spaceLG")]:
    expected = TOKENS["spacing"][json_key]
    dart_match = re.search(rf"{dart_key}\s*=\s*([0-9.]+)", DARTS)
    swift_match = re.search(rf"{swift_key}:\s*CGFloat\s*=\s*([0-9.]+)", SWIFT)
    if not dart_match or float(dart_match.group(1)) != expected:
        errors.append(f"dart {dart_key} mismatch")
    if not swift_match or float(swift_match.group(1)) != expected:
        errors.append(f"swift {swift_key} mismatch")

for json_key, dart_key in [
    ("title", "fontTitle"),
    ("section", "fontSection"),
    ("body", "fontBody"),
    ("caption", "fontCaption"),
]:
    expected = TOKENS["typography"][json_key]
    swift_key = dart_key
    dart_match = re.search(rf"{dart_key}\s*=\s*([0-9.]+)", DARTS)
    swift_match = re.search(rf"{swift_key}:\s*CGFloat\s*=\s*([0-9.]+)", SWIFT)
    if not dart_match or float(dart_match.group(1)) != expected:
        errors.append(f"dart {dart_key} mismatch")
    if not swift_match or float(swift_match.group(1)) != expected:
        errors.append(f"swift {swift_key} mismatch")

for json_key, dart_key in [("fast", "motionFast"), ("base", "motionBase"), ("slow", "motionSlow")]:
    expected = TOKENS["motion"][json_key]
    dart_match = re.search(rf"{dart_key}\s*=\s*Duration\(milliseconds:\s*([0-9]+)\)", DARTS)
    if not dart_match or int(dart_match.group(1)) != expected:
        errors.append(f"dart {dart_key} mismatch")

if errors:
    print("design token drift:")
    for error in errors:
        print(" -", error)
    sys.exit(1)
print("design tokens in sync: json <-> dart <-> swift")