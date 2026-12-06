import Foundation

/// Parses raw search input into a structured `QueryAST`.
/// Supports quoted phrases, `ext:`, natural-language `size:` expressions
/// (e.g. `size:greater than 10mb`), `modified:`/`date:`, `path:`/`in:`, `kind:`, `content:`, and `tag:`.
public enum QueryParser {
    private struct Token {
        let text: String
        let wasQuoted: Bool
    }

    public static func parse(_ rawQuery: String) -> QueryAST {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .empty
        }

        let tokens = tokenize(trimmed)
        var keywords: [String] = []
        var filters: [QueryFilter] = []

        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            if token.wasQuoted {
                if !token.text.isEmpty {
                    keywords.append(token.text)
                }
                index += 1
                continue
            }

            if let colonIndex = token.text.firstIndex(of: ":") {
                let rawKey = String(token.text[..<colonIndex]).lowercased()
                let rawValue = String(token.text[token.text.index(after: colonIndex)...])

                switch rawKey {
                case "ext", "extension":
                    let exts = rawValue
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
                        .filter { !$0.isEmpty }
                    if !exts.isEmpty {
                        filters.append(.extensions(exts))
                    } else if rawValue.isEmpty {
                        // Ignore incomplete prefix while user is typing `ext:`
                    }
                    index += 1

                case "size":
                    let (parsedSize, consumed) = parseSizeExpression(initialValue: rawValue, tokens: tokens, nextIndex: index + 1)
                    if let parsedSize {
                        filters.append(.size(parsedSize))
                    }
                    index += 1 + consumed

                case "modified", "date", "mtime":
                    if let parsedDate = parseDateExpression(rawValue) {
                        filters.append(.modified(parsedDate))
                    }
                    index += 1

                case "path", "in", "dir":
                    if !rawValue.isEmpty {
                        let expanded = expandTilde(rawValue)
                        filters.append(.pathPrefix(PathNormalizer.normalize(expanded)))
                    }
                    index += 1

                case "kind", "type":
                    if !rawValue.isEmpty {
                        if let builtin = BuiltinFileKind.fromAlias(rawValue) {
                            filters.append(.builtinKind(builtin))
                        } else {
                            filters.append(.customKind(rawValue))
                        }
                    }
                    index += 1

                case "content", "text", "body":
                    if !rawValue.isEmpty {
                        filters.append(.content(rawValue))
                    }
                    index += 1

                case "tag", "tags":
                    if !rawValue.isEmpty {
                        filters.append(.tag(rawValue))
                    }
                    index += 1

                default:
                    keywords.append(token.text)
                    index += 1
                }
            } else {
                keywords.append(token.text)
                index += 1
            }
        }

        return QueryAST(rawQuery: rawQuery, keywords: keywords, filters: filters)
    }

    // MARK: - Tokenizer

    private static func tokenize(_ input: String) -> [Token] {
        var result: [Token] = []
        var current = ""
        var inQuotes = false
        var tokenHadQuotes = false
        var i = input.startIndex

        while i < input.endIndex {
            let ch = input[i]
            if ch == "\"" {
                inQuotes.toggle()
                tokenHadQuotes = true
            } else if ch.isWhitespace && !inQuotes {
                if !current.isEmpty {
                    result.append(Token(text: current, wasQuoted: tokenHadQuotes && !current.contains(":")))
                    current = ""
                    tokenHadQuotes = false
                }
            } else {
                current.append(ch)
            }
            i = input.index(after: i)
        }

        if !current.isEmpty {
            result.append(Token(text: current, wasQuoted: tokenHadQuotes && !current.contains(":")))
        }
        return result
    }

    // MARK: - Size Parsing

    private static func parseSizeExpression(initialValue: String, tokens: [Token], nextIndex: Int) -> (SizeFilter?, Int) {
        var collected = initialValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var consumed = 0

        // Support multi-word phrases such as:
        // `size:greater than 10mb`, `size:less than 500kb`, `size:at least 1gb`, `size:> 10 mb`
        let maxLookahead = min(tokens.count, nextIndex + 3)
        var cursor = nextIndex

        // If `initialValue` itself already parses cleanly (e.g. `>10mb`, `1mb..50mb`, `10mb`), check if next token is unit or continuation.
        if collected.isEmpty && cursor < maxLookahead && !tokens[cursor].text.contains(":") {
            collected = tokens[cursor].text
            consumed += 1
            cursor += 1
        }

        let lowerCollected = collected.lowercased()
        let isNaturalPhraseStart = ["greater", "more", "larger", "less", "smaller", "at", ">", ">=", "<", "<=", "="].contains(lowerCollected)

        if isNaturalPhraseStart {
            while cursor < maxLookahead {
                let candidate = tokens[cursor].text
                if candidate.contains(":") { break }
                let lowerCand = candidate.lowercased()
                if lowerCand == "than" || lowerCand == "least" || lowerCand == "most" || parseByteCount(lowerCand) != nil || isUnitToken(lowerCand) {
                    collected += " " + candidate
                    consumed += 1
                    cursor += 1
                    if parseByteCount(lowerCand) != nil {
                        // Also attach trailing standalone unit token like `10 mb`
                        if cursor < maxLookahead && isUnitToken(tokens[cursor].text.lowercased()) {
                            collected += tokens[cursor].text
                            consumed += 1
                        }
                        break
                    }
                } else {
                    break
                }
            }
        } else if cursor < maxLookahead && isUnitToken(tokens[cursor].text.lowercased()) {
            collected += tokens[cursor].text
            consumed += 1
        }

        let parsed = parseSingleOrRangeSize(collected)
        return (parsed, consumed)
    }

    private static func isUnitToken(_ token: String) -> Bool {
        ["b", "byte", "bytes", "k", "kb", "m", "mb", "g", "gb", "t", "tb"].contains(token)
    }

    private static func parseSingleOrRangeSize(_ raw: String) -> SizeFilter? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { return nil }

        // Range syntax: `1mb..50mb` or `1mb-50mb`
        for separator in ["..", "-"] {
            if let range = s.range(of: separator) {
                let left = String(s[..<range.lowerBound])
                let right = String(s[range.upperBound...])
                if let lhs = parseByteCount(left), let rhs = parseByteCount(right), lhs <= rhs {
                    return .range(lhs...rhs)
                }
            }
        }

        let naturalPrefixes: [(String, (Int64) -> SizeFilter)] = [
            ("greater than ", { .greaterThan($0) }),
            ("more than ", { .greaterThan($0) }),
            ("larger than ", { .greaterThan($0) }),
            ("less than ", { .lessThan($0) }),
            ("smaller than ", { .lessThan($0) }),
            ("at least ", { .greaterThanOrEqual($0) }),
            ("at most ", { .lessThanOrEqual($0) }),
            (">=", { .greaterThanOrEqual($0) }),
            ("<=", { .lessThanOrEqual($0) }),
            (">", { .greaterThan($0) }),
            ("<", { .lessThan($0) }),
            ("=", { .equal($0) })
        ]

        for (prefix, builder) in naturalPrefixes {
            if s.hasPrefix(prefix) {
                let numPart = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                if let bytes = parseByteCount(numPart) {
                    return builder(bytes)
                }
            }
        }

        if let bytes = parseByteCount(s) {
            return .equal(bytes)
        }
        return nil
    }

    public static func parseByteCount(_ raw: String) -> Int64? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: " ", with: "")
        guard !s.isEmpty else { return nil }

        let suffixes: [(String, Double)] = [
            ("bytes", 1),
            ("byte", 1),
            ("tb", 1024 * 1024 * 1024 * 1024),
            ("gb", 1024 * 1024 * 1024),
            ("mb", 1024 * 1024),
            ("kb", 1024),
            ("t", 1024 * 1024 * 1024 * 1024),
            ("g", 1024 * 1024 * 1024),
            ("m", 1024 * 1024),
            ("k", 1024),
            ("b", 1)
        ]

        for (suffix, multiplier) in suffixes {
            if s.hasSuffix(suffix) {
                let numberStr = String(s.dropLast(suffix.count))
                if let value = Double(numberStr), value >= 0 {
                    return Int64(value * multiplier)
                }
                return nil
            }
        }

        if let plain = Double(s), plain >= 0 {
            return Int64(plain)
        }
        return nil
    }

    // MARK: - Date Parsing

    private static func parseDateExpression(_ raw: String) -> DateFilter? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { return nil }

        switch s {
        case "today", "今天":
            return .withinDays(0)
        case "yesterday", "昨天":
            return .withinDays(1)
        case "week", "7d":
            return .withinDays(7)
        case "month", "30d":
            return .withinDays(30)
        default:
            break
        }

        if s.hasSuffix("d"), let days = Int(s.dropLast()), days >= 0 {
            return .withinDays(days)
        }

        let isoFormatter = DateFormatter()
        isoFormatter.dateFormat = "yyyy-MM-dd"
        isoFormatter.locale = Locale(identifier: "en_US_POSIX")

        if s.hasPrefix(">="), let d = isoFormatter.date(from: String(s.dropFirst(2))) {
            return .after(d)
        }
        if s.hasPrefix(">"), let d = isoFormatter.date(from: String(s.dropFirst(1))) {
            return .after(d)
        }
        if s.hasPrefix("<="), let d = isoFormatter.date(from: String(s.dropFirst(2))) {
            return .before(d)
        }
        if s.hasPrefix("<"), let d = isoFormatter.date(from: String(s.dropFirst(1))) {
            return .before(d)
        }
        if let d = isoFormatter.date(from: s) {
            return .after(d)
        }
        return nil
    }

    private static func expandTilde(_ path: String) -> String {
        if path == "~" || path.hasPrefix("~/") {
            return (path as NSString).expandingTildeInPath
        }
        return path
    }
}
