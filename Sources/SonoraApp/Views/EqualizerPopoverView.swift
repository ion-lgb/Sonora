import SonoraAudio
import SwiftUI

struct EqualizerPopoverView: View {
    @Bindable var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("10 段参数均衡器")
                    .font(.headline)
                Spacer()
                Toggle(
                    "启用",
                    isOn: Binding(
                        get: { appState.equalizerState.isEnabled },
                        set: { enabled in
                            var eq = appState.equalizerState
                            eq.isEnabled = enabled
                            appState.updateEqualizer(eq)
                        }
                    )
                )
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            // Live 32-band Accelerate FFT Spectrum
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<appState.spectrumBands.count, id: \.self) { idx in
                    let val = CGFloat(appState.spectrumBands[idx])
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(
                            LinearGradient(
                                colors: [appState.themeManager.accentColor, appState.themeManager.accentColor.opacity(0.45)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(height: max(3, val * 44))
                }
            }
            .frame(height: 46, alignment: .bottom)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))

            // Preset selector + Reset
            HStack {
                Picker(
                    "预设",
                    selection: Binding(
                        get: { appState.equalizerState.preset },
                        set: { preset in
                            var eq = appState.equalizerState
                            eq.applyPreset(preset)
                            eq.isEnabled = true
                            appState.updateEqualizer(eq)
                        }
                    )
                ) {
                    ForEach(EqualizerPreset.allCases) { preset in
                        Text(preset.rawValue).tag(preset)
                    }
                }
                .labelsHidden()
                .frame(width: 210)

                Spacer()

                Button("归零") {
                    var eq = appState.equalizerState
                    eq.applyPreset(.flat)
                    eq.preampDb = 0
                    appState.updateEqualizer(eq)
                }
                .font(.caption)
            }

            // Preamp slider
            HStack(spacing: 10) {
                Text("前级增益")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 56, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { Double(appState.equalizerState.preampDb) },
                        set: { val in
                            var eq = appState.equalizerState
                            eq.preampDb = Float(val)
                            appState.updateEqualizer(eq)
                        }
                    ),
                    in: -12...12
                )
                .tint(appState.themeManager.accentColor)
                Text(String(format: "%+.1f dB", appState.equalizerState.preampDb))
                    .font(.caption.monospacedDigit())
                    .frame(width: 54, alignment: .trailing)
            }

            // 10 Band Vertical Sliders (implemented cleanly via rotated sliders)
            HStack(spacing: 8) {
                ForEach(0..<10, id: \.self) { bandIdx in
                    VStack(spacing: 6) {
                        Text(String(format: "%+.0f", appState.equalizerState.bandGains[bandIdx]))
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundStyle(.secondary)

                        Slider(
                            value: Binding(
                                get: { Double(appState.equalizerState.bandGains[bandIdx]) },
                                set: { val in
                                    var eq = appState.equalizerState
                                    eq.setGain(Float(val), at: bandIdx)
                                    eq.isEnabled = true
                                    appState.updateEqualizer(eq)
                                }
                            ),
                            in: -12...12
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: 112, height: 22)
                        .frame(width: 28, height: 112)
                        .tint(appState.themeManager.accentColor)

                        Text(EqualizerState.bandLabels[bandIdx])
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(16)
        .frame(width: 410)
    }
}
