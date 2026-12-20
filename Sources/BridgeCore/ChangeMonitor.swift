import Darwin
import Foundation

/// 只追蹤來源登錄檔、啟用清單與本工具的管理紀錄。檔案被原子取代時，改由父目錄通知並重新掛接。
@MainActor
public final class ChangeMonitor {
    private let locations: Locations
    private let changed: @MainActor (Bool, Bool) -> Void
    private var sources: [DispatchSourceFileSystemObject] = []
    private var check: Task<Void, Never>?
    private var snapshot: [Stamp] = []
    private var observingClaude = false

    private struct Stamp: Equatable {
        var inode: UInt64 = 0
        var size: UInt64 = 0
        var modified: Date?
        init(_ url: URL) {
            if let info = try? FileManager.default.attributesOfItem(atPath: url.path) {
                inode = (info[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
                size = (info[.size] as? NSNumber)?.uint64Value ?? 0
                modified = info[.modificationDate] as? Date
            }
        }
    }

    private var paths: [URL] {
        var files = [locations.catalog.appending(path: CatalogWriter.marker)]
        if observingClaude {
            files += [
                locations.claude.appending(path: "settings.json"),
                locations.claude.appending(path: "plugins/installed_plugins.json"),
            ]
        }
        return files
    }

    public init(locations: Locations, changed: @escaping @MainActor (Bool, Bool) -> Void) {
        self.locations = locations
        self.changed = changed
    }
    public func start(watchClaude: Bool) {
        guard sources.isEmpty || watchClaude != observingClaude else { return }
        observingClaude = watchClaude
        snapshot = paths.map(Stamp.init)
        attach()
    }
    public func stop() {
        check?.cancel()
        check = nil
        for item in sources { item.cancel() }
        sources.removeAll()
    }
    private func attach() {
        stop()
        let directories = paths.map { $0.deletingLastPathComponent() }
        for url in Set(paths + directories + [locations.store, locations.codex]) {
            let fd = open(url.path, O_EVTONLY | O_CLOEXEC)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete, .extend, .revoke], queue: .main)
            source.setEventHandler { [weak self] in
                Task { @MainActor in self?.schedule() }
            }
            source.setCancelHandler { close(fd) }
            sources.append(source)
            source.resume()
        }
    }
    private func schedule() {
        guard !sources.isEmpty, check == nil else { return }
        check = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            check = nil
            let next = paths.map(Stamp.init)
            let catalogChanged = next.first != snapshot.first
            let sourceChanged = !next.dropFirst().elementsEqual(snapshot.dropFirst())
            guard sourceChanged || catalogChanged else { return }
            snapshot = next
            attach()
            changed(sourceChanged, catalogChanged)
        }
    }
}
