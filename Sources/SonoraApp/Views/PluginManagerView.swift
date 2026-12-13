import SonoraCore
import SwiftUI
import UniformTypeIdentifiers

struct PluginManagerView: View {
    @Bindable var appState: AppState
    @State private var isDropTargeted = false
    @State private var inspectedLogPluginId: String?
    @State private var expandedDetailsPluginId: String?
    @State private var showRemoteImportSheet = false
    @State private var remoteScriptURLText = ""

    var body: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Clean Header: Title + Single Import Menu
                    HStack(alignment: .center) {
                        Text("音乐源")
                            .font(.system(size: 28, weight: .bold))

                        Spacer()

                        Menu {
                            Button {
                                appState.promptAndInstallPlugin()
                            } label: {
                                Label("导入本地脚本 (.js)...", systemImage: "doc.badge.plus")
                            }

                            Button {
                                remoteScriptURLText = ""
                                showRemoteImportSheet = true
                            } label: {
                                Label("从远程链接导入...", systemImage: "link")
                            }

                            Divider()

                            Button {
                                Task { await appState.loadBundledSamplePlugins() }
                            } label: {
                                Label("载入示例模板", systemImage: "sparkles")
                            }
                        } label: {
                            Label("导入", systemImage: "plus")
                                .font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(appState.themeManager.accentColor))
                                .foregroundStyle(.white)
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                    .padding(.top, 4)

                    // Compact Status Toasts
                    if let success = appState.pluginSuccessBanner {
                        compactBanner(
                            icon: "checkmark.circle.fill",
                            tint: .green,
                            text: success,
                            onDismiss: { appState.pluginSuccessBanner = nil }
                        )
                        .task(id: success) {
                            try? await Task.sleep(for: .seconds(4))
                            if appState.pluginSuccessBanner == success {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    appState.pluginSuccessBanner = nil
                                }
                            }
                        }
                    }

                    if let error = appState.pluginErrorBanner {
                        compactBanner(
                            icon: "exclamationmark.triangle.fill",
                            tint: .orange,
                            text: error,
                            onDismiss: { appState.pluginErrorBanner = nil }
                        )
                    }

                    // Single-row Quality Policy Strip
                    HStack(spacing: 16) {
                        HStack(spacing: 8) {
                            Text("默认音质")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                            Picker(
                                "默认音质",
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
                            .controlSize(.small)
                            .frame(width: 175)
                        }

                        Spacer()

                        Toggle(
                            "不可用时自动降级",
                            isOn: Binding(
                                get: { appState.qualityPreference.allowAutomaticFallback },
                                set: { allow in
                                    var pref = appState.qualityPreference
                                    pref.allowAutomaticFallback = allow
                                    appState.updateQualityPreference(pref)
                                }
                            )
                        )
                        .font(.system(size: 13))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(appState.themeManager.cardBackground)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(appState.themeManager.subtleStroke, lineWidth: 0.6)
                    )

                    // Installed Sources Section
                    if appState.installedPlugins.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "puzzlepiece.extension")
                                .font(.system(size: 32, weight: .light))
                                .foregroundStyle(.secondary.opacity(0.55))
                            Text("暂无已安装的音乐源")
                                .font(.headline)
                            Text("将 .js 脚本拖入窗口，或点击右上角「导入」添加 LX 自定义源。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 56)
                    } else {
                        VStack(spacing: 10) {
                            ForEach(appState.installedPlugins) { plugin in
                                pluginCard(plugin)
                            }
                        }
                    }
                }
                .padding(24)
            }
            .contentMargins(.bottom, 96, for: .scrollContent)

            // Drag & Drop Overlay (only visible while actively dragging a .js file over the page)
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(appState.themeManager.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(appState.themeManager.accentColor.opacity(0.08))
                    )
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.down.doc.fill")
                                .font(.system(size: 28))
                                .foregroundStyle(appState.themeManager.accentColor)
                            Text("松开以导入 .js 音源脚本")
                                .font(.headline)
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 16)
                        .sonoraGlassCard(cornerRadius: 14)
                    }
                    .padding(16)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.16), value: isDropTargeted)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedFiles(providers)
        }
        .sheet(isPresented: $showRemoteImportSheet) {
            VStack(alignment: .leading, spacing: 14) {
                Text("从远程链接导入音源")
                    .font(.headline)
                Text("输入在线 .js 音源脚本直链（支持 LX 自定义源 / Sonora 目录源）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("https://example.com/source.js", text: $remoteScriptURLText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        Task {
                            if await appState.installPlugin(fromRemoteURLString: remoteScriptURLText) {
                                showRemoteImportSheet = false
                            }
                        }
                    }

                HStack {
                    if appState.isImportingRemotePlugin {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在下载并校验...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("取消") {
                        showRemoteImportSheet = false
                    }
                    .keyboardShortcut(.cancelAction)

                    Button("导入") {
                        Task {
                            if await appState.installPlugin(fromRemoteURLString: remoteScriptURLText) {
                                showRemoteImportSheet = false
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(appState.themeManager.accentColor)
                    .disabled(
                        appState.isImportingRemotePlugin
                        || remoteScriptURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 440)
        }
    }

    // MARK: - Components

    private func compactBanner(
        icon: String,
        tint: Color,
        text: String,
        onDismiss: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 12.5))
                .lineLimit(2)
            Spacer()
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.11)))
    }

    @ViewBuilder
    private func pluginCard(_ plugin: InstalledPluginRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Primary Row: Status Dot + Name + Version + Default Tag | Overflow Menu + Toggle
            HStack(alignment: .center, spacing: 10) {
                Circle()
                    .fill(plugin.isEnabled ? Color.green : Color.secondary.opacity(0.35))
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text(plugin.metadata.name)
                            .font(.system(size: 14.5, weight: .semibold))
                            .lineLimit(1)

                        let ver = formattedVersion(plugin.metadata.version)
                        if !ver.isEmpty {
                            Text(ver)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }

                        if plugin.kind == .lxCustomSource && plugin.isPrimaryStreamSource {
                            Text("默认")
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.green.opacity(0.15)))
                                .foregroundStyle(.green)
                        }
                    }

                    Text(pluginSummaryLine(plugin))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 12)

                HStack(spacing: 10) {
                    Menu {
                        if plugin.kind == .lxCustomSource && !plugin.isPrimaryStreamSource {
                            Button {
                                Task { await appState.setPrimaryStreamSource(id: plugin.id) }
                            } label: {
                                Label("设为默认播放源", systemImage: "checkmark.circle")
                            }
                        }

                        Button {
                            Task { await appState.reloadPlugin(id: plugin.id) }
                        } label: {
                            Label("重新加载 / 检查更新", systemImage: "arrow.clockwise")
                        }

                        if !plugin.capabilities.isEmpty {
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    expandedDetailsPluginId = (expandedDetailsPluginId == plugin.id) ? nil : plugin.id
                                }
                            } label: {
                                Label(
                                    expandedDetailsPluginId == plugin.id ? "隐藏音质详情" : "查看音质详情",
                                    systemImage: "waveform"
                                )
                            }
                        }

                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                if inspectedLogPluginId == plugin.id {
                                    inspectedLogPluginId = nil
                                } else {
                                    inspectedLogPluginId = plugin.id
                                    Task { await appState.refreshPluginLogs(id: plugin.id) }
                                }
                            }
                        } label: {
                            Label(
                                inspectedLogPluginId == plugin.id ? "隐藏运行日志" : "查看运行日志",
                                systemImage: "terminal"
                            )
                        }

                        Divider()

                        Button(role: .destructive) {
                            Task { await appState.removePlugin(id: plugin.id) }
                        } label: {
                            Label("移除音源", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.primary.opacity(0.05)))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("更多操作")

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

            // Inline Remote Update Alert (only shown when an update is available)
            if let alert = appState.pluginUpdateAlerts[plugin.id] {
                let isUpdating = appState.updatingPluginIDs.contains(plugin.id)
                let hasRemoteURL = appState.resolvedUpdateURL(for: plugin.id) != nil

                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(appState.themeManager.accentColor)

                    Text(alert.log)
                        .font(.system(size: 12))
                        .foregroundStyle(.primary.opacity(0.88))
                        .lineLimit(2)

                    Spacer(minLength: 8)

                    if hasRemoteURL {
                        Button {
                            Task { await appState.applyRemoteUpdate(for: plugin.id) }
                        } label: {
                            HStack(spacing: 4) {
                                if isUpdating {
                                    ProgressView().controlSize(.mini)
                                }
                                Text(isUpdating ? "更新中..." : "一键更新")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(appState.themeManager.accentColor)
                        .controlSize(.small)
                        .disabled(isUpdating)

                        Button {
                            appState.openPluginUpdateURL(for: plugin.id)
                        } label: {
                            Image(systemName: "safari")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("在浏览器中打开更新链接")
                        .disabled(isUpdating)
                    }

                    Button {
                        Task { await appState.dismissPluginUpdateAlert(for: plugin.id) }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("忽略此次更新")
                    .disabled(isUpdating)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(appState.themeManager.accentColor.opacity(0.07))
                )
            }

            if let err = plugin.lastError {
                Text("错误：\(err)")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            // Optional Expandable Quality Details (hidden by default)
            if expandedDetailsPluginId == plugin.id, !plugin.capabilities.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(plugin.capabilities) { cap in
                        HStack(spacing: 8) {
                            Text(cap.displayName)
                                .font(.caption.weight(.medium))
                                .frame(width: 78, alignment: .leading)
                            Text(cap.qualities.map(\.lxKey).joined(separator: " · "))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    if !plugin.metadata.author.isEmpty || !plugin.metadata.description.isEmpty {
                        Divider().opacity(0.4)
                        Text([plugin.metadata.author.isEmpty ? nil : "作者：\(plugin.metadata.author)", plugin.metadata.description.isEmpty ? nil : plugin.metadata.description].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.035)))
            }

            // Optional Expandable Diagnostic Logs (hidden by default)
            if inspectedLogPluginId == plugin.id {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("运行日志")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("刷新") {
                            Task { await appState.refreshPluginLogs(id: plugin.id) }
                        }
                        .font(.caption)
                        .buttonStyle(.plain)
                        .foregroundStyle(appState.themeManager.accentColor)

                        Button("收起") {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                inspectedLogPluginId = nil
                            }
                        }
                        .font(.caption)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }

                    if appState.selectedPluginLogs.isEmpty {
                        Text("暂无日志输出")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(appState.selectedPluginLogs) { log in
                                    Text("[\(log.level.rawValue.uppercased())] \(log.message)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(log.level == .error ? .red : (log.level == .warning ? .orange : .secondary))
                                        .textSelection(.enabled)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 180)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.04)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(appState.themeManager.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(appState.themeManager.subtleStroke, lineWidth: 0.6)
        )
    }

    // MARK: - Helpers

    private func pluginSummaryLine(_ plugin: InstalledPluginRecord) -> String {
        if !plugin.capabilities.isEmpty {
            let platformNames = plugin.capabilities.map(\.displayName).joined(separator: " · ")
            if let highest = plugin.capabilities.flatMap(\.qualities).max() {
                return "\(platformNames)  ·  最高 \(highest.shortBadge)"
            }
            return platformNames
        }
        if !plugin.metadata.description.isEmpty {
            return plugin.metadata.description
        }
        if !plugin.metadata.author.isEmpty {
            return "作者：\(plugin.metadata.author)"
        }
        return plugin.kind == .lxCustomSource ? "LX 自定义音源" : "目录源插件"
    }

    private func formattedVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return "v" + trimmed.dropFirst()
        }
        return "v" + trimmed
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
