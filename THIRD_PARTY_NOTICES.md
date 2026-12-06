# Third-Party Open-Source Notices & Attributions

Sonora is licensed under the **GNU General Public License v3.0 or later (`GPL-3.0-or-later`)**.
This document lists the third-party open-source libraries, build tools, system frameworks, and community design/protocol inspirations used by or referenced in Sonora, along with the rationale for selecting `GPL-3.0-or-later`.

---

## 1. License Selection Rationale

Sonora's native audio decoding bridge (`Sources/SonoraAudioBridge` / `Sources/CFFmpeg`) dynamically links against **FFmpeg** (`libavformat`, `libavcodec`, `libswresample`, `libavutil`). On macOS via Homebrew (`brew install ffmpeg`), the standard FFmpeg formula is compiled with `--enable-gpl --enable-version3` and distributed under **`GPL-3.0-or-later`**.

To ensure full legal compliance with GPLv3 when linking against or distributing builds backed by Homebrew FFmpeg (as well as compatibility with LGPLv2.1+ FFmpeg builds, SQLite Public Domain, zlib License, Apache-2.0 Swift tooling, and macOS System Libraries under GPLv3 Section 1), **Sonora is licensed under `GNU General Public License v3.0 or later (GPL-3.0-or-later)`**.

---

## 2. Third-Party Open-Source Libraries & Tools

| Component | Purpose in Sonora | License | Upstream Project |
| :--- | :--- | :--- | :--- |
| **FFmpeg** (`libavformat`, `libavcodec`, `libswresample`, `libavutil`) | Multi-format audiophile decoding (FLAC, ALAC, APE, WavPack, WAV, AIFF, OGG Vorbis, Opus, MP3, AAC, DSD/DSF/DFF), CUE range seeking, embedded tag/artwork probing, and HTTP/HTTPS stream demuxing | **GPL-3.0-or-later** (Homebrew build with `--enable-gpl --enable-version3`; upstream core components are LGPL-2.1-or-later / GPL-2.0-or-later / GPL-3.0-or-later depending on build flags) | https://ffmpeg.org/ |
| **SQLite 3** (`libsqlite3`) | Local library storage, playlists, watched folders, plugin registry, play history, and FTS5 full-text search | **Public Domain** | https://www.sqlite.org/ |
| **zlib** (`libz`) | Compression/decompression support (`deflate` / `inflate` / `gzip`) for the JavaScriptCore plugin bridge (`JSZlibBridge`) | **zlib License** | https://zlib.net/ |
| **pkg-config** | Build-time library and header discovery for FFmpeg (`Sources/CFFmpeg`) | **GPL-2.0-or-later** (build-time tool only) | https://www.freedesktop.org/wiki/Software/pkg-config/ |
| **Swift / Swift Package Manager / Swift Testing** | Language toolchain, build system, and unit test framework | **Apache-2.0 with Runtime Library Exception** | https://www.swift.org/ |

### FFmpeg Trademark & Copyright Notice
FFmpeg is a trademark of Fabrice Bellard, originator of the FFmpeg project.
Copyright © FFmpeg developers. Licensed under the GNU General Public License v3.0 or later (for `--enable-gpl --enable-version3` builds such as Homebrew `ffmpeg`). The full text of the GNU GPL v3.0 is included in [LICENSE](./LICENSE).

---

## 3. macOS System Libraries

Sonora links against standard Apple macOS System Frameworks provided with macOS and Xcode:
- `SwiftUI`, `AppKit`, `Foundation`, `Observation`, `Synchronization`, `UniformTypeIdentifiers`
- `AVFoundation` / CoreAudio (audio output graph, `AVAudioSourceNode`, `AVAudioUnitEQ`)
- `Accelerate` (`vDSP` real-time 32-band FFT spectrum analysis)
- `JavaScriptCore` (sandboxed JS plugin runtime)
- `CryptoKit` & `CommonCrypto` (SHA/MD5/AES cryptographic primitives for the plugin bridge and artwork caching)
- `MediaPlayer` (`MPNowPlayingInfoCenter` and `MPRemoteCommandCenter` system media controls)

These frameworks qualify as **System Libraries** under Section 1 of the GNU General Public License v3.0.

---

## 4. Inspirations & Protocol Acknowledgments

Sonora is a **clean-room native Swift & C11 implementation** written from scratch. No source code was copied from the projects below; we gratefully acknowledge their influence and design inspiration:

1. **LX Music Desktop (`lyswhut/lx-music-desktop`)**
   - **URL**: https://github.com/lyswhut/lx-music-desktop
   - **License**: Apache-2.0
   - **Inspiration**: Inspired Sonora's decoupled hybrid architecture in which the player core contains **no** copyrighted stream endpoints or DRM bypasses, and instead provides a clean-room `JavaScriptCore` runtime compatible with user-imported LX Music v2 custom source scripts (`globalThis.lx`).
2. **Apple Music for macOS (Liquid Glass / macOS 26+)**
   - **Inspiration**: UI/UX design inspiration for Sonora's native `NavigationSplitView` sidebar, floating bottom Liquid Glass playback capsule, subtle inline scrubber, and full-window fluid ambient lyrics view.

---

## 5. Compliance & Copyright Notice

- Sonora **does not** bundle, distribute, or hardcode any copyrighted music streaming endpoints, paid source keys, or DRM circumvention mechanisms.
- Any third-party online audio stream resolution is executed strictly by user-imported JavaScript plugins at the user's own discretion and responsibility.
- Users must comply with local copyright laws and the terms of service of any external services they choose to connect.
