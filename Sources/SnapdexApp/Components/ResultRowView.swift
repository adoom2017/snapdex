import AppKit
import SnapdexCore
import SwiftUI

@MainActor
private enum FileIconCache {
    static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 400
        return c
    }()

    private static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "xcodeproj", "xcworkspace", "photoslibrary", "playground", "kext", "appex"
    ]

    static func icon(for path: String, ext: String, isDirectory: Bool) -> NSImage {
        let keyString: String
        if isDirectory && !packageExtensions.contains(ext) {
            keyString = "dir:generic"
        } else {
            keyString = isDirectory ? "pkg:" + path : "ext:" + ext
        }
        let key = keyString as NSString
        if let existing = cache.object(forKey: key) {
            return existing
        }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: 28, height: 28)
        cache.setObject(img, forKey: key)
        return img
    }
}

struct ResultRowView: View {
    let item: SearchResultItem
    let isSelected: Bool
    let initialMetadata: RichFileMetadata?
    let onSelect: () -> Void
    let onOpen: (_ revealInFinder: Bool) -> Void
    let onCopyPath: () -> Void
    let onCopyName: () -> Void
    let onToggleQuickLook: () -> Void
    let loadMetadata: () async -> RichFileMetadata

    @State private var metadata: RichFileMetadata?

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                Image(nsImage: FileIconCache.icon(for: item.normalizedPath, ext: item.fileExtension, isDirectory: item.isDirectory))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(highlightedFileName)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if let localized = item.localizedDisplayName, !localized.isEmpty {
                            Text(item.name)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.primary.opacity(0.06))
                                .clipShape(.rect(cornerRadius: 4))
                                .lineLimit(1)
                        }

                        if let tags = activeMetadata?.tags, !tags.isEmpty {
                            HStack(spacing: 3) {
                                ForEach(tags.prefix(3), id: \.name) { tag in
                                    HStack(spacing: 3) {
                                        Circle()
                                            .fill(SnapdexTheme.finderTagColor(for: tag.colorIndex))
                                            .frame(width: 6, height: 6)
                                        Text(tag.name)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.primary.opacity(0.06))
                                    .clipShape(.rect(cornerRadius: 4))
                                }
                            }
                        }
                    }

                    HStack(spacing: 6) {
                        Text(item.parentPath)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)

                        if let richSummary = richMetadataSummary {
                            Text("·")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            Text(richSummary)
                                .font(.caption2)
                                .foregroundStyle(SnapdexTheme.electricCyan.opacity(0.9))
                                .lineLimit(1)
                        }
                    }

                    if let snippet = item.matchedSnippet ?? activeMetadata?.contentSnippet {
                        Text(snippet)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 3) {
                    SourcePill(source: item.source)

                    HStack(spacing: 4) {
                        if !item.isDirectory {
                            Text(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text(Self.relativeDateString(item.modifiedAt))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(.rect(cornerRadius: 8))
            .background(isSelected ? SnapdexTheme.electricCyan.opacity(0.14) : Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? SnapdexTheme.electricCyan.opacity(0.45) : Color.clear, lineWidth: 1)
            )
            .clipShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                onOpen(false)
            }
        )
        .draggable(item.url)
        .contextMenu {
            Button("打开", systemImage: "arrow.up.forward.app") {
                onOpen(false)
            }
            Button("在 Finder 中显示", systemImage: "folder") {
                onOpen(true)
            }
            Button("QuickLook 预览", systemImage: "eye") {
                onSelect()
                onToggleQuickLook()
            }
            Divider()
            Button("复制完整路径", systemImage: "doc.on.doc") {
                onCopyPath()
            }
            Button("复制文件名", systemImage: "textformat") {
                onCopyName()
            }
        }
        .task(id: item.id) {
            if let initialMetadata {
                metadata = initialMetadata
            } else {
                metadata = await loadMetadata()
            }
        }
    }

    private var activeMetadata: RichFileMetadata? {
        metadata ?? initialMetadata
    }

    private var highlightedFileName: AttributedString {
        let displayTarget = item.localizedDisplayName ?? item.name
        var attr = AttributedString(displayTarget)
        let utf16View = displayTarget.utf16
        for range in item.nameHighlights {
            guard range.lowerBound >= 0,
                  range.upperBound <= utf16View.count,
                  range.lowerBound < range.upperBound else { continue }
            let startUTF16 = utf16View.index(utf16View.startIndex, offsetBy: range.lowerBound)
            let endUTF16 = utf16View.index(utf16View.startIndex, offsetBy: range.upperBound)
            if let attrStart = AttributedString.Index(startUTF16, within: attr),
               let attrEnd = AttributedString.Index(endUTF16, within: attr) {
                attr[attrStart..<attrEnd].foregroundColor = SnapdexTheme.electricCyan
                attr[attrStart..<attrEnd].font = .system(size: 13, weight: .bold)
            }
        }
        return attr
    }

    private var richMetadataSummary: String? {
        guard let activeMetadata else { return nil }
        var parts: [String] = []
        if let dim = activeMetadata.dimensionsText { parts.append(dim) }
        if let dur = activeMetadata.durationText { parts.append(dur) }
        if let pages = activeMetadata.pagesText { parts.append(pages) }
        if parts.isEmpty, let kind = activeMetadata.kindDescription {
            parts.append(kind)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    private static func relativeDateString(_ date: Date) -> String {
        if date.timeIntervalSince1970 <= 0 { return "" }
        return relativeDateFormatter.localizedString(for: date, relativeTo: Date())
    }
}

private struct SourcePill: View {
    let source: MatchSource

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: iconName)
                .font(.system(size: 8, weight: .bold))
            Text(label)
                .font(.system(size: 9, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(color.opacity(0.14))
        .clipShape(.rect(cornerRadius: 4))
    }

    private var iconName: String {
        switch source {
        case .fast: return "bolt.fill"
        case .spotlight: return "sparkle.magnifyingglass"
        case .merged: return "sparkles"
        }
    }

    private var label: String {
        switch source {
        case .fast: return "FAST"
        case .spotlight: return "SPOTLIGHT"
        case .merged: return "MERGED"
        }
    }

    private var color: Color {
        switch source {
        case .fast: return SnapdexTheme.electricCyan
        case .spotlight: return SnapdexTheme.amberOrange
        case .merged: return .green
        }
    }
}
