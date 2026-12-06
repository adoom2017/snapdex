import SnapdexCore
import SwiftUI

struct SettingsView: View {
    @Bindable var coordinator: SearchCoordinator
    @Bindable var hotKeyManager: GlobalHotKeyManager
    @State private var showFolderImporter = false

    var body: some View {
        TabView {
            Tab("通用与引擎", systemImage: "bolt.circle") {
                Form {
                    Section("全局唤起快捷键") {
                        Toggle("启用全局唤起 / 切换主窗口快捷键", isOn: $hotKeyManager.isEnabled)

                        HStack(alignment: .top) {
                            Text("唤起快捷键")
                                .padding(.top, 6)
                            Spacer()
                            HotKeyRecorderView(hotKeyManager: hotKeyManager)
                        }

                        HStack(spacing: 6) {
                            Text("常用预设:")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            ForEach(HotKeyShortcut.presets, id: \.shortcut) { preset in
                                Button(preset.title) {
                                    hotKeyManager.shortcut = preset.shortcut
                                    hotKeyManager.isEnabled = true
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .tint(hotKeyManager.shortcut == preset.shortcut ? SnapdexTheme.electricCyan : nil)
                            }
                        }

                        if let error = hotKeyManager.lastRegistrationError {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(SnapdexTheme.amberOrange)
                        } else if hotKeyManager.isEnabled && hotKeyManager.isRegistered {
                            Label("系统热键 \(hotKeyManager.shortcut.displayString) 已生效（无需辅助功能权限）", systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                    }

                    Section("快慢双引擎策略") {
                        Toggle("纯关键词默认同时搜内容 (Spotlight 补充)", isOn: $coordinator.includeContentSearch)

                        Stepper(
                            "慢引擎 MDQuery 防抖: \(coordinator.debounceMilliseconds) ms",
                            value: $coordinator.debounceMilliseconds,
                            in: 80...300,
                            step: 10
                        )
                    }

                    Section("完全磁盘访问权限 (FDA)") {
                        HStack {
                            Label(
                                coordinator.permissionStatus == .granted ? "已授权" : "未授权（Spotlight 兜底）",
                                systemImage: coordinator.permissionStatus == .granted ? "checkmark.seal.fill" : "exclamationmark.shield"
                            )
                            .foregroundStyle(coordinator.permissionStatus == .granted ? .green : SnapdexTheme.amberOrange)

                            Spacer()

                            Button("打开系统设置") {
                                coordinator.openFullDiskAccessSettings()
                            }
                            Button("重新检测") {
                                coordinator.refreshPermissionStatus()
                            }
                        }

                        Toggle("模拟未授权降级模式（演示 Spotlight 兜底）", isOn: $coordinator.simulateRestrictedPermission)
                    }
                }
                .formStyle(.grouped)
            }

            Tab("内存索引目录", systemImage: "folder.badge.gearshape") {
                Form {
                    Section("索引统计") {
                        HStack {
                            Text("已索引条目")
                            Spacer()
                            Text("\(coordinator.indexedFileCount.formatted()) 条")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        HStack {
                            Text("上次全量扫描耗时")
                            Spacer()
                            Text(String(format: "%.0f ms", coordinator.lastIndexDurationMs))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Button("立即重建内存索引") {
                            coordinator.rebuildIndex()
                        }
                        .disabled(coordinator.isIndexing)
                    }

                    Section("扫描根目录") {
                        ForEach(coordinator.indexRoots, id: \.self) { root in
                            HStack {
                                Text(root)
                                    .font(.caption.monospaced())
                                Spacer()
                                Button(role: .destructive) {
                                    coordinator.indexRoots.removeAll { $0 == root }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Button("添加目录…", systemImage: "plus") {
                            showFolderImporter = true
                        }
                    }
                }
                .formStyle(.grouped)
                .fileImporter(
                    isPresented: $showFolderImporter,
                    allowedContentTypes: [.folder],
                    allowsMultipleSelection: false
                ) { result in
                    if case .success(let urls) = result, let url = urls.first {
                        let path = PathNormalizer.normalize(url.path)
                        if !coordinator.indexRoots.contains(path) {
                            coordinator.indexRoots.append(path)
                        }
                    }
                }
            }
        }
        .scenePadding()
        .frame(width: 560, height: 470)
    }
}
