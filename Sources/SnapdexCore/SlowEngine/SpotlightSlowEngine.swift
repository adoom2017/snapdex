import CoreServices
import Darwin
import Foundation
import os

/// Rich-path search engine built directly on CoreServices C `MDQuery` APIs.
/// Implements debouncing (default 130ms), immediate `MDQueryStop()` cancellation,
/// and streaming batch delivery via `kMDQueryProgressNotification` / `kMDQueryDidFinishNotification`.
public final class SpotlightSlowEngine: @unchecked Sendable {
    private final class QueryBox: @unchecked Sendable {
        let query: MDQuery
        var lastReadIndex: Int = 0
        var observers: [NSObjectProtocol] = []
        var isStopped: Bool = false
        let startTimeNanos: UInt64

        init(query: MDQuery, startTimeNanos: UInt64) {
            self.query = query
            self.startTimeNanos = startTimeNanos
        }
    }

    private struct State {
        var debounceTask: Task<Void, Never>?
        var activeQueryBox: QueryBox?
        var generation: UInt64 = 0
    }

    private let stateLock = OSAllocatedUnfairLock(initialState: State())
    private let queryQueue = DispatchQueue(label: "com.snapdex.mdquery", qos: .userInitiated)

    public init() {}

    deinit {
        cancelCurrentQuery()
    }

    /// Cancels any pending debounce timer and immediately stops any active `MDQuery`.
    public func cancelCurrentQuery() {
        let oldBox: QueryBox? = stateLock.withLock { state in
            state.generation &+= 1
            state.debounceTask?.cancel()
            state.debounceTask = nil
            let box = state.activeQueryBox
            state.activeQueryBox = nil
            return box
        }

        if let oldBox {
            queryQueue.async {
                Self.stopQueryBox(oldBox)
            }
        }
    }

    public func executeQuery(
        spotlightPredicate: String,
        scopes: [String] = [],
        debounceMilliseconds: Int = 130,
        maxCount: Int = 400,
        onBatch: @escaping @Sendable ([SearchResultItem]) -> Void,
        onComplete: @escaping @Sendable (Double) -> Void
    ) {
        let generation: UInt64 = stateLock.withLock { state in
            state.generation &+= 1
            state.debounceTask?.cancel()
            state.debounceTask = nil
            if let oldBox = state.activeQueryBox {
                state.activeQueryBox = nil
                queryQueue.async {
                    Self.stopQueryBox(oldBox)
                }
            }
            return state.generation
        }

        let clampedDebounce = max(0, debounceMilliseconds)
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            if clampedDebounce > 0 {
                try? await Task.sleep(for: .milliseconds(clampedDebounce))
            }
            guard !Task.isCancelled, let self else { return }

            let stillCurrent = self.stateLock.withLock { $0.generation == generation }
            guard stillCurrent else { return }

            self.startMDQuery(
                generation: generation,
                predicate: spotlightPredicate,
                scopes: scopes,
                maxCount: maxCount,
                onBatch: onBatch,
                onComplete: onComplete
            )
        }

        stateLock.withLock { state in
            if state.generation == generation {
                state.debounceTask = task
            } else {
                task.cancel()
            }
        }
    }

    private func startMDQuery(
        generation: UInt64,
        predicate: String,
        scopes: [String],
        maxCount: Int,
        onBatch: @escaping @Sendable ([SearchResultItem]) -> Void,
        onComplete: @escaping @Sendable (Double) -> Void
    ) {
        let valueAttrs = [
            kMDItemPath,
            kMDItemFSName,
            kMDItemDisplayName,
            kMDItemFSSize,
            kMDItemFSContentChangeDate,
            kMDItemContentType
        ] as CFArray

        guard let mdQuery = MDQueryCreate(kCFAllocatorDefault, predicate as CFString, valueAttrs, nil) else {
            onComplete(0)
            return
        }

        if scopes.isEmpty {
            MDQuerySetSearchScope(mdQuery, [kMDQueryScopeHome, "/Applications" as CFString, "/System/Applications" as CFString] as CFArray, 0)
        } else {
            MDQuerySetSearchScope(mdQuery, scopes.map { $0 as CFString } as CFArray, 0)
        }

        MDQuerySetMaxCount(mdQuery, maxCount)
        MDQuerySetDispatchQueue(mdQuery, queryQueue)

        let box = QueryBox(query: mdQuery, startTimeNanos: DispatchTime.now().uptimeNanoseconds)

        let registered = stateLock.withLock { state -> Bool in
            guard state.generation == generation else { return false }
            state.activeQueryBox = box
            return true
        }

        guard registered else {
            MDQueryStop(mdQuery)
            return
        }

        let center = NotificationCenter.default

        let progressObs = center.addObserver(
            forName: NSNotification.Name(rawValue: kMDQueryProgressNotification as String),
            object: mdQuery,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.drainIncrementalResults(box: box, generation: generation, onBatch: onBatch)
        }

        let finishObs = center.addObserver(
            forName: NSNotification.Name(rawValue: kMDQueryDidFinishNotification as String),
            object: mdQuery,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.drainIncrementalResults(box: box, generation: generation, onBatch: onBatch)
            let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - box.startTimeNanos) / 1_000_000.0
            Self.stopQueryBox(box)
            let shouldComplete = self.stateLock.withLock { state -> Bool in
                if state.activeQueryBox === box {
                    state.activeQueryBox = nil
                }
                return state.generation == generation
            }
            if shouldComplete {
                onComplete(elapsedMs)
            }
        }

        box.observers = [progressObs, finishObs]

        queryQueue.async { [weak self] in
            guard let self else { return }
            let active = self.stateLock.withLock { state in
                state.generation == generation && state.activeQueryBox?.isStopped == false
            }
            guard active else {
                Self.stopQueryBox(box)
                return
            }
            let started = MDQueryExecute(box.query, 0)
            if !started {
                Self.stopQueryBox(box)
                onComplete(0)
            }
        }
    }

    private func drainIncrementalResults(
        box: QueryBox,
        generation: UInt64,
        onBatch: @escaping @Sendable ([SearchResultItem]) -> Void
    ) {
        guard !box.isStopped else { return }
        let stillValid = stateLock.withLock { $0.generation == generation }
        guard stillValid else { return }

        MDQueryDisableUpdates(box.query)
        defer { MDQueryEnableUpdates(box.query) }

        let total = MDQueryGetResultCount(box.query)
        guard total > box.lastReadIndex else { return }

        var batch: [SearchResultItem] = []
        batch.reserveCapacity(total - box.lastReadIndex)

        let batchAttrKeys = [
            kMDItemPath,
            kMDItemFSName,
            kMDItemDisplayName,
            kMDItemFSSize,
            kMDItemFSContentChangeDate,
            kMDItemContentType
        ] as CFArray

        for idx in box.lastReadIndex..<total {
            guard let rawPtr = MDQueryGetResultAtIndex(box.query, idx) else { continue }
            let item = Unmanaged<MDItem>.fromOpaque(rawPtr).takeUnretainedValue()

            guard let attrs = MDItemCopyAttributes(item, batchAttrKeys) as? [String: Any],
                  let rawPath = attrs[kMDItemPath as String] as? String else { continue }

            let normalizedPath = PathNormalizer.normalize(rawPath)
            let (parentPath, fallbackName, ext) = PathNormalizer.splitParentAndName(normalizedPath)

            let name = (attrs[kMDItemFSName as String] as? String) ?? fallbackName
            let display = attrs[kMDItemDisplayName as String] as? String
            let stem = name.hasSuffix(".app") ? String(name.dropLast(4)) : name
            let localizedDisplayName: String? = (display != nil && display != name && display != stem) ? display : nil
            let size = (attrs[kMDItemFSSize as String] as? NSNumber)?.int64Value ?? 0
            let modDate = (attrs[kMDItemFSContentChangeDate as String] as? Date) ?? Date(timeIntervalSince1970: 0)
            let contentType = attrs[kMDItemContentType as String] as? String
            let isDirectory = contentType == "public.folder" || contentType == "com.apple.application-bundle"

            let fileID = FileIdentifier.fromPath(normalizedPath)

            let result = SearchResultItem(
                fileID: fileID,
                normalizedPath: normalizedPath,
                name: name,
                localizedDisplayName: localizedDisplayName,
                parentPath: parentPath,
                fileExtension: ext,
                size: size,
                modifiedAt: modDate,
                isDirectory: isDirectory,
                source: .spotlight,
                score: 260,
                nameHighlights: []
            )
            batch.append(result)
        }

        box.lastReadIndex = total
        if !batch.isEmpty {
            onBatch(batch)
        }
    }

    private static func stopQueryBox(_ box: QueryBox) {
        guard !box.isStopped else { return }
        box.isStopped = true
        for obs in box.observers {
            NotificationCenter.default.removeObserver(obs)
        }
        box.observers.removeAll()
        MDQueryStop(box.query)
    }
}
