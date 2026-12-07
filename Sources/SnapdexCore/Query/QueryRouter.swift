import Foundation

public enum RouteStrategy: Equatable, Sendable {
    case empty
    case fastOnly
    case fastPrimary(runSlowSupplement: Bool, spotlightQuery: String?)
    case slowOnly(spotlightQuery: String)
    case dualIntersection(spotlightQuery: String)

    public var displayTitle: String {
        switch self {
        case .empty:
            return "待命"
        case .fastOnly:
            return "仅快引擎"
        case .fastPrimary(let runSlow, _):
            return runSlow ? "快主 + 内容流式补充" : "快引擎为主"
        case .slowOnly:
            return "Spotlight 慢引擎"
        case .dualIntersection:
            return "双引擎交集"
        }
    }
}

public enum QueryRouter {
    /// Determines which engine(s) should handle the parsed `QueryAST`.
    public static func route(
        ast: QueryAST,
        includeContentSearch: Bool,
        isFastIndexAvailable: Bool
    ) -> RouteStrategy {
        guard !ast.isEmpty else {
            return .empty
        }

        // Graceful degradation when Full Disk Access is not yet granted and fast index has no data.
        if !isFastIndexAvailable {
            let allowContent = includeContentSearch && SpotlightPredicateCompiler.meetsKeywordContentMinimumLength(ast.keywords)
            if let fallbackQuery = SpotlightPredicateCompiler.compileFullAST(ast, includeContentForKeywords: allowContent) {
                return .slowOnly(spotlightQuery: fallbackQuery)
            }
            return .empty
        }

        // 1. Pure slow criteria (`content:季度总结`, `tag:重要`, etc.)
        if !ast.hasFastCriteria && ast.hasSlowCriteria {
            if let slowQuery = SpotlightPredicateCompiler.compileSlowFilters(ast.slowFilters) {
                return .slowOnly(spotlightQuery: slowQuery)
            }
            return .empty
        }

        // 2. Both fast criteria and slow criteria (`report tag:重要`, `ext:pdf content:合同`)
        if ast.hasFastCriteria && ast.hasSlowCriteria {
            if let slowQuery = SpotlightPredicateCompiler.compileSlowFilters(ast.slowFilters) {
                return .dualIntersection(spotlightQuery: slowQuery)
            }
        }

        // 3. Fast-capable filters (`ext:pdf size:greater than 10mb`, etc.) -> strictly Fast Engine only
        if !ast.fastFilters.isEmpty {
            return .fastOnly
        }

        // 4. Pure keywords (`report`) -> Fast Engine primary; optional Spotlight content supplement
        if includeContentSearch, SpotlightPredicateCompiler.meetsKeywordContentMinimumLength(ast.keywords) {
            let supplementQuery = SpotlightPredicateCompiler.compileKeywordContentQuery(ast.keywords)
            return .fastPrimary(runSlowSupplement: supplementQuery != nil, spotlightQuery: supplementQuery)
        }

        return .fastPrimary(runSlowSupplement: false, spotlightQuery: nil)
    }
}

public enum SpotlightPredicateCompiler {
    public static func meetsKeywordContentMinimumLength(_ keywords: [String]) -> Bool {
        let joined = keywords.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty else { return false }
        let hasNonASCII = joined.unicodeScalars.contains { !$0.isASCII }
        return hasNonASCII ? joined.count >= 2 : joined.count >= 3
    }

    public static func meetsSlowMinimumLength(ast: QueryAST) -> Bool {
        for filter in ast.slowFilters {
            switch filter {
            case .tag(let value):
                if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return true
                }
            case .content(let value):
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.count >= 2 { return true }
            case .customKind(let value):
                if value.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 { return true }
            default:
                break
            }
        }
        return meetsKeywordContentMinimumLength(ast.keywords)
    }

    /// Fallback mode (when Fast Index is unavailable) allows 2+ ASCII characters or 1+ non-ASCII character
    /// for lightweight filename search via Spotlight.
    public static func meetsFallbackMinimumLength(ast: QueryAST) -> Bool {
        if !ast.filters.isEmpty {
            return true
        }
        let joined = ast.keywords.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty else { return false }
        let hasNonASCII = joined.unicodeScalars.contains { !$0.isASCII }
        return hasNonASCII ? joined.count >= 1 : joined.count >= 2
    }

    public static func compileKeywordContentQuery(_ keywords: [String]) -> String? {
        let parts = keywords.compactMap { word -> String? in
            let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let escaped = escapeValue(trimmed)
            return "kMDItemTextContent == \"*\(escaped)*\"cd"
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " && ")
    }

    public static func compileSlowFilters(_ filters: [QueryFilter]) -> String? {
        let predicates = filters.compactMap { compileFilter($0) }
        guard !predicates.isEmpty else { return nil }
        return predicates.joined(separator: " && ")
    }

    public static func compileFullAST(_ ast: QueryAST, includeContentForKeywords: Bool = true) -> String? {
        var clauses: [String] = []
        for keyword in ast.keywords {
            let escaped = escapeValue(keyword)
            guard !escaped.isEmpty else { continue }
            if includeContentForKeywords {
                clauses.append("(kMDItemFSName == \"*\(escaped)*\"cd || kMDItemDisplayName == \"*\(escaped)*\"cd || kMDItemAlternateNames == \"*\(escaped)*\"cd || kMDItemTextContent == \"*\(escaped)*\"cd)")
            } else {
                clauses.append("(kMDItemFSName == \"*\(escaped)*\"cd || kMDItemDisplayName == \"*\(escaped)*\"cd || kMDItemAlternateNames == \"*\(escaped)*\"cd)")
            }
        }
        for filter in ast.filters {
            if let clause = compileFilter(filter) {
                clauses.append(clause)
            }
        }
        guard !clauses.isEmpty else { return nil }
        return clauses.joined(separator: " && ")
    }

    private static func compileFilter(_ filter: QueryFilter) -> String? {
        switch filter {
        case .content(let text):
            let escaped = escapeValue(text)
            guard !escaped.isEmpty else { return nil }
            return "kMDItemTextContent == \"*\(escaped)*\"cd"

        case .tag(let tag):
            let escaped = escapeValue(tag)
            guard !escaped.isEmpty else { return nil }
            // Finder tags may carry `\n<colorIndex>` in Spotlight metadata.
            return "(kMDItemUserTags == \"\(escaped)\"cd || kMDItemUserTags == \"\(escaped)\\n*\"cd)"

        case .customKind(let kind):
            let escaped = escapeValue(kind)
            guard !escaped.isEmpty else { return nil }
            return "kMDItemKind == \"*\(escaped)*\"cd"

        case .extensions(let exts):
            let extClauses = exts.map { "kMDItemFSName == \"*.\(escapeValue($0))\"cd" }
            guard !extClauses.isEmpty else { return nil }
            return "(" + extClauses.joined(separator: " || ") + ")"

        case .size(let sizeFilter):
            switch sizeFilter {
            case .greaterThan(let b): return "kMDItemFSSize > \(b)"
            case .greaterThanOrEqual(let b): return "kMDItemFSSize >= \(b)"
            case .lessThan(let b): return "kMDItemFSSize < \(b)"
            case .lessThanOrEqual(let b): return "kMDItemFSSize <= \(b)"
            case .equal(let b): return "kMDItemFSSize == \(b)"
            case .range(let r): return "(kMDItemFSSize >= \(r.lowerBound) && kMDItemFSSize <= \(r.upperBound))"
            }

        case .modified(let dateFilter):
            let seconds: TimeInterval
            switch dateFilter {
            case .withinDays(let d):
                seconds = Date().addingTimeInterval(-TimeInterval(max(1, d)) * 86_400).timeIntervalSinceReferenceDate
                return "kMDItemFSContentChangeDate >= $time.absolute(\(Int(seconds)))"
            case .after(let date):
                return "kMDItemFSContentChangeDate >= $time.absolute(\(Int(date.timeIntervalSinceReferenceDate)))"
            case .before(let date):
                return "kMDItemFSContentChangeDate <= $time.absolute(\(Int(date.timeIntervalSinceReferenceDate)))"
            }

        case .pathPrefix(let prefix):
            let escaped = escapeValue(prefix)
            return "kMDItemPath == \"\(escaped)*\"cd"

        case .builtinKind(let kind):
            if kind == .folder {
                return "kMDItemContentType == \"public.folder\""
            }
            let clauses = kind.extensions.sorted().map { "kMDItemFSName == \"*.\($0)\"cd" }
            guard !clauses.isEmpty else { return nil }
            return "(" + clauses.joined(separator: " || ") + ")"
        }
    }

    public static func escapeValue(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "*", with: "")
    }
}
