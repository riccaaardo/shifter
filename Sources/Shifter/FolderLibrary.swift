import Foundation

struct TrashedEntry {
    let originalURL: URL
    let trashedURL: URL
    let item: MediaItem
}

protocol FolderLibraryDelegate: AnyObject {
    func folderLibraryDidUpdate(_ library: FolderLibrary, reason: FolderUpdateReason)
}

enum FolderUpdateReason {
    case opened
    case navigated
    case trashed(TrashedEntry)
    case restored(MediaItem)
    case externalChange
}

final class FolderLibrary {
    weak var delegate: FolderLibraryDelegate?

    private(set) var items: [MediaItem] = []
    private(set) var currentIndex: Int = -1
    private(set) var directoryURL: URL?
    private(set) var isCustomSelection: Bool = false

    private var undoStack: [TrashedEntry] = []
    private var directoryWatcher: DispatchSourceFileSystemObject?
    private var watchedFileDescriptor: Int32 = -1
    private var pendingRefreshWorkItem: DispatchWorkItem?
    private var ignoreWatcherUntil: Date = .distantPast

    var currentItem: MediaItem? {
        guard currentIndex >= 0 && currentIndex < items.count else { return nil }
        return items[currentIndex]
    }

    var count: Int { items.count }
    var isEmpty: Bool { items.isEmpty }
    var canUndoTrash: Bool { !undoStack.isEmpty }

    deinit {
        stopWatchingDirectory()
    }

    func open(urls: [URL]) {
        let validURLs = urls.map { $0.standardizedFileURL }
        guard !validURLs.isEmpty else { return }

        if validURLs.count == 1 {
            let target = validURLs[0]
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir) else {
                return
            }

            if isDir.boolValue {
                loadDirectory(target, selecting: nil)
            } else {
                let parent = target.deletingLastPathComponent().standardizedFileURL
                loadDirectory(parent, selecting: target)
            }
        } else {
            // Multiple explicitly selected items: browse the selection (or folder if a folder was included)
            stopWatchingDirectory()
            isCustomSelection = true
            directoryURL = validURLs.first?.deletingLastPathComponent().standardizedFileURL

            let mediaItems = validURLs
                .compactMap { MediaItem.from(url: $0) }
                .sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }

            items = mediaItems
            currentIndex = items.isEmpty ? -1 : 0
            delegate?.folderLibraryDidUpdate(self, reason: .opened)
        }
    }

    private func loadDirectory(_ dir: URL, selecting targetURL: URL?) {
        isCustomSelection = false
        directoryURL = dir
        let scanned = scanDirectory(dir, includeHiddenURL: targetURL)
        items = scanned

        if let targetURL = targetURL?.standardizedFileURL {
            if let idx = items.firstIndex(where: { $0.url == targetURL }) {
                currentIndex = idx
            } else {
                let resolvedTarget = targetURL.resolvingSymlinksInPath()
                if let idx = items.firstIndex(where: { $0.url.resolvingSymlinksInPath() == resolvedTarget }) {
                    currentIndex = idx
                } else if let directItem = MediaItem.from(url: targetURL) {
                    items.insert(directItem, at: 0)
                    currentIndex = 0
                } else {
                    currentIndex = items.isEmpty ? -1 : 0
                }
            }
        } else {
            currentIndex = items.isEmpty ? -1 : 0
        }

        startWatchingDirectory(dir)
        delegate?.folderLibraryDidUpdate(self, reason: .opened)
    }

    private func scanDirectory(_ dir: URL, includeHiddenURL: URL?) -> [MediaItem] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isHiddenKey, .isSymbolicLinkKey]

        guard let contents = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]
        ) else {
            return []
        }

        let targetStandardized = includeHiddenURL?.standardizedFileURL
        var result: [MediaItem] = []
        result.reserveCapacity(contents.count)

        for url in contents {
            let stdURL = url.standardizedFileURL
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isHidden = values?.isHidden ?? url.lastPathComponent.hasPrefix(".")
            if isHidden && stdURL != targetStandardized {
                continue
            }
            if let isRegular = values?.isRegularFile, !isRegular {
                // Allow symlinks pointing to regular files
                if values?.isSymbolicLink != true {
                    continue
                }
            }
            if let item = MediaItem.from(url: stdURL) {
                result.append(item)
            }
        }

        result.sort { lhs, rhs in
            let cmp = lhs.fileName.localizedStandardCompare(rhs.fileName)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return lhs.url.path < rhs.url.path
        }

        return result
    }

    // MARK: - Navigation

    @discardableResult
    func select(index: Int) -> Bool {
        guard !items.isEmpty else { return false }
        let clamped = max(0, min(index, items.count - 1))
        guard clamped != currentIndex else { return false }
        currentIndex = clamped
        delegate?.folderLibraryDidUpdate(self, reason: .navigated)
        return true
    }

    @discardableResult
    func goNext(wrap: Bool = true) -> Bool {
        guard items.count > 1 else { return false }
        if currentIndex + 1 < items.count {
            currentIndex += 1
        } else if wrap {
            currentIndex = 0
        } else {
            return false
        }
        delegate?.folderLibraryDidUpdate(self, reason: .navigated)
        return true
    }

    @discardableResult
    func goPrevious(wrap: Bool = true) -> Bool {
        guard items.count > 1 else { return false }
        if currentIndex - 1 >= 0 {
            currentIndex -= 1
        } else if wrap {
            currentIndex = items.count - 1
        } else {
            return false
        }
        delegate?.folderLibraryDidUpdate(self, reason: .navigated)
        return true
    }

    @discardableResult
    func goFirst() -> Bool {
        select(index: 0)
    }

    @discardableResult
    func goLast() -> Bool {
        select(index: items.count - 1)
    }

    func neighbors(ahead: Int = 2, behind: Int = 1) -> [MediaItem] {
        guard items.count > 1, currentIndex >= 0 else { return [] }
        var result: [MediaItem] = []
        var seen: Set<Int> = [currentIndex]

        for offset in 1...max(ahead, 1) {
            if offset <= ahead {
                let idx = (currentIndex + offset) % items.count
                if seen.insert(idx).inserted {
                    result.append(items[idx])
                }
            }
        }
        for offset in 1...max(behind, 1) {
            if offset <= behind {
                let idx = (currentIndex - offset + items.count) % items.count
                if seen.insert(idx).inserted {
                    result.append(items[idx])
                }
            }
        }
        return result
    }

    // MARK: - Trash & Undo

    @discardableResult
    func trashCurrentItem() -> Result<TrashedEntry, Error> {
        guard let item = currentItem else {
            return .failure(NSError(domain: "Shifter", code: 1, userInfo: [NSLocalizedDescriptionKey: "Nessun file selezionato"]))
        }

        ignoreWatcherUntil = Date().addingTimeInterval(0.6)

        var trashedNSURL: NSURL?
        do {
            try FileManager.default.trashItem(at: item.url, resultingItemURL: &trashedNSURL)
            let trashedURL = (trashedNSURL as URL?) ?? item.url
            let entry = TrashedEntry(originalURL: item.url, trashedURL: trashedURL, item: item)
            undoStack.append(entry)

            items.remove(at: currentIndex)
            if items.isEmpty {
                currentIndex = -1
            } else if currentIndex >= items.count {
                currentIndex = items.count - 1
            }

            delegate?.folderLibraryDidUpdate(self, reason: .trashed(entry))
            return .success(entry)
        } catch {
            return .failure(error)
        }
    }

    @discardableResult
    func undoLastTrash() -> Result<MediaItem, Error> {
        guard let entry = undoStack.popLast() else {
            return .failure(NSError(domain: "Shifter", code: 2, userInfo: [NSLocalizedDescriptionKey: "Nulla da annullare"]))
        }

        ignoreWatcherUntil = Date().addingTimeInterval(0.6)

        do {
            try FileManager.default.moveItem(at: entry.trashedURL, to: entry.originalURL)
            if !items.contains(entry.item) {
                items.append(entry.item)
                items.sort {
                    $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending
                }
            }
            if let idx = items.firstIndex(of: entry.item) {
                currentIndex = idx
            }
            delegate?.folderLibraryDidUpdate(self, reason: .restored(entry.item))
            return .success(entry.item)
        } catch {
            return .failure(error)
        }
    }

    // MARK: - Live Folder Watching (Finder sync)

    private func startWatchingDirectory(_ dir: URL) {
        stopWatchingDirectory()

        let fd = Darwin.open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        watchedFileDescriptor = fd

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .extend],
            queue: DispatchQueue.main
        )

        source.setEventHandler { [weak self] in
            self?.scheduleExternalRefresh()
        }

        source.setCancelHandler { [weak self] in
            if let fd = self?.watchedFileDescriptor, fd >= 0 {
                Darwin.close(fd)
                self?.watchedFileDescriptor = -1
            }
        }

        directoryWatcher = source
        source.resume()
    }

    private func stopWatchingDirectory() {
        pendingRefreshWorkItem?.cancel()
        pendingRefreshWorkItem = nil
        directoryWatcher?.cancel()
        directoryWatcher = nil
    }

    private func scheduleExternalRefresh() {
        if Date() < ignoreWatcherUntil {
            return
        }
        pendingRefreshWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.refreshFromDisk()
        }
        pendingRefreshWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    func refreshFromDisk(selecting targetURL: URL? = nil) {
        guard !isCustomSelection, let dir = directoryURL else { return }
        let previousItem = currentItem
        let previousIndex = currentIndex

        let newItems = scanDirectory(dir, includeHiddenURL: targetURL ?? previousItem?.url)
        if newItems == items && targetURL == nil {
            return
        }

        items = newItems
        if items.isEmpty {
            currentIndex = -1
        } else if let target = targetURL?.standardizedFileURL,
                  let idx = items.firstIndex(where: { $0.url == target }) {
            currentIndex = idx
        } else if let prev = previousItem, let sameIdx = items.firstIndex(of: prev) {
            currentIndex = sameIdx
        } else {
            currentIndex = min(max(previousIndex, 0), items.count - 1)
        }

        delegate?.folderLibraryDidUpdate(self, reason: .externalChange)
    }

    func suppressWatcherBriefly(seconds: TimeInterval = 0.6) {
        ignoreWatcherUntil = Date().addingTimeInterval(seconds)
    }
}
