import SnapdexCore
import SwiftUI

struct FloatingLauncherView: View {
    @Bindable var coordinator: SearchCoordinator
    @Bindable var hotKeyManager: GlobalHotKeyManager
    @Bindable var panelController: SpotlightPanelController

    private var hasQuery: Bool {
        !coordinator.queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var showsPermissionStrip: Bool {
        hasQuery && !coordinator.effectiveHasFullDiskAccess && !coordinator.isPermissionBannerDismissed
    }

    private var targetPanelHeight: CGFloat {
        guard hasQuery else {
            return panelController.collapsedHeight
        }

        var height: CGFloat = panelController.collapsedHeight
        if !coordinator.parsedAST.filters.isEmpty {
            height += 28
        }
        if showsPermissionStrip {
            height += 32
        }

        height += 1 // Divider

        if panelController.showQuickLook && coordinator.selectedResult != nil {
            height += 410
        } else if coordinator.needsMoreCharactersHint || (coordinator.results.isEmpty && !coordinator.isSlowQueryRunning) {
            height += 116
        } else if coordinator.results.isEmpty && coordinator.isSlowQueryRunning {
            height += 92
        } else {
            let rowsHeight = CGFloat(min(coordinator.results.count, 7)) * 52 + 16
            height += min(380, max(116, rowsHeight))
        }

        height += 31 // Divider + compact footer
        return height
    }

    var body: some View {
        VStack(spacing: 0) {
            searchInputBar

            if hasQuery {
                if !coordinator.parsedAST.filters.isEmpty {
                    filterChipsStrip
                }

                if showsPermissionStrip {
                    compactPermissionStrip
                }

                Divider()

                expandedContentArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()

                compactFooterBar
            }
        }
        .frame(width: panelController.panelWidth, height: targetPanelHeight, alignment: .top)
        .background(.regularMaterial)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.primary.opacity(0.14), lineWidth: 1)
        )
        .clipShape(.rect(cornerRadius: 16))
        .onAppear {
            panelController.updatePanelHeight(targetPanelHeight)
        }
        .onChange(of: targetPanelHeight) { _, newHeight in
            panelController.updatePanelHeight(newHeight)
        }
    }

    // MARK: - Top Input Bar (Always 62pt)

    private var searchInputBar: some View {
        HStack(spacing: 12) {
            SnapdexLogoView(size: 30)

            SearchInputField(
                text: $coordinator.queryText,
                placeholder: "瞬索 Snapdex",
                fontSize: 20,
                focusTrigger: panelController.focusTrigger,
                onMoveUp: { coordinator.selectPrevious() },
                onMoveDown: { coordinator.selectNext() },
                onSubmit: { reveal in
                    if let item = coordinator.selectedResult {
                        coordinator.openItem(item, revealInFinder: reveal)
                        panelController.hide()
                    }
                },
                onEscape: {
                    if panelController.showQuickLook {
                        panelController.showQuickLook = false
                    } else if hasQuery {
                        coordinator.queryText = ""
                    } else {
                        panelController.hide()
                    }
                }
            )
            .frame(height: 28)

            if hasQuery {
                Button {
                    coordinator.queryText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")

                Toggle(isOn: $coordinator.includeContentSearch) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 12, weight: .semibold))
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .tint(SnapdexTheme.amberOrange)
                .help("同时搜内容 (⌘⇧C)")

                latencyIndicator
            } else if coordinator.isSnapshotLoading || coordinator.isIndexing {
                ProgressView()
                    .controlSize(.small)
                    .help("正在后台准备内存索引…")
            } else if hotKeyManager.isEnabled {
                Text(hotKeyManager.shortcut.displayString)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.05))
                    .clipShape(.rect(cornerRadius: 5))
            }
        }
        .padding(.horizontal, 16)
        .frame(height: panelController.collapsedHeight)
    }

    @ViewBuilder
    private var latencyIndicator: some View {
        HStack(spacing: 4) {
            if coordinator.isSlowQueryRunning {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: coordinator.activeRoute == .slowOnly(spotlightQuery: "") ? "sparkle.magnifyingglass" : "bolt.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(coordinator.fastLatencyMs > 0 ? SnapdexTheme.electricCyan : SnapdexTheme.amberOrange)
            }

            if coordinator.fastLatencyMs > 0 {
                Text(String(format: "%.1fms", coordinator.fastLatencyMs))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(SnapdexTheme.electricCyan)
            } else if let slowMs = coordinator.slowLatencyMs, slowMs > 0 {
                Text(String(format: "%.0fms", slowMs))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(SnapdexTheme.amberOrange)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.primary.opacity(0.06))
        .clipShape(.rect(cornerRadius: 6))
    }

    // MARK: - Optional Filter & Permission Strips

    private var filterChipsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(coordinator.parsedAST.filters.enumerated()), id: \.offset) { _, filter in
                    HStack(spacing: 4) {
                        Image(systemName: filter.isFastCapable ? "bolt.fill" : "sparkle.magnifyingglass")
                            .font(.system(size: 9, weight: .bold))
                        Text(filter.badgeLabel)
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(filter.isFastCapable ? SnapdexTheme.electricCyan : SnapdexTheme.amberOrange)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background((filter.isFastCapable ? SnapdexTheme.electricCyan : SnapdexTheme.amberOrange).opacity(0.12))
                    .clipShape(.rect(cornerRadius: 5))
                }
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 28)
    }

    private var compactPermissionStrip: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield")
                .font(.caption2)
                .foregroundStyle(SnapdexTheme.amberOrange)
            Text("Spotlight 兜底模式：授予完全磁盘访问权限可启用毫秒级内存索引")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Button("授权") {
                panelController.hide()
                coordinator.openFullDiskAccessSettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            Button {
                coordinator.isPermissionBannerDismissed = true
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .frame(height: 32)
        .background(SnapdexTheme.amberOrange.opacity(0.08))
    }

    // MARK: - Expanded Results Area

    @ViewBuilder
    private var expandedContentArea: some View {
        if coordinator.needsMoreCharactersHint {
            VStack(spacing: 4) {
                Text("继续输入以触发检索")
                    .font(.callout.weight(.medium))
                Text(coordinator.isFastIndexAvailable
                     ? "请输入至少 2 个字符以触发 Spotlight 内容或标签查询"
                     : "Spotlight 兜底模式至少需要 2 个英文字符（或等待内存索引加载完成）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if coordinator.results.isEmpty && coordinator.isSlowQueryRunning {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("正在通过 Spotlight 检索…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if coordinator.results.isEmpty {
            ContentUnavailableView.search(text: coordinator.queryText)
        } else if panelController.showQuickLook, let selected = coordinator.selectedResult {
            HSplitView {
                resultsScrollList
                    .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)

                ResultDetailPane(
                    item: selected,
                    metadata: coordinator.selectedDetailMetadata ?? coordinator.cachedMetadata(for: selected.normalizedPath),
                    showQuickLook: $panelController.showQuickLook,
                    onOpen: { reveal in
                        coordinator.openItem(selected, revealInFinder: reveal)
                        panelController.hide()
                    },
                    onCopyPath: {
                        coordinator.copyPath(of: selected)
                    }
                )
                .frame(minWidth: 280, idealWidth: 320, maxWidth: 360, maxHeight: .infinity)
                .task(id: selected.id) {
                    await coordinator.hydrateSelectedDetail(selected)
                }
            }
        } else {
            resultsScrollList
        }
    }

    private var resultsScrollList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(coordinator.results) { item in
                        ResultRowView(
                            item: item,
                            isSelected: item.id == coordinator.selectedResult?.id,
                            initialMetadata: coordinator.cachedMetadata(for: item.normalizedPath),
                            onSelect: {
                                coordinator.selectedResultID = item.id
                            },
                            onOpen: { reveal in
                                coordinator.openItem(item, revealInFinder: reveal)
                                panelController.hide()
                            },
                            onCopyPath: {
                                coordinator.copyPath(of: item)
                            },
                            onCopyName: {
                                coordinator.copyName(of: item)
                            },
                            onToggleQuickLook: {
                                panelController.showQuickLook.toggle()
                            },
                            loadMetadata: {
                                await coordinator.hydrateMetadata(for: item.normalizedPath)
                            }
                        )
                        .id(item.id)
                    }
                }
                .padding(8)
            }
            .onChange(of: coordinator.selectedResultID) { _, newID in
                if let newID {
                    withAnimation(.easeOut(duration: 0.1)) {
                        proxy.scrollTo(newID, anchor: .center)
                    }
                }
            }
        }
    }

    // MARK: - Compact Footer Bar (30pt)

    private var compactFooterBar: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(coordinator.isFastIndexAvailable ? SnapdexTheme.electricCyan : SnapdexTheme.amberOrange)
                .frame(width: 6, height: 6)

            Text(coordinator.isFastIndexAvailable
                 ? "\(coordinator.indexedFileCount.formatted()) 条索引"
                 : "Spotlight 兜底")
                .font(.caption2)
                .foregroundStyle(.secondary)

            if !coordinator.results.isEmpty {
                Text("· \(coordinator.results.count) 命中")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text("↵ 打开 · ⌘↵ Finder · ⌘Y 预览 · ⌘, 设置")
                .font(.caption2)
                .foregroundStyle(.tertiary)

            Button {
                panelController.hide()
                panelController.onOpenSettings?()
            } label: {
                Image(systemName: "gearshape")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("打开设置 (⌘,)")
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background(Color.primary.opacity(0.03))
    }
}
