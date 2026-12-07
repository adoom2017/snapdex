import SnapdexCore
import SwiftUI

struct ResultDetailPane: View {
    let item: SearchResultItem
    let metadata: RichFileMetadata?
    @Binding var showQuickLook: Bool
    let onOpen: (_ revealInFinder: Bool) -> Void
    let onCopyPath: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(item.localizedDisplayName ?? item.name)
                    .font(.headline)
                    .lineLimit(2)

                Spacer()

                Toggle(isOn: $showQuickLook) {
                    Label("QuickLook", systemImage: "eye")
                        .font(.caption)
                }
                .toggleStyle(.button)
                .controlSize(.small)
            }

            if showQuickLook {
                QuickLookPreviewView(fileURL: item.url)
                    .frame(maxWidth: .infinity, minHeight: 240, maxHeight: 320)
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.primary.opacity(0.1), lineWidth: 1)
                    )
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let snippet = item.matchedSnippet ?? metadata?.contentSnippet {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("内容命中摘要", systemImage: "text.quote")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(SnapdexTheme.amberOrange)
                            Text(snippet)
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(SnapdexTheme.amberOrange.opacity(0.1))
                        .clipShape(.rect(cornerRadius: 8))
                    }

                    DetailSection(title: "基础属性") {
                        if let localized = item.localizedDisplayName {
                            DetailRow(label: "应用名称", value: localized)
                        }
                        DetailRow(label: "完整路径", value: item.normalizedPath)
                        DetailRow(label: "大小", value: item.isDirectory ? "目录" : ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                        DetailRow(label: "修改时间", value: item.modifiedAt.formatted(date: .abbreviated, time: .shortened))
                        if let fid = item.fileID {
                            DetailRow(label: "设备/Inode", value: "(\(fid.dev), \(fid.ino))")
                        }
                    }

                    if let metadata {
                        DetailSection(title: "懒加载 Spotlight 富元数据") {
                            if let kind = metadata.kindDescription {
                                DetailRow(label: "类型", value: kind)
                            }
                            if let uti = metadata.contentType {
                                DetailRow(label: "UTI", value: uti)
                            }
                            if let dim = metadata.dimensionsText {
                                DetailRow(label: "分辨率", value: dim)
                            }
                            if let dur = metadata.durationText {
                                DetailRow(label: "时长", value: dur)
                            }
                            if let pages = metadata.pagesText {
                                DetailRow(label: "页数", value: pages)
                            }
                            if !metadata.tags.isEmpty {
                                HStack(alignment: .top) {
                                    Text("Finder 标签")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .frame(width: 78, alignment: .leading)
                                    HStack(spacing: 4) {
                                        ForEach(metadata.tags, id: \.name) { tag in
                                            HStack(spacing: 3) {
                                                Circle()
                                                    .fill(SnapdexTheme.finderTagColor(for: tag.colorIndex))
                                                    .frame(width: 6, height: 6)
                                                Text(tag.name)
                                                    .font(.caption2)
                                            }
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.primary.opacity(0.06))
                                            .clipShape(.rect(cornerRadius: 4))
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Button("打开", systemImage: "arrow.up.forward.app") {
                    onOpen(false)
                }
                .buttonStyle(.borderedProminent)
                .tint(SnapdexTheme.electricCyan)
                .controlSize(.small)

                Button("Finder", systemImage: "folder") {
                    onOpen(true)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("复制路径", systemImage: "doc.on.doc") {
                    onCopyPath()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(14)
        .background(.ultraThinMaterial)
    }
}

private struct DetailSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 5) {
                content
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04))
            .clipShape(.rect(cornerRadius: 8))
        }
    }
}

private struct DetailRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 78, alignment: .leading)
            Text(value)
                .font(.caption2.monospaced())
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
