# Contributing to Sonora

Thank you for your interest in contributing to **Sonora**!

## License & Contribution Terms

By submitting a pull request, issue patch, or other contribution to this repository, you agree that your contributions will be licensed under the project's license: **GNU General Public License v3.0 or later (`GPL-3.0-or-later`)** (see [LICENSE](./LICENSE)).

Please also review our [Code of Conduct](./CODE_OF_CONDUCT.md) and [Security Policy](./SECURITY.md) before participating.

## Strict Compliance Policy

To keep this project clean, legal, and sustainable:
- **Never** submit copyrighted music streaming URLs, reverse-engineered private/paid API keys, DRM circumvention logic, or proprietary third-party source scripts.
- Sample plugins under `Resources/SamplePlugins/` must remain strictly educational/demonstration stubs with no real copyrighted streaming endpoints.
- Never commit personal tokens, local SQLite databases, `.profraw` artifacts, or user-specific Xcode state (`xcuserdata/`).

## Development Setup

### Prerequisites
- macOS 15.0+ (macOS 26.0+ recommended for native Liquid Glass rendering)
- Xcode (Swift 6 toolchain)
- Homebrew dependencies:
  ```bash
  brew install ffmpeg pkg-config
  ```

### Running Tests
All changes should pass the full Swift Testing suite (6 suites) and an Xcode Debug build before opening a PR:

```bash
swift test --enable-swift-testing --disable-xctest \
  -Xswiftc -external-plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing#/Library/Developer/CommandLineTools/usr/bin/swift-plugin-server \
  -Xswiftc -external-plugin-path -Xswiftc /Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins#/Library/Developer/CommandLineTools/usr/bin/swift-plugin-server
```

```bash
xcodebuild -project Sonora.xcodeproj -scheme Sonora -configuration Debug build
```

If you add or remove `.swift` / `.c` / `.h` source files, re-run the Xcode project generator so `Sonora.xcodeproj` stays in sync with `Package.swift`:

```bash
python3 Scripts/generate_xcodeproj.py
```

## Coding Guidelines

- **Swift 6 Strict Concurrency**: Keep all `@MainActor` UI code isolated cleanly; never capture `@MainActor`-isolated closures inside non-`@Sendable` ObjC/C/CoreAudio/MediaRemote callbacks (extract `nonisolated static` factories instead).
- **Audio Real-Time Safety**: Never allocate, lock non-RT mutexes, or call blocking I/O on the CoreAudio render callback thread in `AudioEngine`.
- **Clean Architecture**: Keep module boundaries intact (`SonoraCore` -> `SonoraAudioBridge` / `SonoraAudio` / `SonoraData` / `SonoraLibrary` / `SonoraLyrics` / `SonoraPlugins` -> `SonoraApp`).
