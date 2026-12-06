# Security Policy

## Supported Versions

Sonora is actively developed on the `main` branch. Security fixes are applied to the latest release and `main`:

| Version / Branch | Supported |
| :--- | :--- |
| `main` (latest) | :white_check_mark: Yes |
| Older snapshots / commits | :x: No |

---

## Reporting a Vulnerability

**Please do not report security vulnerabilities through public GitHub issues.**

If you discover a security issue in Sonora (for example: memory safety issues in `SonoraAudioBridge` C11/FFmpeg bindings, JavaScriptCore plugin sandbox escapes, SQL injection in `SonoraData`, or path traversal during CUE/artwork/plugin import), please report it privately using one of the following channels:

1. **GitHub Private Vulnerability Reporting (Preferred)**:
   Open a private security advisory at https://github.com/ion-lgb/Sonora/security/advisories/new
2. **Email**:
   Send an encrypted or plain report to **maxssr6@163.com** with the subject `[Security] Sonora: <brief summary>`.

Please include:
- A clear description of the vulnerability and potential impact
- Steps to reproduce or a minimal proof-of-concept (audio fixture, CUE sheet, or minimal JS snippet)
- Affected macOS version, architecture (`arm64` / `x86_64`), and FFmpeg version (`ffmpeg -version`)

### Response Timeline
- **Acknowledgment**: within **72 hours**
- **Triage & Assessment**: within **7 days**
- **Fix & Coordinated Disclosure**: once a patch is verified, we will publish a fix and credit the reporter (unless anonymity is requested).

---

## Security Model & User Plugin Trust Notice

Sonora executes user-imported JavaScript source plugins inside an isolated `JavaScriptCore` (`JSContext`) runtime:

- **What plugins CAN access**: The explicitly bridged APIs (`globalThis.lx` / `globalThis.sonoraPlugin`), including outbound HTTP(S) requests via `lx.request`, buffer/crypto/zlib helpers, and timers.
- **What plugins CANNOT access**: Direct local filesystem read/write APIs, shell/process execution, or macOS Keychain credentials.
- **User Responsibility**: Only import `.js` music source plugins from authors you trust. Malicious third-party scripts could still send track queries or metadata to remote servers via `lx.request`, or return untrusted remote audio URLs.
- **FFmpeg Upstream Advisories**: Because Sonora dynamically links against your system/Homebrew **FFmpeg** libraries, keep FFmpeg up to date (`brew upgrade ffmpeg`) to receive upstream multimedia parser and codec security patches.
