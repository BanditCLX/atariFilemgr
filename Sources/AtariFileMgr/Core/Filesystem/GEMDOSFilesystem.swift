// GEMDOSFilesystem.swift — AtariFileMgr
// High-level GEMDOS/FAT12 filesystem operations.
//
// This class sits on top of a DiskImage and provides:
//  - Directory listing
//  - File read/write
//  - Directory creation/deletion
//  - File copy, move, rename, delete
//  - Disk info (free space, etc.)
//
// All mutating operations keep both FAT copies in sync.
// The filesystem caches the boot sector, FAT, and does lazy sector reads.

import Foundation

final class GEMDOSFilesystem {

    // MARK: - State

    let image: any DiskImage
    private(set) var bootSector: BootSector
    private var fat: FAT12
    private(set) var isNonDOSDisk: Bool = false

    var effectiveClusterCount: Int {
        let physSectors = image.geometry.totalSectors
        let spc = bootSector.effectiveSectorsPerCluster
        let physClusters = max(0, (physSectors - bootSector.firstDataSector) / spc)
        return min(bootSector.clusterCount, physClusters, 4084)
    }

    // MARK: - Init & Mount

    init(image: any DiskImage) throws {
        self.image = image

        // Read boot sector (logical sector 0)
        let bootData = try image.readSector(0)
        self.bootSector = try BootSector.parse(from: bootData)

        let totalSectors = image.geometry.totalSectors
        let fatStart = max(0, min(bootSector.fatStartSector, totalSectors))
        let fatEnd = max(fatStart, min(fatStart + Int(bootSector.sectorsPerFAT), totalSectors))

        // Read first FAT safely within physical bounds
        var fatBytes: [UInt8] = []
        if fatStart < fatEnd {
            for s in fatStart ..< fatEnd {
                let sector = try image.readSector(s)
                fatBytes.append(contentsOf: sector)
            }
        }
        self.fat = FAT12(bytes: fatBytes, bootSector: bootSector)

        // Detect non-GEMDOS / custom-trackloader disks
        let rootStart = bootSector.rootDirStartSector
        let rootEnd = rootStart + bootSector.rootDirSectorCount
        let bpbInvalid = !bootSector.hasValidBPB
            || rootStart < 1
            || rootEnd > totalSectors
            || effectiveClusterCount <= 0

        if bpbInvalid {
            self.isNonDOSDisk = true
        } else {
            // Sanity-check root directory entries for raw binary garbage
            var rootData = Data()
            for s in rootStart ..< rootEnd {
                rootData.append(try image.readSector(s))
            }
            let maxValidCluster = UInt16(effectiveClusterCount + 2)
            let maxReasonableSize = UInt32(max(image.geometry.totalBytes * 2, 16 * 1024 * 1024))
            var garbageEntries = 0
            let count = rootData.count / GEMDOSDirectory.entrySize
            for i in 0 ..< count {
                let offset = i * GEMDOSDirectory.entrySize
                let firstByte = rootData.readUInt8(at: offset)
                if firstByte == 0x00 { break }
                if firstByte == 0xE5 { continue }

                let attr = rootData.readUInt8(at: offset + 11)
                let attributes = FileAttributes(rawValue: attr)
                if attributes.isVolumeLabel && !attributes.isDirectory { continue }

                let startCluster = rootData.readUInt16LE(at: offset + 26)
                let fileSize = rootData.readUInt32LE(at: offset + 28)
                let hasControlChars = (0..<11).contains { rootData[offset + $0] < 0x20 }
                if hasControlChars && (fileSize > maxReasonableSize || startCluster >= maxValidCluster) {
                    garbageEntries += 1
                }
            }
            self.isNonDOSDisk = garbageEntries > 0
        }
    }

    // MARK: - Disk Info

    var totalBytes: Int    { image.geometry.totalBytes }
    var freeBytes: Int     { isNonDOSDisk ? 0 : fat.freeBytesAvailable }
    var usedBytes: Int     { totalBytes - freeBytes }
    var clusterSize: Int   { bootSector.effectiveSectorsPerCluster * bootSector.effectiveBytesPerSector }

    // MARK: - Directory listing

    /// List all entries in the root directory.
    func listRootDirectory() throws -> [GEMDOSEntry] {
        guard !isNonDOSDisk else { return [] }
        let totalSectors = image.geometry.totalSectors
        let start = max(0, min(bootSector.rootDirStartSector, totalSectors))
        let end = max(start, min(bootSector.rootDirStartSector + bootSector.rootDirSectorCount, totalSectors))
        var data = Data()
        for s in start ..< end {
            data.append(try image.readSector(s))
        }
        return GEMDOSDirectory.parse(data: data,
                                     startSector: start,
                                     bytesPerSector: bootSector.effectiveBytesPerSector)
    }

    /// List entries in a subdirectory given its starting cluster.
    func listDirectory(cluster: UInt16) throws -> [GEMDOSEntry] {
        guard !isNonDOSDisk, cluster >= 2, Int(cluster) < effectiveClusterCount + 2 else { return [] }
        let data = try readClusterChain(startCluster: cluster)
        let firstSector = fat.firstSector(of: cluster)
        return GEMDOSDirectory.parse(data: data,
                                     startSector: firstSector,
                                     bytesPerSector: bootSector.effectiveBytesPerSector)
            .filter { $0.displayName != "." && $0.displayName != ".." }
    }

    // MARK: - File read

    /// Read the entire contents of a file entry.
    func readFile(_ entry: GEMDOSEntry) throws -> Data {
        guard entry.isFile else { throw GEMDOSError.notAFile(entry.displayName) }
        if entry.startCluster < 2 { return Data() }
        let raw = try readClusterChain(startCluster: entry.startCluster)
        // Truncate to actual file size
        return raw.prefix(Int(entry.fileSize))
    }

    /// Read up to `maxLength` bytes from the beginning of the file (reads first cluster only).
    func readFilePrefix(_ entry: GEMDOSEntry, maxLength: Int) throws -> Data {
        guard entry.isFile else { throw GEMDOSError.notAFile(entry.displayName) }
        if entry.startCluster < 2 { return Data() }
        
        let chain = fat.clusterChain(startingAt: entry.startCluster)
        guard let firstCluster = chain.first else { return Data() }
        
        let sectorsPerCluster = Int(bootSector.sectorsPerCluster)
        let firstSector = fat.firstSector(of: firstCluster)
        
        var result = Data()
        for s in firstSector ..< firstSector + sectorsPerCluster {
            result.append(try image.readSector(s))
            if result.count >= maxLength {
                break
            }
        }
        let limit = min(Int(entry.fileSize), maxLength)
        return result.prefix(limit)
    }

    // MARK: - File write (create or overwrite)

    /// Write data as a file named `name83` in the directory at `dirCluster`.
    /// Pass `dirCluster = 0` for the root directory.
    @discardableResult
    func writeFile(name: String, data: Data, inDirectoryCluster dirCluster: UInt16) throws -> GEMDOSEntry {
        let sanitised = Filename83.sanitise(name)
        guard let encoded = Filename83.encode(sanitised) else {
            throw GEMDOSError.invalidName(name)
        }

        // Check for duplicate
        let existing = dirCluster == 0 ? try listRootDirectory() : try listDirectory(cluster: dirCluster)
        if existing.contains(where: { $0.displayName.uppercased() == sanitised.uppercased() }) {
            throw GEMDOSError.fileAlreadyExists(sanitised)
        }

        // Allocate clusters for file data
        let clustersNeeded = max(1, (data.count + clusterSize - 1) / clusterSize)
        let startCluster: UInt16
        if data.isEmpty {
            startCluster = 0
        } else {
            startCluster = try fat.allocate(clusterCount: clustersNeeded)
            try writeClusterChain(data: data, startCluster: startCluster)
        }

        // Build directory entry
        let (fatDate, fatTime) = DateConverter.fatTimestamp(from: Date())
        var entry = GEMDOSEntry(
            id: UUID(),
            name83: Filename83.decode(nameBytes: encoded.name, extBytes: encoded.ext),
            attributes: .archive,
            fatDate: fatDate, fatTime: fatTime,
            startCluster: startCluster,
            fileSize: UInt32(data.count),
            directorySector: 0, directoryOffset: 0
        )

        // Write directory entry
        try appendDirectoryEntry(&entry, dirCluster: dirCluster)

        // Flush FAT
        try flushFAT()

        return entry
    }

    // MARK: - Create directory

    @discardableResult
    func createDirectory(name: String, inDirectoryCluster parentCluster: UInt16) throws -> GEMDOSEntry {
        let sanitised = Filename83.sanitise(name.uppercased())

        // Check duplicate
        let existing = parentCluster == 0 ? try listRootDirectory() : try listDirectory(cluster: parentCluster)
        if existing.contains(where: { $0.displayName.uppercased() == sanitised.uppercased() }) {
            throw GEMDOSError.fileAlreadyExists(sanitised)
        }

        // Allocate one cluster for directory data
        let newCluster = try fat.allocate(clusterCount: 1)
        let sectorSize = Int(bootSector.bytesPerSector)
        let sectorsPerCluster = Int(bootSector.sectorsPerCluster)
        let (fatDate, fatTime) = DateConverter.fatTimestamp(from: Date())

        // Write . and .. entries plus zeroes for the rest
        var dirData = Data()
        dirData.append(GEMDOSDirectory.dotEntry(cluster: newCluster, date: fatDate, time: fatTime))
        dirData.append(GEMDOSDirectory.dotDotEntry(parentCluster: parentCluster, date: fatDate, time: fatTime))
        let totalSize = sectorsPerCluster * sectorSize
        if dirData.count < totalSize {
            dirData.append(Data(repeating: 0x00, count: totalSize - dirData.count))
        }
        try writeClusterChain(data: dirData, startCluster: newCluster)

        // Build and add directory entry
        guard let encoded = Filename83.encode(sanitised) else {
            throw GEMDOSError.invalidName(sanitised)
        }
        var entry = GEMDOSEntry(
            id: UUID(),
            name83: Filename83.decode(nameBytes: encoded.name, extBytes: encoded.ext),
            attributes: .directory,
            fatDate: fatDate, fatTime: fatTime,
            startCluster: newCluster,
            fileSize: 0,
            directorySector: 0, directoryOffset: 0
        )
        try appendDirectoryEntry(&entry, dirCluster: parentCluster)
        try flushFAT()
        return entry
    }

    // MARK: - Delete

    /// Delete a file or empty directory.
    func delete(_ entry: GEMDOSEntry) throws {
        // Mark directory entry as deleted (first byte = 0xE5)
        var sector = try image.readSector(entry.directorySector)
        sector.writeUInt8(0xE5, at: entry.directoryOffset)
        try image.writeSector(entry.directorySector, data: sector)

        // Free clusters
        if entry.startCluster >= 2 {
            fat.freeChain(startingAt: entry.startCluster)
        }
        try flushFAT()
    }

    // MARK: - Rename

    /// Rename an entry in-place (same directory, same cluster).
    func rename(_ entry: GEMDOSEntry, to newName: String) throws {
        let sanitised = Filename83.sanitise(newName)
        guard let encoded = Filename83.encode(sanitised) else {
            throw GEMDOSError.invalidName(newName)
        }
        var sector = try image.readSector(entry.directorySector)
        let off = entry.directoryOffset
        for i in 0..<8 { sector.writeUInt8(encoded.name[i], at: off + i) }
        for i in 0..<3 { sector.writeUInt8(encoded.ext[i],  at: off + 8 + i) }
        try image.writeSector(entry.directorySector, data: sector)
    }

    // MARK: - Copy / Move

    /// Copy `entry` (file) into `destDirCluster`.
    func copyFile(_ entry: GEMDOSEntry, toDirectoryCluster destDirCluster: UInt16) throws {
        let data = try readFile(entry)
        try writeFile(name: entry.displayName, data: data, inDirectoryCluster: destDirCluster)
    }

    /// Move `entry` to `destDirCluster` (copy + delete from source).
    func moveFile(_ entry: GEMDOSEntry, toDirectoryCluster destDirCluster: UInt16) throws {
        try copyFile(entry, toDirectoryCluster: destDirCluster)
        try delete(entry)
    }

    // MARK: - Recursive helper

    /// Recursively find all file entries in a directory (with cycle and depth guards).
    func listAllFilesRecursively(inDirectoryCluster cluster: UInt16, currentPath: String = "") throws -> [(path: String, entry: GEMDOSEntry)] {
        guard !isNonDOSDisk else { return [] }
        var visited: Set<UInt16> = []
        return try listAllFilesRecursively(inDirectoryCluster: cluster, currentPath: currentPath, visitedClusters: &visited, depth: 0)
    }

    private func listAllFilesRecursively(
        inDirectoryCluster cluster: UInt16,
        currentPath: String,
        visitedClusters: inout Set<UInt16>,
        depth: Int
    ) throws -> [(path: String, entry: GEMDOSEntry)] {
        guard depth < 32 else { return [] }
        if cluster != 0 {
            guard cluster >= 2,
                  Int(cluster) < effectiveClusterCount + 2,
                  visitedClusters.insert(cluster).inserted else {
                return []
            }
        } else {
            guard visitedClusters.insert(0).inserted else { return [] }
        }

        let entries = try (cluster == 0 ? listRootDirectory() : listDirectory(cluster: cluster))
        var files: [(path: String, entry: GEMDOSEntry)] = []
        let maxCluster = effectiveClusterCount + 2

        for entry in entries {
            let path = currentPath.isEmpty ? entry.displayName : "\(currentPath)/\(entry.displayName)"
            if entry.isDirectory {
                if entry.displayName != "." && entry.displayName != "..",
                   entry.startCluster >= 2,
                   Int(entry.startCluster) < maxCluster,
                   !visitedClusters.contains(entry.startCluster) {
                    files.append(contentsOf: try listAllFilesRecursively(
                        inDirectoryCluster: entry.startCluster,
                        currentPath: path,
                        visitedClusters: &visitedClusters,
                        depth: depth + 1
                    ))
                }
            } else {
                files.append((path, entry))
            }
        }
        return files
    }

    // MARK: - Cluster I/O helpers

    /// Read the entire cluster chain for a given starting cluster.
    func readClusterChain(startCluster: UInt16) throws -> Data {
        let chain = fat.clusterChain(startingAt: startCluster)
        var result = Data()
        let sectorsPerCluster = bootSector.effectiveSectorsPerCluster
        let totalSectors = image.geometry.totalSectors

        for cluster in chain {
            let firstSector = fat.firstSector(of: cluster)
            guard firstSector >= 0 && firstSector + sectorsPerCluster <= totalSectors else { break }
            for s in firstSector ..< firstSector + sectorsPerCluster {
                result.append(try image.readSector(s))
            }
        }
        return result
    }

    /// Write data into a pre-allocated cluster chain.
    private func writeClusterChain(data: Data, startCluster: UInt16) throws {
        let chain = fat.clusterChain(startingAt: startCluster)
        let sectorSize = Int(bootSector.bytesPerSector)
        let sectorsPerCluster = Int(bootSector.sectorsPerCluster)
        var dataOffset = 0

        for cluster in chain {
            let firstSector = fat.firstSector(of: cluster)
            for s in firstSector ..< firstSector + sectorsPerCluster {
                var sectorData = Data(repeating: 0x00, count: sectorSize)
                let remaining = data.count - dataOffset
                if remaining > 0 {
                    let copyLen = min(sectorSize, remaining)
                    sectorData.replaceSubrange(
                        sectorData.startIndex ..< sectorData.startIndex + copyLen,
                        with: data[data.startIndex + dataOffset ..< data.startIndex + dataOffset + copyLen]
                    )
                    dataOffset += copyLen
                }
                try image.writeSector(s, data: sectorData)
            }
        }
    }

    // MARK: - Directory entry helpers

    /// Append a new directory entry to the root or a subdirectory.
    private func appendDirectoryEntry(_ entry: inout GEMDOSEntry, dirCluster: UInt16) throws {
        let entryData = GEMDOSDirectory.encode(entry)
        let sectorSize = Int(bootSector.bytesPerSector)

        if dirCluster == 0 {
            // Root directory: fixed size, scan for free slot
            for s in bootSector.rootDirStartSector ..< bootSector.rootDirStartSector + bootSector.rootDirSectorCount {
                var sector = try image.readSector(s)
                for offset in stride(from: 0, to: sectorSize, by: 32) {
                    let firstByte = sector.readUInt8(at: offset)
                    if firstByte == 0x00 || firstByte == 0xE5 {
                        // Free slot found
                        sector.replaceSubrange(
                            sector.startIndex + offset ..< sector.startIndex + offset + 32,
                            with: entryData
                        )
                        // Ensure end-of-directory marker follows if next slot is zero
                        if firstByte == 0xE5 && offset + 32 < sectorSize {
                            let nextByte = sector.readUInt8(at: offset + 32)
                            if nextByte != 0x00 && nextByte != 0xE5 {
                                // leave as-is; there are more entries after
                            }
                        }
                        try image.writeSector(s, data: sector)
                        entry = GEMDOSEntry(
                            id: entry.id, name83: entry.name83, attributes: entry.attributes,
                            fatDate: entry.fatDate, fatTime: entry.fatTime,
                            startCluster: entry.startCluster, fileSize: entry.fileSize,
                            directorySector: s, directoryOffset: offset
                        )
                        return
                    }
                }
            }
            throw GEMDOSError.directoryFull
        } else {
            // Subdirectory: may need to allocate more clusters
            let chain = fat.clusterChain(startingAt: dirCluster)
            for cluster in chain {
                let firstSector = fat.firstSector(of: cluster)
                let sectorsPerCluster = Int(bootSector.sectorsPerCluster)
                for sectorIdx in 0 ..< sectorsPerCluster {
                    let s = firstSector + sectorIdx
                    var sector = try image.readSector(s)
                    for offset in stride(from: 0, to: sectorSize, by: 32) {
                        let firstByte = sector.readUInt8(at: offset)
                        if firstByte == 0x00 || firstByte == 0xE5 {
                            sector.replaceSubrange(
                                sector.startIndex + offset ..< sector.startIndex + offset + 32,
                                with: entryData
                            )
                            try image.writeSector(s, data: sector)
                            entry = GEMDOSEntry(
                                id: entry.id, name83: entry.name83, attributes: entry.attributes,
                                fatDate: entry.fatDate, fatTime: entry.fatTime,
                                startCluster: entry.startCluster, fileSize: entry.fileSize,
                                directorySector: s, directoryOffset: offset
                            )
                            return
                        }
                    }
                }
            }
            // Need to grow directory: allocate one more cluster
            let lastCluster = chain.last ?? dirCluster
            let newCluster = try fat.allocate(clusterCount: 1)
            fat.setEntry(newCluster, for: lastCluster)     // link old end to new
            fat.setEntry(FAT12.eocMarker, for: newCluster) // new end-of-chain

            // Zero out new cluster
            let firstSector  = fat.firstSector(of: newCluster)
            let sectorsPerCluster = Int(bootSector.sectorsPerCluster)
            for sectorIdx in 0 ..< sectorsPerCluster {
                try image.writeSector(firstSector + sectorIdx, data: Data(repeating: 0x00, count: sectorSize))
            }

            // Write entry into first slot of new cluster
            var sector = try image.readSector(firstSector)
            sector.replaceSubrange(sector.startIndex ..< sector.startIndex + 32, with: entryData)
            try image.writeSector(firstSector, data: sector)
            entry = GEMDOSEntry(
                id: entry.id, name83: entry.name83, attributes: entry.attributes,
                fatDate: entry.fatDate, fatTime: entry.fatTime,
                startCluster: entry.startCluster, fileSize: entry.fileSize,
                directorySector: firstSector, directoryOffset: 0
            )
            try flushFAT()
        }
    }

    // MARK: - FAT flush

    /// Write the FAT back to both FAT copies on the disk.
    private func flushFAT() throws {
        let fatData = fat.rawData
        let sectorSize = Int(bootSector.bytesPerSector)
        let sectorsPerFAT = Int(bootSector.sectorsPerFAT)

        for copy in 0 ..< Int(bootSector.fatCount) {
            let startSector = bootSector.fatStartSector + copy * sectorsPerFAT
            for i in 0 ..< sectorsPerFAT {
                let offset = i * sectorSize
                let slice = fatData.subdata(in: fatData.startIndex + offset ..< fatData.startIndex + offset + sectorSize)
                try image.writeSector(startSector + i, data: slice)
            }
        }
    }

    // MARK: - Deleted File Recovery

    /// Scan the root directory and active subdirectories recursively for deleted files.
    func listDeletedFiles() throws -> [(path: String, entry: GEMDOSEntry)] {
        guard !isNonDOSDisk else { return [] }
        var deletedFiles: [(path: String, entry: GEMDOSEntry)] = []
        var visited: Set<UInt16> = []
        try listDeletedFilesRecursively(inDirectoryCluster: 0, currentPath: "", results: &deletedFiles, visitedClusters: &visited, depth: 0)
        return deletedFiles
    }

    private func listDeletedFilesRecursively(
        inDirectoryCluster cluster: UInt16,
        currentPath: String,
        results: inout [(path: String, entry: GEMDOSEntry)],
        visitedClusters: inout Set<UInt16>,
        depth: Int
    ) throws {
        guard !isNonDOSDisk, depth < 32 else { return }
        if cluster != 0 {
            guard cluster >= 2,
                  Int(cluster) < effectiveClusterCount + 2,
                  visitedClusters.insert(cluster).inserted else { return }
        } else {
            guard visitedClusters.insert(0).inserted else { return }
        }

        let data: Data
        let startSector: Int
        if cluster == 0 {
            let totalSectors = image.geometry.totalSectors
            let start = max(0, min(bootSector.rootDirStartSector, totalSectors))
            let end = max(start, min(bootSector.rootDirStartSector + bootSector.rootDirSectorCount, totalSectors))
            var rData = Data()
            for s in start ..< end {
                rData.append(try image.readSector(s))
            }
            data = rData
            startSector = start
        } else {
            data = try readClusterChain(startCluster: cluster)
            startSector = fat.firstSector(of: cluster)
        }

        let bytesPerSector = bootSector.effectiveBytesPerSector
        let count = data.count / GEMDOSDirectory.entrySize

        var activeSubdirs: [GEMDOSEntry] = []

        for i in 0 ..< count {
            let offset = i * GEMDOSDirectory.entrySize
            guard offset + GEMDOSDirectory.entrySize <= data.count else { break }

            let firstByte = data.readUInt8(at: offset)
            if firstByte == 0x00 { break } // end of directory

            let attr = data.readUInt8(at: offset + 11)
            let attributes = FileAttributes(rawValue: attr)

            // Skip volume labels
            if attributes.isVolumeLabel && !attributes.isDirectory { continue }

            let time      = data.readUInt16LE(at: offset + 22)
            let date      = data.readUInt16LE(at: offset + 24)
            let startClust = data.readUInt16LE(at: offset + 26)
            let fileSize  = data.readUInt32LE(at: offset + 28)

            let absoluteByte = offset
            let sectorIndex  = absoluteByte / bytesPerSector
            let byteInSector = absoluteByte % bytesPerSector

            if firstByte == 0xE5 {
                // Skip unformatted 0xE5-filled slots and out-of-range/corrupt deleted entries
                let slotBytes = data[offset ..< offset + GEMDOSDirectory.entrySize]
                if slotBytes.allSatisfy({ $0 == 0xE5 }) { continue }
                let maxCluster = effectiveClusterCount + 2
                let maxFileSize = UInt32(max(image.geometry.totalBytes, 1))
                guard startClust >= 2, Int(startClust) < maxCluster, fileSize <= maxFileSize else { continue }

                // Deleted entry!
                // Read filename bytes, replacing the first byte with '_' (0x5F)
                var nameBytes = data.readBytes(at: offset, count: 8)
                nameBytes[0] = 0x5F
                let extBytes = data.readBytes(at: offset + 8, count: 3)
                let parsed = Filename83.decode(nameBytes: nameBytes, extBytes: extBytes)

                let entry = GEMDOSEntry(
                    id:              UUID(),
                    name83:          parsed,
                    attributes:      attributes,
                    fatDate:         date,
                    fatTime:         time,
                    startCluster:    startClust,
                    fileSize:        fileSize,
                    directorySector: startSector + sectorIndex,
                    directoryOffset: byteInSector
                )

                // Only include files (not directories or volume labels)
                if entry.isFile {
                    let path = currentPath.isEmpty ? entry.displayName : "\(currentPath)/\(entry.displayName)"
                    results.append((path, entry))
                }
            } else {
                // Active entry
                let nameBytes = data.readBytes(at: offset, count: 8)
                let extBytes  = data.readBytes(at: offset + 8, count: 3)
                let parsed = Filename83.decode(nameBytes: nameBytes, extBytes: extBytes)

                let entry = GEMDOSEntry(
                    id:              UUID(),
                    name83:          parsed,
                    attributes:      attributes,
                    fatDate:         date,
                    fatTime:         time,
                    startCluster:    startClust,
                    fileSize:        fileSize,
                    directorySector: startSector + sectorIndex,
                    directoryOffset: byteInSector
                )

                if entry.isDirectory && entry.displayName != "." && entry.displayName != ".." {
                    activeSubdirs.append(entry)
                }
            }
        }

        // Recurse into active subdirectories
        let maxCluster = effectiveClusterCount + 2
        for subdir in activeSubdirs {
            guard subdir.startCluster >= 2,
                  Int(subdir.startCluster) < maxCluster,
                  !visitedClusters.contains(subdir.startCluster) else { continue }
            let path = currentPath.isEmpty ? subdir.displayName : "\(currentPath)/\(subdir.displayName)"
            try listDeletedFilesRecursively(
                inDirectoryCluster: subdir.startCluster,
                currentPath: path,
                results: &results,
                visitedClusters: &visitedClusters,
                depth: depth + 1
            )
        }
    }

    /// Read contiguous clusters starting from `startCluster` for a deleted file of `fileSize`.
    func readDeletedFile(_ entry: GEMDOSEntry) throws -> Data {
        guard entry.isFile else { throw GEMDOSError.notAFile(entry.displayName) }
        guard !isNonDOSDisk else { return Data() }
        let start = Int(entry.startCluster)
        let total = effectiveClusterCount + 2 // cluster indices start at 2
        guard start >= 2, start < total, clusterSize > 0 else { return Data() }

        let sectorsPerCluster = bootSector.effectiveSectorsPerCluster
        let totalSectors = image.geometry.totalSectors
        let maxAvailable = total - start
        let needed = max(1, (Int(entry.fileSize) + clusterSize - 1) / clusterSize)
        let count = min(maxAvailable, needed)

        var result = Data()
        for i in 0 ..< count {
            let cluster = UInt16(start + i)
            let firstSector = fat.firstSector(of: cluster)
            guard firstSector >= 0 && firstSector + sectorsPerCluster <= totalSectors else { break }
            for s in firstSector ..< firstSector + sectorsPerCluster {
                result.append(try image.readSector(s))
            }
        }

        // Truncate to actual file size
        return result.prefix(Int(entry.fileSize))
    }

    /// Read and optionally decompress a deleted file if it is compressed with an Atari packer.
    func recoverDeletedFile(_ entry: GEMDOSEntry) throws -> Data {
        let carvedData = try readDeletedFile(entry)
        if let unpacked = RGPackService.shared.unpackIfPacked(data: carvedData) {
            return unpacked.data
        }
        return carvedData
    }

    // MARK: - Boot Sector and Cluster Helpers

    /// Query the 12-bit FAT value for a given cluster.
    func getFatEntry(for cluster: UInt16) -> UInt16 {
        fat.entry(for: cluster)
    }

    /// Get the list of clusters occupied by a file (active or deleted).
    func getClusterChain(for entry: GEMDOSEntry, isDeleted: Bool) -> [UInt16] {
        if isDeleted {
            guard !isNonDOSDisk else { return [] }
            let start = Int(entry.startCluster)
            let total = effectiveClusterCount + 2
            guard start >= 2, start < total, clusterSize > 0 else { return [] }
            let maxAvailable = total - start
            let needed = max(1, (Int(entry.fileSize) + clusterSize - 1) / clusterSize)
            let count = min(maxAvailable, needed)
            return (0 ..< count).map { UInt16(start + $0) }
        } else {
            return fat.clusterChain(startingAt: entry.startCluster)
        }
    }

    /// Update the OEM Name of the boot sector.
    func setOEMName(_ name: String) throws {
        var bootData = try image.readSector(0)
        var tempSector = try BootSector.parse(from: bootData)
        tempSector.oemName = name.padding(toLength: 8, withPad: " ", startingAt: 0)
        tempSector.serialise()
        // Re-patch checksum to preserve bootability status
        bootData = tempSector.rawData
        bootData = BootSector.patchBootChecksum(bootData)
        try image.writeSector(0, data: bootData)
        self.bootSector = try BootSector.parse(from: bootData)
    }

    /// Make the boot sector bootable (adjust word checksum).
    func makeBootable() throws {
        var bootData = try image.readSector(0)
        bootData = BootSector.patchBootChecksum(bootData)
        try image.writeSector(0, data: bootData)
        self.bootSector = try BootSector.parse(from: bootData)
    }

    /// Install a standard minimal executable bootloader to sector 0.
    func installStandardBootCode() throws {
        var bootData = try image.readSector(0)
        
        // Branch target is offset 38. 38 - 2 = 36 = 0x24.
        bootData.writeUInt8(0x60, at: 0) // BRA.S opcode
        bootData.writeUInt8(0x24, at: 1) // branch offset
        bootData.writeUInt8(0x00, at: 2)
        
        // Minimal 68000 executable boot code (PEA msg, Cconws, TRAP 1, Cnecin, RTS)
        var bootCode = Data([
            0x48, 0x7A, 0x00, 0x12, // PEA msg (msg at offset 60. PC after this is at 42. 60 - 42 = 18 = 0x12)
            0x3F, 0x3C, 0x00, 0x09, // MOVE.W #9, -(SP)
            0x4E, 0x41,             // TRAP #1 (GEMDOS trap)
            0x5C, 0x8F,             // ADDQ.L #6, SP
            0x3F, 0x3C, 0x00, 0x07, // MOVE.W #7, -(SP)
            0x4E, 0x41,             // TRAP #1
            0x54, 0x8F,             // ADDQ.L #2, SP
            0x4E, 0x75              // RTS
        ])
        
        let msg = "Booting from Atari ST disk...\r\n\0".data(using: .ascii)!
        bootCode.append(msg)
        
        // Write the boot code starting at offset 38
        for i in 0 ..< bootCode.count {
            if 38 + i < 510 {
                bootData.writeUInt8(bootCode[i], at: 38 + i)
            }
        }
        
        // Patch checksum to be bootable
        bootData = BootSector.patchBootChecksum(bootData)
        try image.writeSector(0, data: bootData)
        self.bootSector = try BootSector.parse(from: bootData)
    }

    // MARK: - Create blank formatted disk

    /// Format a blank disk image with a fresh FAT12 filesystem.
    static func format(image: any DiskImage, format: DiskFormat, volumeName: String = "ATARI") throws -> GEMDOSFilesystem {
        let geo = format.geometry
        let bpb = format.bpb
        let sectorSize = geo.bytesPerSector

        // 1. Write blank boot sector
        let bootSec = BootSector.makeBlank(format: format)
        try image.writeSector(0, data: bootSec.rawData)

        // 2. Write blank FATs (both copies)
        let fatSectors = Int(bpb.sectorsPerFAT)
        var fatBytes = [UInt8](repeating: 0x00, count: fatSectors * sectorSize)
        // FAT[0] = media descriptor, FAT[1] = 0xFF, FAT[2] = 0xFF  (cluster 1 = reserved)
        fatBytes[0] = bpb.mediaType
        fatBytes[1] = 0xFF
        fatBytes[2] = 0xFF

        let fat12 = FAT12(bytes: fatBytes, bootSector: bootSec)
        let fatData = fat12.rawData
        let fatStartSector = bootSec.fatStartSector

        for copy in 0 ..< 2 { // always 2 FAT copies
            let base = fatStartSector + copy * fatSectors
            for i in 0 ..< fatSectors {
                let offset = i * sectorSize
                let slice = fatData.subdata(in: fatData.startIndex + offset ..< fatData.startIndex + offset + sectorSize)
                try image.writeSector(base + i, data: slice)
            }
        }

        // 3. Write blank root directory
        let rootEntries = Int(bpb.rootEntryCount)
        let rootSectors = (rootEntries * 32 + sectorSize - 1) / sectorSize
        let rootStart   = bootSec.rootDirStartSector
        for s in rootStart ..< rootStart + rootSectors {
            try image.writeSector(s, data: Data(repeating: 0x00, count: sectorSize))
        }

        // 4. Write volume label in first root dir entry
        if !volumeName.isEmpty {
            var labelEntry = Data.filled(count: 32)
            let name = volumeName.uppercased().padding(toLength: 11, withPad: " ", startingAt: 0)
            let bytes = Array(name.utf8.prefix(11))
            for i in 0..<11 { labelEntry.writeUInt8(bytes[i], at: i) }
            labelEntry.writeUInt8(FileAttributes.volumeID.rawValue, at: 11)
            let (d, t) = DateConverter.fatTimestamp(from: Date())
            labelEntry.writeUInt16LE(t, at: 22)
            labelEntry.writeUInt16LE(d, at: 24)
            var rootSector0 = try image.readSector(rootStart)
            rootSector0.replaceSubrange(rootSector0.startIndex ..< rootSector0.startIndex + 32, with: labelEntry)
            try image.writeSector(rootStart, data: rootSector0)
        }

        // 5. Zero data area
        let firstData = rootStart + rootSectors
        for s in firstData ..< geo.totalSectors {
            try image.writeSector(s, data: Data(repeating: 0x00, count: sectorSize))
        }

        return try GEMDOSFilesystem(image: image)
    }

    /// Format a blank disk image with a custom floppy disk geometry.
    static func format(image: any DiskImage, geometry geo: DiskGeometry, volumeName: String = "ATARI") throws -> GEMDOSFilesystem {
        let sectorSize = geo.bytesPerSector

        // 1. Write blank boot sector
        let bootSec = BootSector.makeBlank(geometry: geo)
        try image.writeSector(0, data: bootSec.rawData)

        // 2. Write blank FATs (both copies)
        let fatSectors = Int(bootSec.sectorsPerFAT)
        var fatBytes = [UInt8](repeating: 0x00, count: fatSectors * sectorSize)
        fatBytes[0] = bootSec.mediaDescriptor
        fatBytes[1] = 0xFF
        fatBytes[2] = 0xFF

        let fat12 = FAT12(bytes: fatBytes, bootSector: bootSec)
        let fatData = fat12.rawData
        let fatStartSector = bootSec.fatStartSector

        for copy in 0 ..< 2 { // always 2 FAT copies
            let base = fatStartSector + copy * fatSectors
            for i in 0 ..< fatSectors {
                let offset = i * sectorSize
                let slice = fatData.subdata(in: fatData.startIndex + offset ..< fatData.startIndex + offset + sectorSize)
                try image.writeSector(base + i, data: slice)
            }
        }

        // 3. Write blank root directory
        let rootEntries = Int(bootSec.rootEntryCount)
        let rootSectors = (rootEntries * 32 + sectorSize - 1) / sectorSize
        let rootStart   = bootSec.rootDirStartSector
        for s in rootStart ..< rootStart + rootSectors {
            try image.writeSector(s, data: Data(repeating: 0x00, count: sectorSize))
        }

        // 4. Write volume label in first root dir entry
        if !volumeName.isEmpty {
            var labelEntry = Data.filled(count: 32)
            let name = volumeName.uppercased().padding(toLength: 11, withPad: " ", startingAt: 0)
            let bytes = Array(name.utf8.prefix(11))
            for i in 0..<11 { labelEntry.writeUInt8(bytes[i], at: i) }
            labelEntry.writeUInt8(FileAttributes.volumeID.rawValue, at: 11)
            let (d, t) = DateConverter.fatTimestamp(from: Date())
            labelEntry.writeUInt16LE(t, at: 22)
            labelEntry.writeUInt16LE(d, at: 24)
            var rootSector0 = try image.readSector(rootStart)
            rootSector0.replaceSubrange(rootSector0.startIndex ..< rootSector0.startIndex + 32, with: labelEntry)
            try image.writeSector(rootStart, data: rootSector0)
        }

        // 5. Zero data area
        let firstData = rootStart + rootSectors
        for s in firstData ..< geo.totalSectors {
            try image.writeSector(s, data: Data(repeating: 0x00, count: sectorSize))
        }

        return try GEMDOSFilesystem(image: image)
    }
}
