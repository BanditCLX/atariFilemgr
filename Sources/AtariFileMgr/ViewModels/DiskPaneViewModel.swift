// DiskPaneViewModel.swift — AtariFileMgr
// ViewModel for the right pane: browsing the open Atari ST disk image.

import Foundation
import SwiftUI

@MainActor
final class DiskPaneViewModel: ObservableObject {

    // MARK: - Published state

    @Published var entries: [GEMDOSEntry] = []
    @Published var compressionInfoByID: [UUID: AtariPackedInfo] = [:]
    @Published var selectedEntries: Set<GEMDOSEntry> = [] {
        didSet {
            updateSelectedEntryClusters()
        }
    }
    @Published var selectedEntryClusters: Set<UInt16> = []
    @Published var hoveredEntry: GEMDOSEntry? = nil
    @Published var currentCluster: UInt16 = 0  // 0 = root directory
    @Published var breadcrumbs: [(name: String, cluster: UInt16)] = [("/ (root)", 0)]
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
    @Published var sortColumn: SortColumn = .name
    @Published var sortAscending: Bool = true

    // MARK: - Dependency

    private weak var appVM: AppViewModel?
    private var compressionScanTask: Task<Void, Never>?

    enum SortColumn { case name, size, date, attr }

    // MARK: - Init

    init(appViewModel: AppViewModel) {
        self.appVM = appViewModel
    }

    // MARK: - Filesystem access

    private var fs: GEMDOSFilesystem? { appVM?.filesystem }

    // MARK: - Navigation

    func navigateTo(entry: GEMDOSEntry) {
        guard entry.isDirectory else { return }
        breadcrumbs.append((entry.displayName, entry.startCluster))
        currentCluster = entry.startCluster
        refresh()
    }

    func navigateToRoot() {
        breadcrumbs = [("/ (root)", 0)]
        currentCluster = 0
        refresh()
    }

    func navigateToBreadcrumb(index: Int) {
        guard index < breadcrumbs.count else { return }
        breadcrumbs = Array(breadcrumbs.prefix(index + 1))
        currentCluster = breadcrumbs[index].cluster
        refresh()
    }

    func goUp() {
        guard breadcrumbs.count > 1 else { return }
        breadcrumbs.removeLast()
        currentCluster = breadcrumbs.last?.cluster ?? 0
        refresh()
    }

    // MARK: - Refresh

    func refresh() {
        compressionScanTask?.cancel()
        guard let fs else {
            entries = []
            compressionInfoByID = [:]
            return
        }
        isLoading = true
        Task {
            do {
                let raw: [GEMDOSEntry]
                if currentCluster == 0 {
                    raw = try fs.listRootDirectory()
                } else {
                    raw = try fs.listDirectory(cluster: currentCluster)
                }
                let sorted = sort(raw)
                self.entries = sorted
                self.compressionInfoByID = [:]
                self.isLoading = false
                self.scanCompressionFormats(for: sorted, in: fs)
            } catch {
                self.errorMessage = error.localizedDescription
                self.isLoading = false
            }
        }
    }

    private func scanCompressionFormats(for items: [GEMDOSEntry], in fs: GEMDOSFilesystem) {
        compressionScanTask?.cancel()
        guard !fs.isNonDOSDisk else { return }
        compressionScanTask = Task {
            // Read file payloads on MainActor (GEMDOSFilesystem is not Sendable) and inspect off-thread.
            var filePayloads: [(UUID, Data)] = []
            var dirEntries: [GEMDOSEntry] = []

            for entry in items {
                if Task.isCancelled { return }
                if entry.isDirectory {
                    dirEntries.append(entry)
                } else if entry.fileSize > 0 && entry.fileSize <= 16 * 1024 * 1024 {
                    if let data = try? fs.readFile(entry) {
                        filePayloads.append((entry.id, data))
                    }
                }
            }

            let scannedFiles: [UUID: AtariPackedInfo] = await Task.detached(priority: .utility) {
                var results: [UUID: AtariPackedInfo] = [:]
                for (id, data) in filePayloads {
                    if Task.isCancelled { break }
                    if let info = RGPackService.shared.inspect(data: data),
                       info.kind == .packer || info.kind == .protection || info.kind == .archive {
                        results[id] = info
                    }
                }
                return results
            }.value

            if Task.isCancelled { return }
            self.compressionInfoByID = scannedFiles

            // Second pass: scan subdirectories for packed/archive contents
            let maxCluster = fs.effectiveClusterCount + 2
            for dir in dirEntries {
                if Task.isCancelled { return }
                guard dir.startCluster >= 2, Int(dir.startCluster) < maxCluster else { continue }
                guard let allFiles = try? fs.listAllFilesRecursively(inDirectoryCluster: dir.startCluster, currentPath: "") else {
                    continue
                }
                var payloads: [(String, Data)] = []
                for (path, fileEntry) in allFiles where fileEntry.fileSize > 0 && fileEntry.fileSize <= 16 * 1024 * 1024 {
                    if let data = try? fs.readFile(fileEntry) {
                        payloads.append((path, data))
                    }
                }
                if payloads.isEmpty { continue }

                let summary: [String] = await Task.detached(priority: .utility) {
                    var found: [String] = []
                    for (path, data) in payloads {
                        if Task.isCancelled { break }
                        if let info = RGPackService.shared.inspect(data: data),
                           info.kind == .packer || info.kind == .protection || info.kind == .archive {
                            found.append("\(path) (\(info.displayName))")
                        }
                    }
                    return found
                }.value

                if Task.isCancelled { return }
                if !summary.isEmpty {
                    self.compressionInfoByID[dir.id] = AtariPackedInfo(
                        id: "dir",
                        family: "directory",
                        version: nil,
                        displayName: "Contains \(summary.count) packed item\(summary.count == 1 ? "" : "s")",
                        shortBadge: "\(summary.count) PACKED",
                        kind: .directorySummary,
                        isExecutable: false,
                        packedSize: nil,
                        unpackedSize: nil,
                        members: [],
                        summaryItems: summary
                    )
                }
            }
        }
    }

    // MARK: - Sorting

    func sort(_ items: [GEMDOSEntry]) -> [GEMDOSEntry] {
        items.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            let result: Bool
            switch sortColumn {
            case .name: result = a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
            case .size: result = a.fileSize < b.fileSize
            case .date: result = a.fatDate < b.fatDate || (a.fatDate == b.fatDate && a.fatTime < b.fatTime)
            case .attr: result = a.attributes.rawValue < b.attributes.rawValue
            }
            return sortAscending ? result : !result
        }
    }

    func setSort(_ column: SortColumn) {
        if sortColumn == column {
            sortAscending.toggle()
        } else {
            sortColumn = column
            sortAscending = true
        }
        entries = sort(entries)
    }

    // MARK: - File operations

    /// Import a local file or directory into the current disk directory.
    func importFile(url: URL) async throws {
        try await importFile(url: url, intoCluster: currentCluster)
    }

    /// Import a local file or directory (recursively) into a specific directory cluster.
    func importFile(url: URL, intoCluster cluster: UInt16) async throws {
        guard let fs else { return }
        
        let keys: Set<URLResourceKey> = [.isDirectoryKey]
        let values = try url.resourceValues(forKeys: keys)
        let isDir = values.isDirectory ?? false
        let name = Filename83.sanitise(url.lastPathComponent)
        
        // ── Overwrite Check ──
        let existing = try (cluster == 0 ? fs.listRootDirectory() : fs.listDirectory(cluster: cluster))
        if let duplicate = existing.first(where: { $0.displayName.uppercased() == name.uppercased() }) {
            let shouldOverwrite = await OverwriteDialog.ask(fileName: name)
            if !shouldOverwrite { return }
            // Delete the duplicate first before writing
            try fs.delete(duplicate)
        }
        
        if isDir {
            // 1. Create directory on disk
            let subEntry = try fs.createDirectory(name: name, inDirectoryCluster: cluster)
            // 2. Read local directory contents
            let localContents = try FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
            // 3. Recursively import local sub-items
            for subURL in localContents {
                try await importFile(url: subURL, intoCluster: subEntry.startCluster)
            }
        } else {
            // Standard file import
            let data = try Data(contentsOf: url)
            try fs.writeFile(name: name, data: data, inDirectoryCluster: cluster)
        }
        appVM?.isDirty = true
    }

    /// Import multiple local files or directories into the current directory.
    func importFiles(urls: [URL]) {
        importFiles(urls: urls, intoCluster: currentCluster)
    }

    /// Import multiple local files or directories into a specific directory cluster.
    func importFiles(urls: [URL], intoCluster cluster: UInt16) {
        Task {
            isLoading = true
            do {
                for url in urls {
                    try await importFile(url: url, intoCluster: cluster)
                }
                self.refresh()
            } catch {
                self.errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }

    /// Move a disk entry into a different directory cluster.
    func moveEntry(_ entry: GEMDOSEntry, intoCluster destCluster: UInt16) {
        guard let fs else { return }
        // Don't move into itself or its own cluster
        guard entry.startCluster != destCluster else { return }
        Task {
            do {
                if entry.isDirectory {
                    // For directory, we move by updating its directory entry (moving dir not fully supported,
                    // but we can recreate or if fs layer supports rename/move. Here we recreate or fail)
                    // Let's call copy-move or directory move. Since it's a directory, move requires rewriting its parent dir.
                    // Actually, moving files within a FAT12 directory is simple: we change its directory entry position!
                    // Let's implement moving entry: GEMDOSFilesystem has no move method, but we can do readFile/writeFile.
                    // Wait, we can copyFile/delete for files. Since it's simple:
                    // standard copyFile for folders is recursive, let's see.
                    // To keep it simple and robust, let's do file move:
                    let subDirEntry = try fs.createDirectory(name: entry.displayName, inDirectoryCluster: destCluster)
                    try await moveDirectoryContents(fromCluster: entry.startCluster, toCluster: subDirEntry.startCluster)
                    try fs.delete(entry)
                } else {
                    let data = try fs.readFile(entry)
                    try fs.writeFile(name: entry.displayName, data: data, inDirectoryCluster: destCluster)
                    try fs.delete(entry)
                }
                appVM?.isDirty = true
                self.refresh()
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private func moveDirectoryContents(fromCluster srcCluster: UInt16, toCluster destCluster: UInt16, visited: Set<UInt16> = []) async throws {
        guard let fs = fs, !fs.isNonDOSDisk, srcCluster >= 2, !visited.contains(srcCluster), visited.count < 32 else { return }
        var nextVisited = visited
        nextVisited.insert(srcCluster)
        let subEntries = try fs.listDirectory(cluster: srcCluster)
        for entry in subEntries {
            if entry.isDirectory {
                guard entry.startCluster >= 2, !nextVisited.contains(entry.startCluster) else { continue }
                let subDirEntry = try fs.createDirectory(name: entry.displayName, inDirectoryCluster: destCluster)
                try await moveDirectoryContents(fromCluster: entry.startCluster, toCluster: subDirEntry.startCluster, visited: nextVisited)
                try fs.delete(entry)
            } else {
                let data = try fs.readFile(entry)
                try fs.writeFile(name: entry.displayName, data: data, inDirectoryCluster: destCluster)
                try fs.delete(entry)
            }
        }
    }

    /// Extract a disk entry (file or folder recursively) to a local directory URL.
    func extractEntry(_ entry: GEMDOSEntry, to destDir: URL) async throws {
        guard let fs else { return }
        let destURL = destDir.appendingPathComponent(entry.displayName)
        
        // ── Overwrite Check ──
        if FileManager.default.fileExists(atPath: destURL.path) {
            let shouldOverwrite = await OverwriteDialog.ask(fileName: entry.displayName)
            if !shouldOverwrite { return }
            // Delete existing file/directory on host
            try FileManager.default.removeItem(at: destURL)
        }
        
        if entry.isDirectory {
            // 1. Create local directory
            try FileManager.default.createDirectory(at: destURL, withIntermediateDirectories: true)
            // 2. Read sub-entries from disk and recursively extract them
            let subEntries = try fs.listDirectory(cluster: entry.startCluster)
            for sub in subEntries {
                try await extractEntry(sub, to: destURL)
            }
        } else {
            let data = try getFileDataForExport(entry)
            try data.write(to: destURL)
        }
    }

    /// Prepare a temporary local URL for dragging a disk entry out of the app.
    func prepareDragURL(for entry: GEMDOSEntry) -> URL? {
        guard self.fs != nil else { return nil }
        do {
            let tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent(entry.id.uuidString)
            // Clean up previous if exists
            try? FileManager.default.removeItem(at: tempDir)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            
            let tempURL = tempDir.appendingPathComponent(entry.displayName)
            
            if entry.isDirectory {
                try FileManager.default.createDirectory(at: tempURL, withIntermediateDirectories: true)
                try exportDirectory(entry, to: tempURL)
            } else {
                let data = try getFileDataForExport(entry)
                try data.write(to: tempURL)
            }
            return tempURL
        } catch {
            print("Failed to prepare drag URL: \(error)")
            return nil
        }
    }

    /// Prepare multiple temporary local URLs for dragging multiple disk entries out of the app.
    func prepareDragURLs(for entries: [GEMDOSEntry]) -> [URL] {
        var urls: [URL] = []
        for entry in entries {
            if let url = prepareDragURL(for: entry) {
                urls.append(url)
            }
        }
        return urls
    }

    private func getFileDataForExport(_ entry: GEMDOSEntry) throws -> Data {
        guard let fs else { throw NSError(domain: "AtariFileMgr", code: 1, userInfo: [NSLocalizedDescriptionKey: "No filesystem"]) }
        let data = try fs.readFile(entry)
        if let unpacked = RGPackService.shared.unpackIfPacked(data: data) {
            return unpacked.data
        }
        return data
    }

    /// Recursively export a directory entry from the GEMDOS filesystem to a local URL.
    private func exportDirectory(_ entry: GEMDOSEntry, to localDir: URL, visited: Set<UInt16> = []) throws {
        guard let fs, !fs.isNonDOSDisk, entry.startCluster >= 2, !visited.contains(entry.startCluster), visited.count < 32 else { return }
        var nextVisited = visited
        nextVisited.insert(entry.startCluster)
        let subEntries = try fs.listDirectory(cluster: entry.startCluster)
        for sub in subEntries {
            let destURL = localDir.appendingPathComponent(sub.displayName)
            if sub.isDirectory {
                try FileManager.default.createDirectory(at: destURL, withIntermediateDirectories: true)
                try exportDirectory(sub, to: destURL, visited: nextVisited)
            } else {
                let data = try getFileDataForExport(sub)
                try data.write(to: destURL)
            }
        }
    }

    /// Delete selected entries.
    func deleteSelected() {
        guard let fs else { return }
        let toDelete = selectedEntries
        Task {
            do {
                for entry in toDelete {
                    try fs.delete(entry)
                }
                selectedEntries.removeAll()
                appVM?.isDirty = true
                self.refresh()
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    /// Rename an entry.
    func rename(_ entry: GEMDOSEntry, to newName: String) {
        guard let fs else { return }
        Task {
            do {
                try fs.rename(entry, to: newName)
                appVM?.isDirty = true
                self.refresh()
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    /// Create a new directory.
    func createDirectory(name: String) {
        guard let fs else { return }
        Task {
            do {
                try fs.createDirectory(name: name, inDirectoryCluster: currentCluster)
                appVM?.isDirty = true
                self.refresh()
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Deleted Files Recovery

    @Published var deletedFiles: [(path: String, entry: GEMDOSEntry)] = []
    @Published var isScanningDeleted: Bool = false

    func scanForDeletedFiles() {
        guard let fs else {
            deletedFiles = []
            return
        }
        isScanningDeleted = true
        Task {
            do {
                let found = try fs.listDeletedFiles()
                await MainActor.run {
                    self.deletedFiles = found
                    self.isScanningDeleted = false
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = "Failed to scan for deleted files: \(error.localizedDescription)"
                    self.isScanningDeleted = false
                }
            }
        }
    }

    func recoverFile(_ entry: GEMDOSEntry, suggestedName: String) {
        guard let fs else { return }
        isLoading = true
        Task {
            do {
                let data = try fs.recoverDeletedFile(entry)
                await MainActor.run {
                    self.isLoading = false
                    SavePanel.showGenericSave(suggestedName: suggestedName, title: "Recover File") { url in
                        guard let url = url else { return }
                        do {
                            try data.write(to: url)
                        } catch {
                            self.errorMessage = "Failed to save recovered file: \(error.localizedDescription)"
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    self.isLoading = false
                    self.errorMessage = "Failed to recover file: \(error.localizedDescription)"
                }
            }
        }
    }

    func updateSelectedEntryClusters() {
        guard let fs = fs else {
            selectedEntryClusters = []
            return
        }
        if let selected = selectedEntries.first {
            let chain = fs.getClusterChain(for: selected, isDeleted: false)
            selectedEntryClusters = Set(chain)
        } else {
            selectedEntryClusters = []
        }
    }

    func setOEMName(_ name: String) {
        guard let fs else { return }
        do {
            try fs.setOEMName(name)
            appVM?.isDirty = true
            objectWillChange.send()
        } catch {
            self.errorMessage = "Failed to set OEM ID: \(error.localizedDescription)"
        }
    }

    func makeBootable() {
        guard let fs else { return }
        do {
            try fs.makeBootable()
            appVM?.isDirty = true
            objectWillChange.send()
        } catch {
            self.errorMessage = "Failed to make bootable: \(error.localizedDescription)"
        }
    }

    func installStandardBootCode() {
        guard let fs else { return }
        do {
            try fs.installStandardBootCode()
            appVM?.isDirty = true
            objectWillChange.send()
        } catch {
            self.errorMessage = "Failed to write bootloader: \(error.localizedDescription)"
        }
    }

    // MARK: - Cluster mapping & Editor launch

    func findEntry(forCluster targetCluster: UInt16) -> (entry: GEMDOSEntry, isDeleted: Bool)? {
        guard let fs = fs, !fs.isNonDOSDisk else { return nil }
        // 1. Scan active files recursively starting at root
        var visited: Set<UInt16> = []
        if let active = try? findEntryInDirectory(cluster: 0, targetCluster: targetCluster, visited: &visited, depth: 0) {
            return (active, false)
        }
        // 2. Scan deleted files
        if let deletedList = try? fs.listDeletedFiles() {
            for (_, entry) in deletedList {
                let chain = fs.getClusterChain(for: entry, isDeleted: true)
                if chain.contains(targetCluster) {
                    return (entry, true)
                }
            }
        }
        return nil
    }
    
    private func findEntryInDirectory(
        cluster: UInt16,
        targetCluster: UInt16,
        visited: inout Set<UInt16>,
        depth: Int
    ) throws -> GEMDOSEntry? {
        guard let fs = fs, !fs.isNonDOSDisk, depth < 32 else { return nil }
        if cluster != 0 {
            guard cluster >= 2, Int(cluster) < fs.effectiveClusterCount + 2, visited.insert(cluster).inserted else { return nil }
        } else {
            guard visited.insert(0).inserted else { return nil }
        }

        let entries = try (cluster == 0 ? fs.listRootDirectory() : fs.listDirectory(cluster: cluster))
        let maxCluster = fs.effectiveClusterCount + 2
        
        for entry in entries {
            if entry.isDirectory {
                let chain = fs.getClusterChain(for: entry, isDeleted: false)
                if chain.contains(targetCluster) {
                    return entry
                }
                if entry.startCluster >= 2, Int(entry.startCluster) < maxCluster, !visited.contains(entry.startCluster) {
                    if let found = try findEntryInDirectory(cluster: entry.startCluster, targetCluster: targetCluster, visited: &visited, depth: depth + 1) {
                        return found
                    }
                }
            } else {
                let chain = fs.getClusterChain(for: entry, isDeleted: false)
                if chain.contains(targetCluster) {
                    return entry
                }
            }
        }
        return nil
    }

    func openClusterFileInHexEditor(cluster: UInt16) {
        guard let fs = fs else { return }
        isLoading = true
        Task {
            if let result = findEntry(forCluster: cluster) {
                do {
                    let data: Data
                    if result.isDeleted {
                        data = try fs.recoverDeletedFile(result.entry)
                    } else if result.entry.isDirectory {
                        data = try fs.readClusterChain(startCluster: result.entry.startCluster)
                    } else {
                        data = try fs.readFile(result.entry)
                    }
                    let filename = result.isDeleted ? "[DELETED] " + result.entry.displayName : result.entry.displayName
                    appVM?.viewHex(name: filename, data: data)
                } catch {
                    self.errorMessage = "Failed to read file: \(error.localizedDescription)"
                }
            }
            isLoading = false
        }
    }

    // MARK: - Disk info helpers

    var diskInfoString: String {
        guard let fs else { return "No disk loaded" }
        let geo = fs.image.geometry
        if fs.isNonDOSDisk {
            return "Non-GEMDOS / Custom Boot · \(geo.description)"
        }
        let freeKB = fs.freeBytes / 1024
        let totalKB = fs.totalBytes / 1024
        let fileCount = entries.filter(\.isFile).count
        let dirCount  = entries.filter(\.isDirectory).count
        return "\(freeKB) KB free of \(totalKB) KB · \(fileCount) files, \(dirCount) dirs · \(geo.description)"
    }
}
