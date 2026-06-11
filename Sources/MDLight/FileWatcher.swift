import Foundation

/// Watches a file for external changes via kqueue. Editors and agents usually
/// save atomically (write temp file, rename over the original), which fires
/// .rename/.delete on the old inode — so the watcher re-arms itself on those
/// events to follow the path, not the inode.
final class FileWatcher {
    private let url: URL
    private let onChange: () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var debounceItem: DispatchWorkItem?
    private var rearmAttempts = 0

    init(url: URL, onChange: @escaping () -> Void) {
        self.url = url
        self.onChange = onChange
        arm()
    }

    deinit {
        debounceItem?.cancel()
        source?.cancel()
    }

    private func arm() {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else {
            // The file can be briefly absent mid-atomic-save; retry a few times.
            rearmAttempts += 1
            if rearmAttempts <= 5 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    self?.arm()
                }
            }
            return
        }
        rearmAttempts = 0

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .extend, .delete, .rename],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let events = source.data
            self.scheduleNotify()
            if events.contains(.delete) || events.contains(.rename) {
                source.cancel()
                self.source = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.arm()
                }
            }
        }
        source.setCancelHandler {
            close(descriptor)
        }
        source.resume()
        self.source = source
    }

    private func scheduleNotify() {
        debounceItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.onChange()
        }
        debounceItem = item
        // Debounce bursts: agents often write a file several times in quick succession.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
    }
}
