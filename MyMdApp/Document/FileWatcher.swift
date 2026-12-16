import Foundation

struct FileSignature: Equatable {
    let inode: UInt64
    let size: Int64
    let mtimeSeconds: Int
    let mtimeNanoseconds: Int

    init?(url: URL) {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        inode = UInt64(info.st_ino)
        size = Int64(info.st_size)
        mtimeSeconds = Int(info.st_mtimespec.tv_sec)
        mtimeNanoseconds = Int(info.st_mtimespec.tv_nsec)
    }
}

final class FileWatcher {
    private let url: URL
    var onChange: (() -> Void)?

    private var source: DispatchSourceFileSystemObject?
    private var checkWork: DispatchWorkItem?
    private var retryWork: DispatchWorkItem?
    private var isStopped = false

    init(url: URL) {
        self.url = url
    }

    deinit {
        stop()
    }

    func start() {
        isStopped = false
        checkWork?.cancel()
        retryWork?.cancel()
        stopSource()

        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else {
            scheduleRetry()
            return
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .extend, .attrib, .revoke, .link],
            queue: DispatchQueue.global(qos: .utility)
        )
        source.setEventHandler { [weak self] in
            DispatchQueue.main.async { self?.handleEvent() }
        }
        source.setCancelHandler { close(fd) }
        self.source = source
        source.resume()
    }

    func restart() {
        guard !isStopped else { return }
        start()
    }

    func stop() {
        isStopped = true
        checkWork?.cancel()
        checkWork = nil
        retryWork?.cancel()
        retryWork = nil
        stopSource()
    }

    private func stopSource() {
        if let source {
            self.source = nil
            source.cancel()
        }
    }

    private func handleEvent() {
        guard !isStopped else { return }
        checkWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isStopped else { return }
            self.onChange?()
            self.restart()
        }
        checkWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: work)
    }

    private func scheduleRetry() {
        guard !isStopped else { return }
        retryWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isStopped else { return }
            if FileManager.default.fileExists(atPath: self.url.path) {
                self.start()
                self.handleEvent()
            } else {
                self.scheduleRetry()
            }
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
    }
}
