import AppKit
import SonoraCore
import SwiftUI

struct ArtworkThumbView: View {
    let artworkPath: String?
    let artworkURL: String?
    var size: CGFloat = 44
    var cornerRadius: CGFloat = 6

    @State private var loadedImage: NSImage?

    var body: some View {
        Group {
            if let img = loadedImage {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.secondary.opacity(0.22),
                                Color.secondary.opacity(0.10)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        Image(systemName: "music.note")
                            .font(.system(size: max(12, size * 0.36), weight: .medium))
                            .foregroundStyle(.secondary.opacity(0.75))
                    )
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .task(id: "\(artworkPath ?? "")|\(artworkURL ?? "")") {
            loadedImage = await Self.resolveImage(path: artworkPath, urlString: artworkURL)
        }
    }

    private static func resolveImage(path: String?, urlString: String?) async -> NSImage? {
        if let path, let img = NSImage(contentsOfFile: path) {
            return img
        }
        if let urlString, let url = URL(string: urlString) {
            do {
                var req = URLRequest(url: url)
                req.setValue(
                    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
                    forHTTPHeaderField: "User-Agent"
                )
                if let host = url.host?.lowercased() {
                    if host.contains("gtimg.cn") || host.contains("qq.com") {
                        req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
                    } else if host.contains("126.net") || host.contains("163.com") {
                        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
                    } else if host.contains("kuwo.cn") {
                        req.setValue("https://www.kuwo.cn/", forHTTPHeaderField: "Referer")
                    }
                }
                let (data, response) = try await URLSession.shared.data(for: req)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    return nil
                }
                return NSImage(data: data)
            } catch {
                return nil
            }
        }
        return nil
    }
}

struct QualityBadgePill: View {
    let label: String
    let isLossless: Bool
    let isHiRes: Bool
    var accent: Color = ThemeManager.appleMusicRose

    var body: some View {
        HStack(spacing: 3) {
            if isLossless {
                Image(systemName: "waveform")
                    .font(.system(size: 8.5, weight: .bold))
            }
            Text(label)
                .font(.system(size: 10, weight: .semibold))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(isHiRes ? accent.opacity(0.16) : (isLossless ? Color.primary.opacity(0.09) : Color.secondary.opacity(0.12)))
        )
        .foregroundStyle(isHiRes ? accent : .secondary)
    }
}

struct MiniAnimatedEQBars: View {
    let isPlaying: Bool
    let accent: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.14, paused: !isPlaying)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<3, id: \.self) { idx in
                    let phase = sin(t * (4.5 + Double(idx) * 1.9) + Double(idx))
                    let h: CGFloat = isPlaying ? CGFloat(4 + (phase + 1) * 4.5) : 3
                    Capsule()
                        .fill(accent)
                        .frame(width: 2.5, height: h)
                }
            }
            .frame(height: 14, alignment: .bottom)
        }
    }
}
