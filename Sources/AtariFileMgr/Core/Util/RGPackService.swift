// RGPackService.swift — AtariFileMgr
// Universal Atari ST packer, protection, picture, and archive service backed by Reservoir Gods' rg-pack.

import Foundation

public struct AtariArchiveMember: Hashable, Sendable {
    public let name: String
    public let compressedSize: Int?
    public let uncompressedSize: Int?
    public let isDirectory: Bool
    public let method: String?
}

public enum AtariContainerKind: Equatable, Hashable, Sendable {
    case packer
    case protection
    case archive
    case picture
    case directorySummary
}

public struct AtariPackedInfo: Hashable, Sendable {
    public let id: String
    public let family: String
    public let version: String?
    public let displayName: String
    public let shortBadge: String
    public let kind: AtariContainerKind
    public let isExecutable: Bool
    public let packedSize: Int?
    public let unpackedSize: Int?
    public let members: [AtariArchiveMember]
    public let summaryItems: [String]

    public var isEncryptedContainer: Bool {
        family == "rg" && version == "crypt"
    }

    public var isUnpackableFile: Bool {
        (kind == .packer || kind == .protection) && !isEncryptedContainer
    }

    public var isArchive: Bool {
        kind == .archive
    }

    public var compressionRatioText: String? {
        guard let packed = packedSize, let unpacked = unpackedSize, packed > 0, unpacked > 0 else {
            return nil
        }
        return "\(Self.formatBytes(packed)) → \(Self.formatBytes(unpacked))"
    }

    public static func formatBytes(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", Double(bytes) / 1024.0) }
        return String(format: "%.2f MB", Double(bytes) / (1024.0 * 1024.0))
    }
}

public enum RGPackError: LocalizedError {
    case binaryNotFound
    case executionFailed(String)
    case missingOutput

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            return "The bundled rg-pack binary could not be located."
        case .executionFailed(let message):
            return message.isEmpty ? "rg-pack failed to process the file." : message
        case .missingOutput:
            return "rg-pack completed without producing an output file."
        }
    }
}

/// Thread-safe wrapper around the bundled Universal `rg-pack` CLI binary.
public final class RGPackService: @unchecked Sendable {

    public static let shared = RGPackService()

    private let lock = NSLock()
    private var cachedExecutableURL: URL?
    private var didResolveExecutable = false

    private init() {}

    // MARK: - Binary Resolution

    private func resolveExecutableURL() -> URL? {
        lock.lock()
        defer { lock.unlock() }

        if didResolveExecutable {
            return cachedExecutableURL
        }
        didResolveExecutable = true

        var candidates: [URL] = []
        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            candidates.append(execDir.appendingPathComponent("rg-pack"))
        }
        if let resURL = Bundle.main.url(forResource: "rg-pack", withExtension: nil) {
            candidates.append(resURL)
        }
        if let modURL = Bundle.module.url(forResource: "rg-pack", withExtension: nil) {
            candidates.append(modURL)
        }
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/bin/rg-pack"))
        candidates.append(URL(fileURLWithPath: "/usr/local/bin/rg-pack"))

        let fm = FileManager.default
        for url in candidates {
            guard fm.fileExists(atPath: url.path) else { continue }
            if !fm.isExecutableFile(atPath: url.path) {
                try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            }
            if fm.isExecutableFile(atPath: url.path) {
                cachedExecutableURL = url
                return url
            }
        }
        return nil
    }

    // MARK: - Inspection

    /// Inspects file bytes using `rg-pack inspect --json`. Returns `nil` for plain/unrecognized files or disk images.
    public func inspect(data: Data) -> AtariPackedInfo? {
        guard !data.isEmpty, let exeURL = resolveExecutableURL() else { return nil }

        let tempDir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let inputURL = tempDir.appendingPathComponent("input.bin")
        do {
            try data.write(to: inputURL, options: .atomic)
        } catch {
            return nil
        }

        let result = runProcess(
            executableURL: exeURL,
            arguments: ["-q", "inspect", inputURL.path, "--json"],
            captureStdout: true,
            stderrURL: nil
        )
        guard result.exitCode == 0, let stdout = result.stdout, !stdout.isEmpty else {
            return nil
        }
        guard let json = try? JSONSerialization.jsonObject(with: stdout) as? [String: Any] else {
            return nil
        }

        // Ignore floppy/hard-disk image reports (they have geometry & no family)
        if json["geometry"] != nil && json["family"] == nil {
            return nil
        }

        let family = (json["family"] as? String ?? "").lowercased()
        let id = (json["id"] as? String ?? family).lowercased()
        let version = json["version"] as? String
        let isExecutable = json["is_executable"] as? Bool ?? false
        let packedSize = (json["packed_len"] as? Int) ?? (json["file_size"] as? Int)
        let unpackedSize = json["unpacked_len"] as? Int

        if family == "archive" {
            let rawMembers = json["members"] as? [[String: Any]] ?? []
            let members = rawMembers.compactMap { m -> AtariArchiveMember? in
                guard let name = m["name"] as? String else { return nil }
                return AtariArchiveMember(
                    name: name,
                    compressedSize: m["compressed_size"] as? Int,
                    uncompressedSize: m["uncompressed_size"] as? Int,
                    isDirectory: m["directory"] as? Bool ?? false,
                    method: m["method"] as? String
                )
            }
            let (displayName, badge) = Self.formatMetadata(id: id, family: family, version: version, rawName: nil)
            return AtariPackedInfo(
                id: id,
                family: family,
                version: version,
                displayName: displayName,
                shortBadge: badge,
                kind: .archive,
                isExecutable: false,
                packedSize: packedSize,
                unpackedSize: nil,
                members: members,
                summaryItems: []
            )
        }

        if family == "picture" {
            let rawName = json["name"] as? String
            let (displayName, badge) = Self.formatMetadata(id: id, family: family, version: version, rawName: rawName)
            return AtariPackedInfo(
                id: id,
                family: family,
                version: version,
                displayName: displayName,
                shortBadge: badge,
                kind: .picture,
                isExecutable: false,
                packedSize: packedSize,
                unpackedSize: unpackedSize,
                members: [],
                summaryItems: []
            )
        }

        if family == "protection" {
            let rawName = json["name"] as? String
            let (displayName, badge) = Self.formatMetadata(id: id, family: family, version: version, rawName: rawName)
            return AtariPackedInfo(
                id: id,
                family: family,
                version: version,
                displayName: displayName,
                shortBadge: badge,
                kind: .protection,
                isExecutable: isExecutable || true,
                packedSize: packedSize,
                unpackedSize: unpackedSize,
                members: [],
                summaryItems: []
            )
        }

        guard !family.isEmpty || !id.isEmpty else { return nil }

        // Filter out heuristic-only false positives (e.g. headerless Shrink 1.0 matching arbitrary binary files)
        if !(family == "rg" && version == "crypt") {
            let idResult = runProcess(
                executableURL: exeURL,
                arguments: ["-q", "inspect", inputURL.path, "--identify", "--json"],
                captureStdout: true,
                stderrURL: nil
            )
            if idResult.exitCode == 0,
               let idOut = idResult.stdout,
               let candidates = try? JSONSerialization.jsonObject(with: idOut) as? [[String: Any]],
               !candidates.isEmpty {
                let hasNonHeuristicMatch = candidates.contains { cand in
                    let candFamily = (cand["family"] as? String ?? "").lowercased()
                    let confidence = cand["confidence"] as? String ?? ""
                    return candFamily == family && confidence.caseInsensitiveCompare("Heuristic") != .orderedSame
                }
                if !hasNonHeuristicMatch {
                    return nil
                }
            }
        }

        let (displayName, badge) = Self.formatMetadata(id: id, family: family, version: version, rawName: nil)
        return AtariPackedInfo(
            id: id,
            family: family,
            version: version,
            displayName: displayName,
            shortBadge: badge,
            kind: .packer,
            isExecutable: isExecutable,
            packedSize: packedSize,
            unpackedSize: unpackedSize,
            members: [],
            summaryItems: []
        )
    }

    // MARK: - Unpacking

    /// Decompresses any Atari packed file or protected executable using `rg-pack unpack`.
    public func unpack(data: Data, isExecutable: Bool = false) throws -> Data {
        guard let exeURL = resolveExecutableURL() else {
            throw RGPackError.binaryNotFound
        }

        let tempDir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let inputURL = tempDir.appendingPathComponent("input.bin")
        let outputURL = tempDir.appendingPathComponent("output.bin")
        let stderrURL = tempDir.appendingPathComponent("stderr.txt")
        try data.write(to: inputURL, options: .atomic)

        // Attempt 1: recursive unpack (handles nested packers + protection envelopes)
        let res1 = runProcess(
            executableURL: exeURL,
            arguments: ["-q", "unpack", "--recursive", "--no-metadata", "--force", inputURL.path, "-o", outputURL.path],
            captureStdout: false,
            stderrURL: stderrURL
        )
        if res1.exitCode == 0, let outData = try? Data(contentsOf: outputURL) {
            return outData
        }

        // Attempt 2: single-layer unpack
        let res2 = runProcess(
            executableURL: exeURL,
            arguments: ["-q", "unpack", "--no-metadata", "--force", inputURL.path, "-o", outputURL.path],
            captureStdout: false,
            stderrURL: stderrURL
        )
        if res2.exitCode == 0, let outData = try? Data(contentsOf: outputURL) {
            return outData
        }

        // Attempt 3: 68000 VM dynamic PRG recovery for self-extracting executables
        let isGemdosExe = isExecutable || (data.count >= 2 && data[0] == 0x60 && data[1] == 0x1A)
        if isGemdosExe {
            let res3 = runProcess(
                executableURL: exeURL,
                arguments: ["-q", "unpack", "--dynamic-prg", "--no-metadata", "--force", inputURL.path, "-o", outputURL.path],
                captureStdout: false,
                stderrURL: stderrURL
            )
            if res3.exitCode == 0, let outData = try? Data(contentsOf: outputURL) {
                return outData
            }
        }

        let errText = (try? String(contentsOf: stderrURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        throw RGPackError.executionFailed(errText)
    }

    /// Inspects `data` and, if it is an unpackable Atari packer or protection envelope, returns `(unpackedData, info)`.
    public func unpackIfPacked(data: Data) -> (data: Data, info: AtariPackedInfo)? {
        guard let info = inspect(data: data), info.isUnpackableFile else {
            return nil
        }
        guard let unpacked = try? unpack(data: data, isExecutable: info.isExecutable) else {
            return nil
        }
        return (unpacked, info)
    }

    /// Unpacks a compressed Atari picture format (e.g. Tiny Stuff, Crack Art, Degas Elite) to its raw representation.
    public func unpackPicture(data: Data) -> Data? {
        return try? unpack(data: data, isExecutable: false)
    }

    // MARK: - Archive Extraction

    /// Extracts all members of an archive (`LHA`, `ARC`, `ZIP`, `ZOO`, `ARJ`, `PAK`, `TAR`, `RAR`, `7z`, etc.) to `destinationDirectory`.
    public func extractArchive(data: Data, to destinationDirectory: URL, recursive: Bool = false) throws {
        guard let exeURL = resolveExecutableURL() else {
            throw RGPackError.binaryNotFound
        }

        let tempDir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let archiveURL = tempDir.appendingPathComponent("archive.bin")
        let stderrURL = tempDir.appendingPathComponent("stderr.txt")
        try data.write(to: archiveURL, options: .atomic)

        var args = ["-q", "archive", "extract", archiveURL.path, "-o", destinationDirectory.path, "--force", "--no-metadata"]
        if recursive {
            args.append("--recursive")
        }

        let res = runProcess(
            executableURL: exeURL,
            arguments: args,
            captureStdout: false,
            stderrURL: stderrURL
        )
        if res.exitCode != 0 {
            let errText = (try? String(contentsOf: stderrURL, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw RGPackError.executionFailed(errText)
        }
    }

    // MARK: - Subprocess Execution (Deadlock-Safe)

    private func makeTempDirectory() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rgpack-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func runProcess(
        executableURL: URL,
        arguments: [String],
        captureStdout: Bool,
        stderrURL: URL?
    ) -> (exitCode: Int32, stdout: Data?) {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments

        let stdoutPipe = captureStdout ? Pipe() : nil
        process.standardOutput = stdoutPipe ?? FileHandle.nullDevice

        var stderrHandle: FileHandle? = nil
        if let stderrURL {
            FileManager.default.createFile(atPath: stderrURL.path, contents: nil)
            stderrHandle = try? FileHandle(forWritingTo: stderrURL)
            process.standardError = stderrHandle ?? FileHandle.nullDevice
        } else {
            process.standardError = FileHandle.nullDevice
        }

        do {
            try process.run()
        } catch {
            try? stderrHandle?.close()
            return (-1, nil)
        }

        // Read stdout to EOF before waitUntilExit() to prevent pipe buffer deadlocks.
        let outData = stdoutPipe?.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        try? stderrHandle?.close()

        return (process.terminationStatus, outData)
    }

    // MARK: - Human-Readable Metadata

    private static func formatMetadata(id: String, family: String, version: String?, rawName: String?) -> (displayName: String, badge: String) {
        let verSuffix = version.map { " \($0.replacingOccurrences(of: "_", with: "."))" } ?? ""

        if family == "archive" {
            let map: [String: (String, String)] = [
                "lha": ("LHA / LZH Archive", "LHA"),
                "arc": ("ARC Archive", "ARC"),
                "zip": ("ZIP Archive", "ZIP"),
                "zoo": ("ZOO Archive", "ZOO"),
                "arj": ("ARJ Archive", "ARJ"),
                "pak": ("NoGate PAK Archive", "PAK"),
                "tar": ("TAR Archive", "TAR"),
                "tgz": ("TAR.GZ Archive", "TGZ"),
                "tbz2": ("TAR.BZ2 Archive", "TBZ2"),
                "gzip": ("GZIP Compressed", "GZIP"),
                "bzip2": ("BZIP2 Compressed", "BZ2"),
                "rar": ("RAR Archive", "RAR"),
                "7z": ("7-Zip Archive", "7Z"),
                "dwc": ("DWC Archive", "DWC"),
                "sqz": ("SQZ Archive", "SQZ"),
                "sit": ("StuffIt Archive", "SIT"),
                "uue": ("UUencoded File", "UUE")
            ]
            if let hit = map[id] { return hit }
            let upper = id.uppercased()
            return ("\(upper) Archive", String(upper.prefix(5)))
        }

        if family == "picture" {
            let upper = id.uppercased()
            return (rawName ?? "\(upper) Image", String(upper.prefix(5)))
        }

        if family == "protection" {
            let clean = rawName ?? "Protected PRG (\(id))"
            let badge: String
            if id.contains("copylock") { badge = "CPLK" }
            else if id.contains("toxic") { badge = "TOXIC" }
            else if id.contains("sly") { badge = "SLY" }
            else if id.contains("cooper") { badge = "COOP" }
            else if id.contains("anti_bitos") { badge = "ABIT" }
            else if id.contains("lockomatic") { badge = "LOCK" }
            else { badge = "PROT" }
            return (clean, badge)
        }

        let packerNames: [String: (String, String)] = [
            "ice": ("Pack-Ice", "ICE"),
            "atomik": ("Atomik", "ATM"),
            "automation": ("Automation", "AUTO"),
            "fire": ("Pack-Fire", "FIRE"),
            "sentry": ("Sentry Packer", "SNT"),
            "pompey": ("Pompey Pirates", "PMP"),
            "speed": ("Speed Packer", "SPD"),
            "speed2": ("Speed Packer 2", "SPD2"),
            "speed3": ("Speed Packer 3", "SPD3"),
            "rnc": ("Rob Northen", "RNC"),
            "robn": ("Rob Northen", "RNC"),
            "stonecracker": ("StoneCracker", "STC"),
            "stc": ("StoneCracker", "STC"),
            "bytekiller": ("Bytekiller ST", "BK"),
            "crm": ("Crunch-Mania", "CRM"),
            "jam": ("JAM Packer", "JAM"),
            "jek": ("JEK Packer", "JEK"),
            "imploder": ("ST Imploder", "IMP"),
            "powerpacker": ("PowerPacker", "PP"),
            "mbpack": ("Medway Boys", "MBP"),
            "lsd": ("LSD Packer", "LSD"),
            "happy": ("Happy Computer", "HCP"),
            "godpack": ("GodPack", "GOD"),
            "rg_size": ("RG-SIZE", "RG-SZ"),
            "rg_speed": ("RG-SPEED", "RG-SP"),
            "rg": ("RG-Crypt", "RG-CR"),
            "dbug": ("D-Bug Cruncher", "DBUG"),
            "dcsquish": ("DC-Squish", "DCSQ"),
            "delta": ("Delta Force", "DLT"),
            "fastcrunch": ("Fast Cruncher", "FC"),
            "gollum": ("Gollum Packer", "GOL"),
            "gremlin": ("Gremlin Packer", "GRM"),
            "lecrunch": ("Le Crunch", "LECR"),
            "thunder": ("Thunder Packer", "THND"),
            "mega": ("Mega Packer", "MEGA"),
            "propack": ("Pro-Pack", "PROP"),
            "shrink": ("Shrink", "SHRINK"),
            "shrinkler": ("Shrinkler", "SHRK"),
            "aplib": ("aPLib", "APL"),
            "zx0": ("ZX0", "ZX0"),
            "zx7": ("ZX7", "ZX7"),
            "lz4": ("LZ4", "LZ4"),
            "lzsa": ("LZSA", "LZSA")
        ]

        if let hit = packerNames[family] {
            let badgeVer = version.map { " \($0.replacingOccurrences(of: "_", with: "."))" } ?? ""
            return ("\(hit.0)\(verSuffix)", "\(hit.1)\(badgeVer)")
        }

        let cleanFamily = family.replacingOccurrences(of: "_", with: " ").capitalized
        let short = String(family.replacingOccurrences(of: "_", with: "").uppercased().prefix(6))
        return ("\(cleanFamily)\(verSuffix)", short.isEmpty ? "PACK" : short)
    }
}
