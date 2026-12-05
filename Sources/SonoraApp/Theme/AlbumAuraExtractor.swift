import AppKit
import CoreImage
import SwiftUI

public struct AlbumAuraPalette: Sendable, Equatable {
    public var primary: Color
    public var secondary: Color
    public var tertiary: Color
    public var accent: Color

    public static let defaultAppleMusic = AlbumAuraPalette(
        primary: Color(red: 0.98, green: 0.14, blue: 0.23),
        secondary: Color(red: 0.56, green: 0.12, blue: 0.36),
        tertiary: Color(red: 0.14, green: 0.12, blue: 0.24),
        accent: Color(red: 0.98, green: 0.14, blue: 0.23)
    )
}

public enum AlbumAuraExtractor {
    /// Samples quadrant colors + vibrant accent from album artwork using CoreImage.
    public static func extractPalette(from image: NSImage?) -> AlbumAuraPalette {
        guard let image,
              let tiffData = image.tiffRepresentation,
              let ciImage = CIImage(data: tiffData) else {
            return .defaultAppleMusic
        }

        let extent = ciImage.extent
        guard extent.width > 4, extent.height > 4 else {
            return .defaultAppleMusic
        }

        let ctx = CIContext(options: [.useSoftwareRenderer: false])

        func averageColor(in rect: CGRect) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
            let inputExtent = CIVector(cgRect: rect)
            guard let filter = CIFilter(name: "CIAreaAverage", parameters: [
                kCIInputImageKey: ciImage,
                kCIInputExtentKey: inputExtent
            ]),
            let outImg = filter.outputImage else {
                return nil
            }
            var bitmap = [UInt8](repeating: 0, count: 4)
            ctx.render(
                outImg,
                toBitmap: &bitmap,
                rowBytes: 4,
                bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                format: .RGBA8,
                colorSpace: CGColorSpaceCreateDeviceRGB()
            )
            return (
                CGFloat(bitmap[0]) / 255.0,
                CGFloat(bitmap[1]) / 255.0,
                CGFloat(bitmap[2]) / 255.0
            )
        }

        let hw = extent.width / 2.0
        let hh = extent.height / 2.0
        let q1 = averageColor(in: CGRect(x: extent.minX, y: extent.minY + hh, width: hw, height: hh))
        let q2 = averageColor(in: CGRect(x: extent.minX + hw, y: extent.minY + hh, width: hw, height: hh))
        let q3 = averageColor(in: CGRect(x: extent.minX, y: extent.minY, width: hw, height: hh))
        let avg = averageColor(in: extent)

        func boostColor(_ rgb: (r: CGFloat, g: CGFloat, b: CGFloat)?, minSat: CGFloat = 0.35, minBri: CGFloat = 0.45) -> Color {
            guard let rgb else { return .pink }
            let nsColor = NSColor(calibratedRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1.0)
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            nsColor.usingColorSpace(.deviceRGB)?.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            let finalS = s < 0.08 ? 0.15 : max(s, minSat)
            let finalB = max(b, minBri)
            return Color(hue: Double(h), saturation: Double(finalS), brightness: Double(finalB))
        }

        let primary = boostColor(q1 ?? avg, minSat: 0.45, minBri: 0.48)
        let secondary = boostColor(q2 ?? avg, minSat: 0.40, minBri: 0.36)
        let tertiary = boostColor(q3 ?? avg, minSat: 0.30, minBri: 0.25)
        let accent = boostColor(avg, minSat: 0.65, minBri: 0.78)

        return AlbumAuraPalette(
            primary: primary,
            secondary: secondary,
            tertiary: tertiary,
            accent: accent
        )
    }
}
