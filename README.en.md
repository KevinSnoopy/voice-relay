# VoiceRelay · 语音遥控

[简体中文](README.md) · [Install guide](docs/INSTALL.md) · [Contributing](CONTRIBUTING.md)

**Hold your phone, speak, and the text appears in the Mac input field you are already using.** No window switching, no third-party IME, and audio never leaves your LAN.

VoiceRelay is two apps:

- **macOS menu bar app** (SwiftUI): receives audio, transcribes locally with sherpa-onnx + SenseVoice, optionally post-processes text (punctuation / AI polish / formal / developer / translate), injects text at the caret, and can switch apps/windows. Screen sharing is available as an experimental read-only feature.
- **Mobile app** (Flutter): hold-to-talk, text-mode selector, confirm-before-send, history re-inject, control keys, status; Bonjour discovery, QR pairing, optional BLE fallback, Opus encoding (automatic PCM16 fallback).

## Screenshots

<p align="center">
  <img src="docs/screenshots/01-welcome.png" width="200" alt="Welcome">
  <img src="docs/screenshots/02-permissions.png" width="200" alt="Permissions">
  <img src="docs/screenshots/03-connect.png" width="200" alt="Connect to Mac">
  <img src="docs/screenshots/04-home.png" width="200" alt="Connected home screen">
</p>

> Captured on the Android emulator. System bars and fonts vary slightly by device.

> Early but usable. Protocol, authentication, local ASR and text injection are implemented and covered by automated tests. BLE, screen playback and iOS device builds still need real-hardware validation.

## Download

| Platform | Package | Notes |
|---|---|---|
| macOS 13+ | [VoiceRelay-1.1.0-macos-arm64.dmg](https://github.com/KevinSnoopy/voice-relay/releases/latest) | Apple Silicon native (arm64) |
| macOS 13+ | [VoiceRelay-1.1.0.dmg](https://github.com/KevinSnoopy/voice-relay/releases/latest) | Intel (x86_64); also runs on Apple Silicon via Rosetta |
| Android 10+ | [VoiceRelay-1.1.0.apk](https://github.com/KevinSnoopy/voice-relay/releases/latest) | Universal APK, debug-signed, sideload |
| iOS 15+ | Build from source | Requires Xcode and a signing team |

The DMG is **not notarized** by Apple, so the first launch needs right-click → Open, or “Open Anyway” in System Settings → Privacy & Security.

## How it works

1. Install the Mac app, grant Accessibility, download the speech model once (~155 MB, from Settings or the welcome wizard).
2. Install the Android APK, join the same Wi-Fi, scan the QR code shown on the Mac (or enter `IP:8787` + the 6-digit code).
3. Hold the button on the phone and speak; release, and the text appears at the Mac caret.

Pairing uses a one-time code and HKDF-derived long-term keys: the phone stores its key in Keychain/Keystore, the Mac in the macOS Keychain, and the pairing code rotates after the first successful pairing. Audio frames are authenticated with application-level HMAC; no Bluetooth pairing is required.

## Build

```bash
# macOS
cd mac
./scripts/fetch-deps.sh
swift test
VERSION=1.1.0 ./scripts/package-dmg.sh

# Android
./mobile/scripts/build-apk.sh

# iOS
cd mobile/voicerelay && flutter pub get && open ios/Runner.xcworkspace
```

Requirements: macOS 13+, Xcode 15+, Swift 5.9; Flutter 3.38.x, Android SDK, JDK 17 for the mobile app.

## Status & limitations

- macOS ships as two separate packages, `arm64` (Apple Silicon native) and `x86_64` (Intel), not as a universal binary. The arm64 package links LiveKit's WebRTC build because Google publishes no macOS arm64 WebRTC binary.
- Not notarized, not on any app store.
- LAN-only; no relay, no accounts, no multi-device sync.
- BLE fallback, screen viewing and iOS builds are implemented but not hardware-verified.
- Secure Input fields are refused by design.
- Text injection verifies the frontmost app and reads back the inserted text; the clipboard paste fallback (opt-in) never overwrites content you copy while it is running.
- Voice command mode handles a fixed Chinese grammar (switch/open an app, next/previous app or window, undo, return, delete N characters, select all); unmatched speech is reported, not injected.
- Cross-device clipboard moves text both ways between the phone and the Mac over the authenticated LAN channel.
- AI text modes need an OpenAI-compatible endpoint configured on the Mac; without one they fall back to the raw transcript.
- Screen sharing adds pause/resume, automatic pause on Secure Input, an app blacklist, a timeout, stop-on-lock, background recovery, and an opt-in touchpad (mouse control is off by default and limited to authenticated live sessions).

## Contributing

Issues, docs fixes, translations, hardware reports and code are all welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md), or pick a [`good first issue`](https://github.com/KevinSnoopy/voice-relay/labels/good%20first%20issue).

Especially wanted: **iOS device testing**, **BLE testing on more Android vendors**, **Windows/Linux ports**, and **universal (`arm64` + `x86_64`) packaging**.

Security reports: see [SECURITY.md](SECURITY.md). This project follows the [Contributor Covenant 2.1](CODE_OF_CONDUCT.md).

## License

MIT for the code. Third-party libraries and model weights keep their own licenses — see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Model weights are **not** bundled; the app downloads them from the official sherpa-onnx release on first run.
