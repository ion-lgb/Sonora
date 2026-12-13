import SonoraAudio
import SwiftUI

/// Native Apple Music macOS–inspired 10-band Equalizer with custom vertical faders,
/// Preamp column, dB scale reference, and smooth frequency response curve.
struct EqualizerPopoverView: View {
    @Bindable var appState: AppState

    private let faderHeight: CGFloat = 132

    var body: some View {
        let eq = appState.equalizerState
        let accent = appState.themeManager.accentColor

        VStack(alignment: .leading, spacing: 14) {
            // Header: Title + Preset Picker + Reset + On/Off Switch
            HStack(spacing: 10) {
                Text("均衡器")
                    .font(.system(size: 14, weight: .semibold))

                Picker(
                    "预设",
                    selection: Binding(
                        get: { appState.equalizerState.preset },
                        set: { preset in
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                var updated = appState.equalizerState
                                updated.applyPreset(preset)
                                updated.isEnabled = true
                                appState.updateEqualizer(updated)
                            }
                        }
                    )
                ) {
                    ForEach(EqualizerPreset.allCases) { preset in
                        Text(preset.rawValue).tag(preset)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 146)

                Button("复位") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        var updated = appState.equalizerState
                        updated.applyPreset(.flat)
                        updated.preampDb = 0
                        appState.updateEqualizer(updated)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Toggle(
                    "",
                    isOn: Binding(
                        get: { appState.equalizerState.isEnabled },
                        set: { enabled in
                            withAnimation(.easeInOut(duration: 0.18)) {
                                var updated = appState.equalizerState
                                updated.isEnabled = enabled
                                appState.updateEqualizer(updated)
                            }
                        }
                    )
                )
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
            }

            // Apple Music Classic Bank: [ Preamp ] | [ dB Scale ] [ 10-Band Faders + Smooth EQ Curve ]
            HStack(alignment: .top, spacing: 0) {
                // Preamp Fader
                VStack(spacing: 7) {
                    Text(String(format: "%+.0f", eq.preampDb))
                        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(height: 12)

                    AppleEQVerticalFader(
                        value: Binding(
                            get: { Double(appState.equalizerState.preampDb) },
                            set: { val in
                                var updated = appState.equalizerState
                                updated.preampDb = Float(val)
                                appState.updateEqualizer(updated)
                            }
                        ),
                        isEnabled: eq.isEnabled,
                        accent: accent
                    )
                    .frame(width: 28, height: faderHeight)

                    Text("前置")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .frame(width: 34)

                // Hairline Separator
                Rectangle()
                    .fill(Color.primary.opacity(0.10))
                    .frame(width: 0.6, height: faderHeight)
                    .padding(.top, 19)
                    .padding(.horizontal, 8)

                // +12 / 0 / -12 dB Reference Scale
                VStack {
                    Text("+12")
                    Spacer()
                    Text("0 dB")
                    Spacer()
                    Text("-12")
                }
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 26, height: faderHeight)
                .padding(.top, 19)
                .padding(.trailing, 4)

                // 10 Frequency Bands with Subtle Live EQ Response Curve Behind
                ZStack(alignment: .top) {
                    // Subtle 0 dB center guide + smooth frequency curve aligned to exact fader band
                    eqCurveOverlay(gains: eq.bandGains, isEnabled: eq.isEnabled, accent: accent)
                        .frame(height: faderHeight)
                        .padding(.top, 19)
                        .allowsHitTesting(false)

                    HStack(spacing: 0) {
                        ForEach(0..<10, id: \.self) { bandIdx in
                            VStack(spacing: 7) {
                                Text(String(format: "%+.0f", eq.bandGains[bandIdx]))
                                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(height: 12)

                                AppleEQVerticalFader(
                                    value: Binding(
                                        get: { Double(appState.equalizerState.bandGains[bandIdx]) },
                                        set: { val in
                                            var updated = appState.equalizerState
                                            updated.setGain(Float(val), at: bandIdx)
                                            updated.isEnabled = true
                                            appState.updateEqualizer(updated)
                                        }
                                    ),
                                    isEnabled: eq.isEnabled,
                                    accent: accent
                                )
                                .frame(height: faderHeight)

                                Text(EqualizerState.bandLabels[bandIdx])
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.6)
            )
            .opacity(eq.isEnabled ? 1.0 : 0.65)
        }
        .padding(16)
        .frame(width: 452)
    }

    // MARK: - Smooth EQ Frequency Response Curve

    private func eqCurveOverlay(gains: [Float], isEnabled: Bool, accent: Color) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let usableH = max(1, h - 14) // matches thumb travel inside fader
            let topPad: CGFloat = 7
            let midY = topPad + usableH * 0.5
            let count = max(1, gains.count)
            let colW = w / CGFloat(count)

            let points: [CGPoint] = gains.enumerated().map { idx, gain in
                let x = colW * (CGFloat(idx) + 0.5)
                let norm = CGFloat(min(12, max(-12, gain))) / 12.0
                let y = midY - norm * (usableH * 0.5)
                return CGPoint(x: x, y: y)
            }

            ZStack {
                // 0 dB hairline guide
                Path { path in
                    path.move(to: CGPoint(x: 4, y: midY))
                    path.addLine(to: CGPoint(x: w - 4, y: midY))
                }
                .stroke(Color.primary.opacity(0.10), style: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))

                if points.count >= 2 {
                    let curve = smoothPath(through: points)

                    // Delicate area tint between curve and 0 dB centerline
                    Path { fillPath in
                        fillPath.addPath(curve)
                        fillPath.addLine(to: CGPoint(x: points.last!.x, y: midY))
                        fillPath.addLine(to: CGPoint(x: points.first!.x, y: midY))
                        fillPath.closeSubpath()
                    }
                    .fill((isEnabled ? accent : Color.secondary).opacity(0.10))

                    curve
                        .stroke(
                            (isEnabled ? accent : Color.secondary).opacity(0.42),
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                        )
                }
            }
        }
    }

    private func smoothPath(through pts: [CGPoint]) -> Path {
        var path = Path()
        guard let first = pts.first else { return path }
        path.move(to: first)
        for i in 1..<pts.count {
            let prev = pts[i - 1]
            let curr = pts[i]
            let midX = (prev.x + curr.x) * 0.5
            path.addCurve(
                to: curr,
                control1: CGPoint(x: midX, y: prev.y),
                control2: CGPoint(x: midX, y: curr.y)
            )
        }
        return path
    }
}

/// Tactile custom Apple-style vertical fader (-12...+12 dB, center-origin fill, double-click resets to 0 dB).
private struct AppleEQVerticalFader: View {
    @Binding var value: Double
    let isEnabled: Bool
    let accent: Color

    @State private var isDragging = false

    var body: some View {
        GeometryReader { geo in
            let h = max(20, geo.size.height)
            let thumbSize: CGFloat = isDragging ? 13 : 11
            let travel = max(1, h - 14)
            let topPad: CGFloat = 7
            let midY = topPad + travel * 0.5
            let clamped = min(12.0, max(-12.0, value))
            let normalized = (clamped + 12.0) / 24.0 // 0 at -12, 0.5 at 0, 1 at +12
            let thumbY = topPad + travel * (1.0 - normalized)
            let fillTop = min(midY, thumbY)
            let fillHeight = abs(thumbY - midY)

            ZStack(alignment: .top) {
                // Track
                Capsule()
                    .fill(Color.primary.opacity(0.14))
                    .frame(width: 3.5, height: travel)
                    .offset(y: topPad)

                // Active Fill radiating from 0 dB centerline
                Capsule()
                    .fill(isEnabled ? accent : Color.secondary.opacity(0.45))
                    .frame(width: 3.5, height: max(0, fillHeight))
                    .offset(y: fillTop)

                // Circular Apple Knob
                Circle()
                    .fill(Color.white)
                    .frame(width: thumbSize, height: thumbSize)
                    .overlay(
                        Circle()
                            .strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(isDragging ? 0.28 : 0.18), radius: isDragging ? 4 : 2.5, y: 1)
                    .offset(y: thumbY - thumbSize * 0.5)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        isDragging = true
                        let y = min(topPad + travel, max(topPad, drag.location.y))
                        let norm = 1.0 - (y - topPad) / travel
                        let db = (norm * 24.0) - 12.0
                        // Subtle magnetic snap near 0 dB
                        value = abs(db) < 0.45 ? 0 : (db * 2).rounded() / 2
                    }
                    .onEnded { _ in
                        isDragging = false
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.8)) {
                    value = 0
                }
            }
        }
    }
}
