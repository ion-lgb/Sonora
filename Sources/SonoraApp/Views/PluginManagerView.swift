import SonoraCore
import SwiftUI
import UniformTypeIdentifiers

struct PluginManagerView: View {
    @Bindable var appState: AppState
    @State private var isDropTargeted = false
    @State private var inspectedPluginId: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("音乐源插件中心")
                            .font(.system(size: 28, weight: .bold))
                        Text("通过 macOS 原生 JavaScriptCore 沙箱兼容 LX Music 自定义源脚本及开放目录源插件")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 10) {
                        Button {
                            Task { await appState.loadBundledSamplePlugins() }
                        } label: {
                            Label("载入示例模板", systemImage: "sparkles")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            appState.promptAndInstallPlugin()
                        } label: {
                            Label("导入插件 (.js)", systemImage: "plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(appState.themeManager.accentColor)
                    }
                }
                .padding(.top, 4)

                if let banner = appState.pluginErrorBanner {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(banner)
                            .font(.subheadline)
                        Spacer()
                        Button("关闭") { appState.pluginErrorBanner = nil }
                            .font(.caption)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
                }

                // Online Default Quality Policy Card
                VStack(alignment: .leading, spacing: 12) {
                    Text("第三方源默认音质与降级策略")
                        .font(.headline)

                    HStack(spacing: 24) {
                        HStack(spacing: 8) {
                            Text("优先请求音质")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Picker(
                                "优先音质",
                                selection: Binding(
                                    get: { appState.qualityPreference.preferredQuality },
                                    set: { newQ in
                                        var pref = appState.qualityPreference
                                        pref.preferredQuality = newQ
                                        appState.updateQualityPreference(pref)
                                    }
                                )
                            ) {
                                ForEach(AudioQuality.selectableOnlineTiers, id: \.self) { q in
                                    Text(q.displayName).tag(q)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 190)
                        }

                        Toggle(
                            "首选音质不可用时自动降级",
                            isOn: Binding(
                                get: { appState.qualityPreference.allowAutomaticFallback },
                                set: { allow in
                                    var pref = appState.qualityPreference
                                    pref.allowAutomaticFallback = allow
                                    appState.updateQualityPreference(pref)
                                }
                            )
                        )
                        .toggleStyle(.switch)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(appState.themeManager.cardBackground))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(appState.themeManager.subtleStroke, lineWidth: 0.7))

                // Drag & Drop Zone
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.doc")
                        .font(.title2)
                        .foregroundStyle(isDropTargeted ? appState.themeManager.accentColor : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("拖拽 .js 音源脚本到此处快速导入")
                            .font(.subheadline.weight(.medium))
                        Text("自动识别 LX Custom Source (globalThis.lx) 与 Sonora Catalog Plugin (globalThis.sonoraPlugin)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                        )
                        .foregroundStyle(isDropTargeted ? appState.themeManager.accentColor : Color.secondary.opacity(0.35))
                )
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    handleDroppedFiles(providers)
                }

                // Installed Plugins List
                if appState.installedPlugins.isEmpty {
                    Text("尚未安装任何音乐源插件。可点击右上角“导入插件 (.js)”导入自备源脚本，或点击“载入示例模板”体验架构。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 32)
                } else {
                    VStack(spacing: 12) {
                        ForEach(appState.installedPlugins) { plugin in
                            pluginCard(plugin)
                        }
                    }
                }
            }
            .padding(24)
        }
        .contentMargins(.bottom, 96, for: .scrollContent)
    }

    @ViewBuilder
    private func pluginCard(_ plugin: InstalledPluginRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(plugin.metadata.name)
                            .font(.headline)

                        Text(plugin.kind == .lxCustomSource ? "LX 自定义音源" : "目录源插件")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(appState.themeManager.accentColor.opacity(0.14)))
                            .foregroundStyle(appState.themeManager.accentColor)

                        Text("v\(plugin.metadata.version)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)

                        if plugin.kind == .lxCustomSource && plugin.isPrimaryStreamSource {
                            Text("当前默认播放源")
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.green.opacity(0.18)))
                                .foregroundStyle(.green)
                        }
                    }

                    if !plugin.metadata.description.isEmpty {
                        Text(plugin.metadata.description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if !plugin.metadata.author.isEmpty {
                        Text("作者：\(plugin.metadata.author)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                HStack(spacing: 10) {
                    if plugin.kind == .lxCustomSource && !plugin.isPrimaryStreamSource {
                        Button("设为默认源") {
                            Task { await appState.setPrimaryStreamSource(id: plugin.id) }
                        }
                        .font(.caption)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Toggle(
                        "",
                        isOn: Binding(
                            get: { plugin.isEnabled },
                            set: { enabled in
                                Task { await appState.setPluginEnabled(id: plugin.id, enabled: enabled) }
                            }
                        )
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
                }
            }

            // Supported platforms & qualities declared by this source
            if !plugin.capabilities.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(plugin.capabilities) { cap in
                            HStack(spacing: 6) {
                                Text("\(cap.displayName) (\(cap.sourceKey))")
                                    .font(.caption.weight(.semibold))
                                ForEach(cap.qualities, id: \.self) { q in
                                    Text(q.lxKey)
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.05)))
                        }
                    }
                }
            }

            if let err = plugin.lastError {
                Text("错误：\(err)")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack(spacing: 12) {
                Button("重新加载") {
                    Task { await appState.reloadPlugin(id: plugin.id) }
                }
                .font(.caption)

                Button(inspectedPluginId == plugin.id ? "隐藏运行日志" : "查看运行日志") {
                    if inspectedPluginId == plugin.id {
                        inspectedPluginId = nil
                    } else {
                        inspectedPluginId = plugin.id
                        Task { await appState.refreshPluginLogs(id: plugin.id) }
                    }
                }
                .font(.caption)

                Spacer()

                Button("移除", role: .destructive) {
                    Task { await appState.removePlugin(id: plugin.id) }
                }
                .font(.caption)
                .foregroundStyle(.red)
            }
            .buttonStyle(.plain)

            if inspectedPluginId == plugin.id {
                VStack(alignment: .leading, spacing: 4) {
                    if appState.selectedPluginLogs.isEmpty {
                        Text("暂无日志输出")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(appState.selectedPluginLogs) { log in
                            Text("[\(log.level.rawValue.uppercased())] \(log.message)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(log.level == .error ? .red : (log.level == .warning ? .orange : .secondary))
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.18)))
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(appState.themeManager.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(appState.themeManager.subtleStroke, lineWidth: 0.7))
    }

    private func handleDroppedFiles(_ providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                Self.loadDroppedJSURL(from: provider) { url in
                    Task { @MainActor in
                        await appState.installPlugin(from: url)
                    }
                }
            }
        }
        return handled
    }

    private nonisolated static func loadDroppedJSURL(
        from provider: NSItemProvider,
        completion: @escaping @Sendable (URL) -> Void
    ) {
        _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
            guard let data,
                  let url = URL(dataRepresentation: data, relativeTo: nil),
                  url.pathExtension.lowercased() == "js" else {
                return
            }
            completion(url)
        }
    }
}
