import AppKit
import Foundation
import Observation
import os

/// Central @Observable coordinator driving the 4-stage hybrid search pipeline:
/// QueryParser -> QueryRouter -> FastIndexEngine + SpotlightSlowEngine -> ResultMergerRanker + MetadataHydrator.
@Observable
@MainActor
public final class SearchCoordinator {
    // MARK: - Query & Results State
    public var queryText: String = "" {
        didSet {
            if oldValue != queryText {
                handleQueryTextChanged()
            }
        }
    }

    public private(set) var parsedAST: QueryAST = .empty
    public private(set) var activeRoute: RouteStrategy = .empty
    public private(set) var results: [SearchResultItem] = []
    public var selectedResultID: String?
    public private(set) var selectedDetailMetadata: RichFileMetadata?

    // MARK: - Engine & Performance State
    public var includeContentSearch: Bool = false {
        didSet {
            if oldValue != includeContentSearch {
                handleQueryTextChanged()
            }
        }
    }
    public var debounceMilliseconds: Int = 130
    public private(set) var fastLatencyMs: Double = 0
    public private(set) var slowLatencyMs: Double?
    public private(set) var isSlowQueryRunning: Bool = false
    public private(set) var isIndexing: Bool = false
    public private(set) var isSnapshotLoading: Bool = false
    public private(set) var indexedFileCount: Int = 0
    public private(set) var lastIndexDurationMs: Double = 0

    // MARK: - Permission & Scope State
    public private(set) var permissionStatus: FullDiskAccessStatus = .restricted
    public var simulateRestrictedPermission: Bool = false {
        didSet {
            if oldValue != simulateRestrictedPermission {
                handleQueryTextChanged()
            }
        }
    }
    public var isPermissionBannerDismissed: Bool = false
    public var indexRoots: [String]

    // MARK: - Internal Services
    private let fastEngine: FastIndexEngine
    private let slowEngine: SpotlightSlowEngine
    private let hydrator: MetadataHydrator
    private let permissionManager: PermissionManager
    private let generationLock = OSAllocatedUnfairLock(initialState: UInt64(0))
    private let fastSearchQueue = DispatchQueue(label: "com.snapdex.fastsearch", qos: .userInteractive)
    private var queryGeneration: UInt64 = 0
    private var fastCandidatesForIntersection: [SearchResultItem] = []
    private var activationObserver: NSObjectProtocol?
    private var indexingTask: Task<Void, Never>?
    private var snapshotLoadTask: Task<Void, Never>?
    private var hasBootstrapped = false

    public var effectiveHasFullDiskAccess: Bool {
        !simulateRestrictedPermission && permissionStatus == .granted
    }

    public var isFastIndexAvailable: Bool {
        effectiveHasFullDiskAccess && fastEngine.isAvailable
    }

    public var needsMoreCharactersHint: Bool {
        guard !parsedAST.isEmpty else { return false }
        if case .slowOnly = activeRoute {
            if isFastIndexAvailable {
                return !SpotlightPredicateCompiler.meetsSlowMinimumLength(ast: parsedAST)
            } else {
                return !SpotlightPredicateCompiler.meetsFallbackMinimumLength(ast: parsedAST)
            }
        }
        return false
    }

    public var selectedResult: SearchResultItem? {
        guard let selectedResultID else { return results.first }
        return results.first { $0.id == selectedResultID }
    }

    public init(
        fastEngine: FastIndexEngine = FastIndexEngine(),
        slowEngine: SpotlightSlowEngine = SpotlightSlowEngine(),
        hydrator: MetadataHydrator = MetadataHydrator(),
        permissionManager: PermissionManager = PermissionManager(),
        indexRoots: [String]? = nil
    ) {
        self.fastEngine = fastEngine
        self.slowEngine = slowEngine
        self.hydrator = hydrator
        self.permissionManager = permissionManager
        self.indexRoots = indexRoots ?? Self.defaultIndexRoots()
        self.permissionStatus = permissionManager.checkFullDiskAccess()
        observeAppActivation()
    }

    public static func defaultIndexRoots() -> [String] {
        let home = NSHomeDirectory()
        return [
            "\(home)/Documents",
            "\(home)/Desktop",
            "\(home)/Downloads",
            "\(home)/Projects",
            "\(home)/Applications",
            "/Applications",
            "/System/Applications"
        ].filter { FileManager.default.fileExists(atPath: $0) }
    }

    // MARK: - Lifecycle

    public func bootstrap() {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true

        refreshPermissionStatus()
        guard snapshotLoadTask == nil else { return }
        isSnapshotLoading = true

        let engine = fastEngine
        let roots = indexRoots
        let hasFDA = effectiveHasFullDiskAccess

        snapshotLoadTask = Task.detached(priority: .userInitiated) { [weak self] in
            let loaded = engine.loadSnapshotIfAvailable()
            let count = engine.indexedCount

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isSnapshotLoading = false
                self.snapshotLoadTask = nil
                self.indexedFileCount = count

                if hasFDA {
                    self.fastEngine.startMonitoring(roots: roots) { [weak self] updatedCount in
                        Task { @MainActor [weak self] in
                            self?.indexedFileCount = updatedCount
                        }
                    }
                    if !loaded {
                        self.rebuildIndex()
                    }
                }

                if !self.queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.handleQueryTextChanged()
                }
            }
        }
    }

    public func refreshPermissionStatus() {
        let previous = permissionStatus
        let current = permissionManager.checkFullDiskAccess()
        permissionStatus = current

        if previous == .restricted && current == .granted {
            isPermissionBannerDismissed = false
            rebuildIndex()
            fastEngine.startMonitoring(roots: indexRoots) { [weak self] updatedCount in
                Task { @MainActor [weak self] in
                    self?.indexedFileCount = updatedCount
                }
            }
            handleQueryTextChanged()
        }
    }

    public func openFullDiskAccessSettings() {
        permissionManager.openFullDiskAccessSettings()
    }

    public func rebuildIndex() {
        indexingTask?.cancel()
        let roots = indexRoots
        isIndexing = true

        indexingTask = Task.detached(priority: .utility) { [weak self] in
            guard let strongSelf = self else { return }
            let scanResult = strongSelf.fastEngine.rebuildIndex(roots: roots) { [weak strongSelf] progressCount in
                Task { @MainActor [weak strongSelf] in
                    strongSelf?.indexedFileCount = progressCount
                }
            }
            await MainActor.run { [weak strongSelf] in
                guard let strongSelf else { return }
                strongSelf.isIndexing = false
                strongSelf.indexedFileCount = scanResult.scannedCount
                strongSelf.lastIndexDurationMs = scanResult.elapsedMilliseconds
                if !strongSelf.queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    strongSelf.handleQueryTextChanged()
                }
            }
        }
    }

    // MARK: - 4-Stage Search Pipeline

    private func handleQueryTextChanged() {
        queryGeneration &+= 1
        let currentGen = queryGeneration
        generationLock.withLock { $0 = currentGen }

        // Immediate cancellation of in-flight Spotlight MDQuery
        slowEngine.cancelCurrentQuery()
        isSlowQueryRunning = false
        slowLatencyMs = nil
        fastCandidatesForIntersection = []

        let ast = QueryParser.parse(queryText)
        parsedAST = ast

        let route = QueryRouter.route(
            ast: ast,
            includeContentSearch: includeContentSearch,
            isFastIndexAvailable: isFastIndexAvailable
        )
        activeRoute = route

        switch route {
        case .empty:
            results = []
            selectedResultID = nil
            selectedDetailMetadata = nil
            fastLatencyMs = 0

        case .fastOnly:
            runFastSearchAsync(ast: ast, generation: currentGen, limit: 250) { [weak self] response in
                guard let self else { return }
                self.fastLatencyMs = response.elapsedMilliseconds
                self.results = response.items
                self.selectedResultID = response.items.first?.id
            }

        case .fastPrimary(let runSlowSupplement, let spotlightQuery):
            runFastSearchAsync(ast: ast, generation: currentGen, limit: 250) { [weak self] response in
                guard let self else { return }
                self.fastLatencyMs = response.elapsedMilliseconds
                self.results = response.items
                self.selectedResultID = response.items.first?.id

                if runSlowSupplement, let spotlightQuery {
                    self.launchSlowQuery(
                        predicate: spotlightQuery,
                        generation: currentGen,
                        isIntersection: false
                    )
                }
            }

        case .slowOnly(let spotlightQuery):
            fastLatencyMs = 0
            results = []
            selectedResultID = nil
            let meetsMin = isFastIndexAvailable
                ? SpotlightPredicateCompiler.meetsSlowMinimumLength(ast: ast)
                : SpotlightPredicateCompiler.meetsFallbackMinimumLength(ast: ast)
            guard meetsMin else { return }
            launchSlowQuery(
                predicate: spotlightQuery,
                generation: currentGen,
                isIntersection: false
            )

        case .dualIntersection(let spotlightQuery):
            let fastOnlyAST = QueryAST(rawQuery: ast.rawQuery, keywords: ast.keywords, filters: ast.fastFilters)
            runFastSearchAsync(ast: fastOnlyAST, generation: currentGen, limit: 2000) { [weak self] response in
                guard let self else { return }
                self.fastLatencyMs = response.elapsedMilliseconds
                self.fastCandidatesForIntersection = response.items
                self.results = []
                self.selectedResultID = nil

                guard !response.items.isEmpty, SpotlightPredicateCompiler.meetsSlowMinimumLength(ast: ast) else {
                    return
                }
                self.launchSlowQuery(
                    predicate: spotlightQuery,
                    generation: currentGen,
                    isIntersection: true
                )
            }
        }
    }

    private func runFastSearchAsync(
        ast: QueryAST,
        generation: UInt64,
        limit: Int,
        onComplete: @escaping @MainActor (FastSearchResponse) -> Void
    ) {
        let engine = fastEngine
        let genLock = generationLock

        fastSearchQueue.async {
            let isCancelled: @Sendable () -> Bool = {
                genLock.withLock { $0 != generation }
            }
            if isCancelled() { return }
            let response = engine.search(ast: ast, limit: limit, isCancelled: isCancelled)
            if isCancelled() { return }
            Task { @MainActor in
                guard self.queryGeneration == generation else { return }
                onComplete(response)
            }
        }
    }

    private func launchSlowQuery(
        predicate: String,
        generation: UInt64,
        isIntersection: Bool
    ) {
        isSlowQueryRunning = true

        slowEngine.executeQuery(
            spotlightPredicate: predicate,
            scopes: [],
            debounceMilliseconds: debounceMilliseconds,
            maxCount: 350,
            onBatch: { [weak self] batch in
                Task { @MainActor [weak self] in
                    guard let self, self.queryGeneration == generation else { return }
                    if isIntersection {
                        self.results = ResultMergerRanker.intersect(
                            fastCandidates: self.fastCandidatesForIntersection,
                            slowResults: batch,
                            existingIntersection: self.results
                        )
                    } else {
                        self.results = ResultMergerRanker.mergeStreaming(
                            existing: self.results,
                            incomingSlowBatch: batch
                        )
                    }
                    if self.selectedResultID == nil {
                        self.selectedResultID = self.results.first?.id
                    }
                }
            },
            onComplete: { [weak self] elapsedMs in
                Task { @MainActor [weak self] in
                    guard let self, self.queryGeneration == generation else { return }
                    self.isSlowQueryRunning = false
                    self.slowLatencyMs = elapsedMs
                }
            }
        )
    }

    // MARK: - Lazy Hydration (Per-Row Isolated to Avoid Full-List Re-render)

    public func cachedMetadata(for normalizedPath: String) -> RichFileMetadata? {
        hydrator.cachedMetadata(for: normalizedPath)
    }

    public func hydrateMetadata(for normalizedPath: String) async -> RichFileMetadata {
        await hydrator.hydrate(for: normalizedPath)
    }

    public func hydrateSelectedDetail(_ item: SearchResultItem) async {
        var terms = parsedAST.keywords
        for filter in parsedAST.filters {
            if case .content(let c) = filter {
                terms.append(c)
            }
        }
        let meta = await hydrator.hydrateWithSnippet(for: item.normalizedPath, highlightTerms: terms)
        if selectedResult?.id == item.id {
            selectedDetailMetadata = meta
        }
    }

    // MARK: - Keyboard Navigation & File Actions

    public func selectNext() {
        guard !results.isEmpty else { return }
        guard let currentID = selectedResultID,
              let idx = results.firstIndex(where: { $0.id == currentID }) else {
            selectedResultID = results.first?.id
            return
        }
        let nextIndex = min(results.count - 1, idx + 1)
        selectedResultID = results[nextIndex].id
    }

    public func selectPrevious() {
        guard !results.isEmpty else { return }
        guard let currentID = selectedResultID,
              let idx = results.firstIndex(where: { $0.id == currentID }) else {
            selectedResultID = results.first?.id
            return
        }
        let prevIndex = max(0, idx - 1)
        selectedResultID = results[prevIndex].id
    }

    public func openItem(_ item: SearchResultItem, revealInFinder: Bool = false) {
        if revealInFinder {
            NSWorkspace.shared.activateFileViewerSelecting([item.url])
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    public func copyPath(of item: SearchResultItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(item.normalizedPath, forType: .string)
    }

    public func copyName(of item: SearchResultItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(item.name, forType: .string)
    }

    private func observeAppActivation() {
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshPermissionStatus()
            }
        }
    }
}
