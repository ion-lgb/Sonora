import AppKit
import SwiftUI

public struct VisualEffectView: NSViewRepresentable {
    public var material: NSVisualEffectView.Material
    public var blendingMode: NSVisualEffectView.BlendingMode
    public var state: NSVisualEffectView.State

    public init(
        material: NSVisualEffectView.Material = .sidebar,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        state: NSVisualEffectView.State = .followsWindowActiveState
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

// MARK: - Native macOS 26+ Liquid Glass Helpers (with graceful macOS 15 material fallback)

public extension View {
    @ViewBuilder
    func sonoraGlassCapsule(tint: Color? = nil, interactive: Bool = false, clear: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            let style: Glass = clear ? .clear : .regular
            let tinted: Glass = tint.map { style.tint($0) } ?? style
            let finalGlass = interactive ? tinted.interactive() : tinted
            self.glassEffect(finalGlass, in: .capsule)
        } else {
            self
                .background(
                    Capsule()
                        .fill(clear ? AnyShapeStyle(Color.white.opacity(0.08)) : AnyShapeStyle(.ultraThinMaterial))
                        .overlay(
                            Capsule()
                                .fill(tint?.opacity(0.22) ?? Color.clear)
                        )
                )
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(0.30), lineWidth: 0.75)
                )
                .shadow(color: .black.opacity(0.16), radius: 18, y: 8)
        }
    }

    @ViewBuilder
    func sonoraGlassCard(cornerRadius: CGFloat = 20, tint: Color? = nil, interactive: Bool = false, clear: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            let style: Glass = clear ? .clear : .regular
            let tinted: Glass = tint.map { style.tint($0) } ?? style
            let finalGlass = interactive ? tinted.interactive() : tinted
            self.glassEffect(finalGlass, in: shape)
        } else {
            self
                .background(shape.fill(.ultraThinMaterial))
                .overlay(shape.strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75))
                .shadow(color: .black.opacity(0.18), radius: 22, y: 10)
        }
    }

    @ViewBuilder
    func sonoraGlassCircle(tint: Color? = nil, interactive: Bool = true, clear: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            let style: Glass = clear ? .clear : .regular
            let tinted: Glass = tint.map { style.tint($0) } ?? style
            let finalGlass = interactive ? tinted.interactive() : tinted
            self.glassEffect(finalGlass, in: .circle)
        } else {
            self
                .background(Circle().fill(clear ? AnyShapeStyle(Color.white.opacity(0.10)) : AnyShapeStyle(.ultraThinMaterial)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.6))
        }
    }
}

public struct SonoraGlassContainer<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    public init(spacing: CGFloat = 12, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    public var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}
