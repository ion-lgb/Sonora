# Sonora

[![Platform](https://img.shields.io/badge/platform-macOS%2015%2B%20%7C%20macOS%2026%2B%20Liquid%20Glass-black.svg)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138.svg)](https://www.swift.org/)
[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](./LICENSE)

**Sonora** 是一款使用 **Swift 6 + SwiftUI + C11 (FFmpeg / CoreAudio)** 打造的 macOS 原生无损混合音乐播放器，融合了 **Apple Music macOS Liquid Glass（液态玻璃）** 的原生视觉美学、发烧级本地无损与 CUE 分轨解码能力，以及兼容 **LX Music v2 自定义音源脚本** 的开放式 JavaScriptCore 插件沙盒。

---

## 核心特性

### 1. 发烧级原生音频引擎 (`SonoraAudioBridge` + `SonoraAudio`)
- **全格式无损与高解析解码**：基于 **FFmpeg (`libavformat` / `libavcodec` / `libswresample` / `libavutil`)** 与 **CoreAudio (`AVAudioEngine` + `AVAudioSourceNode`)**，原生支持 `FLAC`、`ALAC`、`APE`、`WavPack`、`WAV`、`AIFF`、`OGG Vorbis`、`Opus`、`MP3`、`AAC` 及 `DSD (DSF/DFF)`。
- **无锁环形缓冲与无缝播放 (Gapless)**：C11 原子 SPSC 环形缓冲区隔离解码与实时渲染线程；支持连续曲目预加载与零停顿切换。
- **CUE 整轨自动拆分**：自动识别 `UTF-8` / `GB18030` / `Shift-JIS` 编码及 `.wav` → `.flac` 映射，精准按 `rangeStart` / `rangeEnd` 解码与相对寻址。
- **10 段参数均衡器 & 实时 32 段频谱**：内建 `AVAudioUnitEQ` 10 段均衡器与多组预设，配合 `Accelerate (vDSP)` 实时 FFT 频谱分析。
- **同位置无缝切换音质**：切换在线曲目音质档位（`128k` / `320k` / `FLAC` / `FLAC 24bit` / `Hi-Res` / `Atmos` / `Master`）时自动保留当前播放进度，并在目标档位不可用或返回无效空链接时支持自动降级。

### 2. 混合音源与插件沙盒 (`SonoraPlugins`)
- **兼容 LX Music v2 自定义音源协议**：基于 macOS 原生 `JavaScriptCore` 实现隔离沙盒，完整桥接 `globalThis.lx` (`on` / `send` / `request` / `utils.buffer` / `utils.crypto` / `utils.zlib`)，支持拖拽或一键导入用户自己的 `.js` 音源脚本。
- **开放目录插件协议 (`SonoraJSCatalogRuntime`)**：支持自定义目录/搜索/歌词脚本扩展。
- **多平台公开曲目元数据与歌词**：启用对应平台音源后自动检索公开曲目元数据与同步歌词，并在原平台缺词时自动跨源匹配时间轴歌词。

### 3. 本地音乐资料库 (`SonoraData` + `SonoraLibrary`)
- **SQLite 3 + FTS5 全文检索**：支持中英文瞬时检索、播放列表、收藏、播放历史与监控文件夹管理。
- **内嵌封面与磁盘去重缓存**：自动提取音频内嵌封面与元数据（采样率 / 位深 / 码率 / 歌词），并通过 SHA-256 去重缓存远程高清封面。

### 4. macOS 原生液态玻璃体验 (`SonoraApp`)
- **macOS 26+ Liquid Glass**：原生 `NavigationSplitView` 悬浮侧边栏、底部悬浮液态玻璃播放胶囊（`Glass.regular`）、悬浮待播清单卡片，以及使用 `Glass.clear` 的全屏流光沉浸歌词界面（在 macOS 15 上自动平滑降级为 `.ultraThinMaterial`）。
- **全方位系统集成**：沉浸式全屏歌词（自动居中、悬停清晰、点击跳播）、可锁定鼠标穿透的桌面悬浮歌词 `NSPanel`、顶部菜单栏滚动歌词与迷你弹窗、以及 `MPNowPlayingInfoCenter` / `MPRemoteCommandCenter` 系统媒体快捷键支持。

---

## 模块架构

```text
Sonora/
├── Package.swift                  # Swift 6 多模块包配置
├── Sonora.xcodeproj/              # 原生 macOS .app Xcode 工程
├── Resources/
│   ├── Info.plist
│   ├── AppIcon.icns
│   └── SamplePlugins/             # 示例插件脚本（仅演示协议，无版权流）
├── Scripts/
│   ├── bundle_app.sh              # 一键构建并打包可运行 Sonora.app
│   └── generate_xcodeproj.py      # 从 Sources/ 同步生成 Sonora.xcodeproj
├── Sources/
│   ├── CFFmpeg/                   # FFmpeg systemLibrary modulemap
│   ├── SonoraAudioBridge/         # C11 FFmpeg 解码器、探测与 SPSC 环形缓冲
│   ├── SonoraCore/                # 领域模型与插件协议定义
│   ├── SonoraData/                # SQLite3 WAL + FTS5 持久化与封面缓存
│   ├── SonoraAudio/               # AVAudioEngine 实时输出、EQ 与 vDSP FFT
│   ├── SonoraLibrary/             # 本地目录扫描、元数据提取与 CUE 解析
│   ├── SonoraLyrics/              # LRC / 逐字 / 翻译歌词解析与协同加载
│   ├── SonoraPlugins/             # JavaScriptCore 沙盒与 LX v2 / 目录插件运行时
│   └── SonoraApp/                 # SwiftUI Liquid Glass 界面与系统桥接
└── Tests/                         # 6 个 Swift Testing 单元测试套件
```

---

## 快速开始

### 环境依赖
- **macOS 15.0+**（推荐 **macOS 26.0+** 以体验完整原生 Liquid Glass 光学效果）
- **Xcode**（含 Swift 6 工具链）
- 通过 Homebrew 安装 **FFmpeg** 与 **pkg-config**：
  ```bash
  brew install ffmpeg pkg-config
  ```

### 方式一：使用 Xcode 运行（推荐）
```bash
open Sonora.xcodeproj
```
选择 `Sonora` Scheme，按 `⌘R` 即可编译并运行。

### 方式二：命令行打包为独立 `.app`
```bash
./Scripts/bundle_app.sh release
open build/Sonora.app
```

### 运行单元测试
```bash
swift test --enable-swift-testing --disable-xctest \
  -Xswiftc -external-plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing#/Library/Developer/CommandLineTools/usr/bin/swift-plugin-server \
  -Xswiftc -external-plugin-path -Xswiftc /Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins#/Library/Developer/CommandLineTools/usr/bin/swift-plugin-server
```

---

## 开源许可与选型说明

本项目采用 **[GNU General Public License v3.0 or later (GPL-3.0-or-later)](./LICENSE)** 开源许可协议。

### 为何选择 `GPL-3.0-or-later`？
Sonora 的底层音频解码模块动态链接了 **FFmpeg**（`libavformat`、`libavcodec`、`libswresample`、`libavutil`）。在 macOS 上通过 Homebrew 安装的标准 `ffmpeg` 默认以 `--enable-gpl --enable-version3` 编译，其分发协议为 **`GPL-3.0-or-later`**。

为了严格遵守上游 GPLv3 传染性与合规要求，同时兼容 LGPLv2.1+ FFmpeg 构建、SQLite（Public Domain）、zlib（zlib License）、Swift 工具链（Apache-2.0 with Runtime Library Exception）以及 GPLv3 第 1 条涵盖的 macOS 系统框架，本项目统一采用 **`GPL-3.0-or-later`**。

完整的第三方工具清单、许可详情与版权归属请参阅 **[THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md)**。

---

## 使用到的第三方开源工具

| 工具 / 库 | 用途 | 开源协议 | 项目主页 |
| :--- | :--- | :--- | :--- |
| **FFmpeg** (`libavformat` / `libavcodec` / `libswresample` / `libavutil`) | 多格式无损/高解析音频解码、CUE 区间寻址、标签/封面探测与网络流解复用 | `GPL-3.0-or-later`（Homebrew 构建） | https://ffmpeg.org/ |
| **SQLite 3** (`libsqlite3`) | 本地曲库持久化、歌单、插件注册表与 FTS5 全文搜索 | `Public Domain` | https://www.sqlite.org/ |
| **zlib** (`libz`) | JS 插件沙盒 `deflate` / `inflate` / `gzip` 压缩桥接 | `zlib License` | https://zlib.net/ |
| **pkg-config** | 构建期 FFmpeg 头文件与动态库定位 | `GPL-2.0-or-later`（仅构建期） | https://www.freedesktop.org/wiki/Software/pkg-config/ |
| **Swift / SwiftPM / Swift Testing** | 编程语言、包管理与单元测试框架 | `Apache-2.0` (with Runtime Library Exception) | https://www.swift.org/ |

---

## 灵感来源与致谢

Sonora 为完全从零编写的原生 Swift / C11 实现（未复制任何外部项目源码），设计思路深受以下优秀项目启发，特此致谢：

- **[LX Music Desktop (`lyswhut/lx-music-desktop`)](https://github.com/lyswhut/lx-music-desktop)**（Apache-2.0）：启发了「播放器内核与用户自定义音源脚本彻底解耦」的插件架构思想，并促使 Sonora 在 JavaScriptCore 沙盒中原生兼容 LX Music v2 自定义音源脚本接口（`globalThis.lx`）。
- **Apple Music for macOS (Liquid Glass)**：启发了 Sonora 的原生 `NavigationSplitView` 悬浮侧边栏、底部液态玻璃悬浮播放胶囊以及全屏流光沉浸歌词的视觉与交互体验。

---

## 合规与免责声明

1. **本项目主体不包含、不提供、亦不内置任何受版权保护的在线音频流解析接口、付费密钥或 DRM 绕过机制。**
2. 所有在线音频播放流均由用户自行导入的第三方自定义脚本在本地沙盒中解析，脚本来源及使用合规性由用户自行评估与承担。
3. 本项目仅供学习交流与个人本地音乐管理使用，请尊重音乐版权并遵守所在地区法律法规。
