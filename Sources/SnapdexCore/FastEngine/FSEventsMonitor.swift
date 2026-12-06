import CoreServices
import Foundation

/// Monitors filesystem changes using CoreServices `FSEventStream` and emits
/// normalized changed paths on a dedicated serial dispatch queue.
public final class FSEventsMonitor: @unchecked Sendable {
    private final class HandlerBox: @unchecked Sendable {
        let onEvents: @Sendable ([String]) -> Void
        init(_ onEvents: @escaping @Sendable ([String]) -> Void) {
            self.onEvents = onEvents
        }
    }

    private let queue = DispatchQueue(label: "com.snapdex.fsevents", qos: .utility)
    private var stream: FSEventStreamRef?
    private var handlerBox: HandlerBox?

    public init() {}

    deinit {
        stop()
    }

    public func start(roots: [String], onEvents: @escaping @Sendable ([String]) -> Void) {
        stop()

        let normalizedRoots = roots
            .map { PathNormalizer.normalize($0) }
            .filter { FileManager.default.fileExists(atPath: $0) }
        guard !normalizedRoots.isEmpty else { return }

        let box = HandlerBox(onEvents)
        self.handlerBox = box

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(box).toOpaque(),
            retain: { ptr in
                guard let ptr else { return nil }
                _ = Unmanaged<HandlerBox>.fromOpaque(ptr).retain()
                return UnsafeRawPointer(ptr)
            },
            release: { ptr in
                guard let ptr else { return }
                Unmanaged<HandlerBox>.fromOpaque(ptr).release()
            },
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, info, _, eventPaths, _, _ in
            guard let info else { return }
            let box = Unmanaged<HandlerBox>.fromOpaque(info).takeUnretainedValue()
            let cfArray = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
            guard let rawPaths = cfArray as? [String], !rawPaths.isEmpty else { return }
            let normalized = rawPaths.map { PathNormalizer.normalize($0) }
            box.onEvents(normalized)
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes |
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagNoDefer
        )

        guard let newStream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            normalizedRoots as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.4,
            flags
        ) else {
            return
        }

        self.stream = newStream
        FSEventStreamSetDispatchQueue(newStream, queue)
        FSEventStreamStart(newStream)
    }

    public func stop() {
        guard let activeStream = stream else { return }
        stream = nil
        queue.sync {
            FSEventStreamStop(activeStream)
            FSEventStreamSetDispatchQueue(activeStream, nil)
            FSEventStreamInvalidate(activeStream)
            FSEventStreamRelease(activeStream)
        }
        handlerBox = nil
    }
}
