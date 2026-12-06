import Foundation

/// Merges and deduplicates results from the fast in-memory engine and Spotlight `MDQuery`.
/// Deduplicates by `(st_dev, st_ino)` AND canonical normalized path (with `/System/Volumes/Data` stripped).
public enum ResultMergerRanker {
    /// Streams a batch of Spotlight results into an existing result list without disturbing
    /// the relative order of items already rendered on screen.
    public static func mergeStreaming(
        existing: [SearchResultItem],
        incomingSlowBatch: [SearchResultItem]
    ) -> [SearchResultItem] {
        guard !incomingSlowBatch.isEmpty else { return existing }

        var merged = existing
        var fileIDToIndex: [FileIdentifier: Int] = [:]
        var pathToIndex: [String: Int] = [:]
        fileIDToIndex.reserveCapacity(existing.count + incomingSlowBatch.count)
        pathToIndex.reserveCapacity(existing.count + incomingSlowBatch.count)

        for (index, item) in merged.enumerated() {
            pathToIndex[item.normalizedPath] = index
            if let fid = item.fileID, fid.isValid {
                fileIDToIndex[fid] = index
            }
        }

        var appended: [SearchResultItem] = []
        appended.reserveCapacity(incomingSlowBatch.count)

        for candidate in incomingSlowBatch {
            let existingIdx: Int? = {
                if let fid = candidate.fileID, fid.isValid, let idx = fileIDToIndex[fid] {
                    return idx
                }
                return pathToIndex[candidate.normalizedPath]
            }()

            if let idx = existingIdx {
                // Upgrade existing fast result in-place without shifting row order
                if merged[idx].source == .fast {
                    merged[idx].source = .merged
                }
                if merged[idx].matchedSnippet == nil, let snippet = candidate.matchedSnippet {
                    merged[idx].matchedSnippet = snippet
                }
            } else {
                let newIndex = merged.count + appended.count
                pathToIndex[candidate.normalizedPath] = newIndex
                if let fid = candidate.fileID, fid.isValid {
                    fileIDToIndex[fid] = newIndex
                }
                appended.append(candidate)
            }
        }

        if !appended.isEmpty {
            merged.append(contentsOf: appended)
        }
        return merged
    }

    /// Computes dual-engine intersection (e.g. `report tag:重要`):
    /// retains only items present in both the fast candidate set and the slow engine results.
    public static func intersect(
        fastCandidates: [SearchResultItem],
        slowResults: [SearchResultItem],
        existingIntersection: [SearchResultItem] = []
    ) -> [SearchResultItem] {
        guard !fastCandidates.isEmpty, !slowResults.isEmpty else {
            return existingIntersection
        }

        var fastByID: [FileIdentifier: SearchResultItem] = [:]
        var fastByPath: [String: SearchResultItem] = [:]
        fastByID.reserveCapacity(fastCandidates.count)
        fastByPath.reserveCapacity(fastCandidates.count)

        for item in fastCandidates {
            fastByPath[item.normalizedPath] = item
            if let fid = item.fileID, fid.isValid {
                fastByID[fid] = item
            }
        }

        var matchedItems: [SearchResultItem] = []
        matchedItems.reserveCapacity(slowResults.count)

        for slowItem in slowResults {
            let fastMatch: SearchResultItem? = {
                if let fid = slowItem.fileID, fid.isValid, let found = fastByID[fid] {
                    return found
                }
                return fastByPath[slowItem.normalizedPath]
            }()

            if var fastItem = fastMatch {
                fastItem.source = .merged
                fastItem.score += 120
                if fastItem.matchedSnippet == nil {
                    fastItem.matchedSnippet = slowItem.matchedSnippet
                }
                matchedItems.append(fastItem)
            }
        }

        // Deduplicate against already accumulated intersection results
        return mergeStreaming(existing: existingIntersection, incomingSlowBatch: matchedItems)
    }
}
