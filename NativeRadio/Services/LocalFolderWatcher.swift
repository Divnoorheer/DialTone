import CoreServices
import Foundation

enum LocalFolderWatcherError: LocalizedError {
    case couldNotCreateStream
    case couldNotStartStream

    var errorDescription: String? {
        switch self {
        case .couldNotCreateStream: return "macOS could not monitor the selected music folder."
        case .couldNotStartStream: return "macOS could not start monitoring the selected music folder."
        }
    }
}

private final class LocalFolderWatcherCallback: @unchecked Sendable {
    let action: @Sendable () -> Void

    init(action: @escaping @Sendable () -> Void) {
        self.action = action
    }
}

final class LocalFolderWatcher {
    private let folderURL: URL
    private let callback: LocalFolderWatcherCallback
    private let queue = DispatchQueue(label: "com.dialtone.local-folder-events")
    private var stream: FSEventStreamRef?

    init(folderURL: URL, onChange: @escaping @Sendable () -> Void) {
        self.folderURL = folderURL
        callback = LocalFolderWatcherCallback(action: onChange)
    }

    func start() throws {
        guard stream == nil else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(callback).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<LocalFolderWatcherCallback>.fromOpaque(info).takeUnretainedValue().action()
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [folderURL.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.75,
            flags
        ) else {
            throw LocalFolderWatcherError.couldNotCreateStream
        }

        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            self.stream = nil
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            throw LocalFolderWatcherError.couldNotStartStream
        }
    }

    func stop() {
        guard let stream else { return }
        self.stream = nil
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    deinit {
        stop()
    }
}
