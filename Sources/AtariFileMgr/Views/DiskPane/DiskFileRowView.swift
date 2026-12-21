// DiskFileRowView.swift — AtariFileMgr
// Single row in the Atari ST disk image panel.
//
// Drag & Drop architecture:
//  - .onDrop(of:) instead of .dropDestination(for:) is used because
//    nested .dropDestination calls in LazyVStack on macOS
//    are unreliable — the outer container always "wins".
//    .onDrop() is based on NSItemProvider and works reliably.
//  - DiskEntryTransfer: custom type for intra-disk moves
 import SwiftUI
import UniformTypeIdentifiers

// MARK: - Transferable for Disk Entries (intra-disk Move & Extract)

struct DiskEntryTransfer: Codable, Transferable {
    let entryID: UUID
    let tempURL: URL

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .diskEntry)
        ProxyRepresentation(exporting: \.tempURL)
    }
}

extension UTType {
    static let diskEntry = UTType(exportedAs: "de.atari.filemgr.diskentry")
}

// MARK: - DiskFileRowView

struct DiskFileRowView: View {
    let entry: GEMDOSEntry
    let isSelected: Bool
    let isHovered: Bool
    let packedInfo: AtariPackedInfo?
    let onExtract: (() -> Void)?
    let onExportRaw: (() -> Void)?

    /// Called when macOS URLs are dropped onto this folder
    var onURLDrop: (([URL]) -> Void)?
    /// Called when another disk entry is dragged onto this folder
    var onEntryDrop: ((UUID) -> Void)?

    @State private var isURLTargeted   = false
    @State private var isEntryTargeted = false
    @State private var isRowHovered    = false
    @State private var showCompressionPopover = false
    @State private var isHoveringAnchor = false
    @State private var isHoveringPopover = false

    private var isAnyTarget: Bool { isURLTargeted || isEntryTargeted }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: iconName)
                .font(.system(size: 13))
                .frame(width: 16)
                .foregroundStyle(iconColor)

            HStack(spacing: 6) {
                Text(entry.displayName)
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(1)

                if let info = packedInfo {
                    FormatBadgePill(info: info)
                        .help(info.displayName)
                        .onTapGesture {
                            showCompressionPopover = true
                        }
                        .onHover { hovering in
                            isHoveringAnchor = hovering
                            if hovering {
                                showCompressionPopover = true
                            } else {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                                    if !isHoveringAnchor && !isHoveringPopover {
                                        showCompressionPopover = false
                                    }
                                }
                            }
                        }
                        .popover(isPresented: $showCompressionPopover, arrowEdge: .top) {
                            packedInfoPopover(info: info)
                                .onHover { hovering in
                                    isHoveringPopover = hovering
                                    if !hovering {
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                                            if !isHoveringAnchor && !isHoveringPopover {
                                                showCompressionPopover = false
                                            }
                                        }
                                    }
                                }
                        }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(attrString)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 38)

            Text(entry.sizeString)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 76, alignment: .trailing)

            Text(entry.dateString)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(rowBackgroundColor)
                .padding(.horizontal, 4)
        )
        .onHover { isRowHovered = $0 }
        // ── Drop: macOS files via NSItemProvider (more reliable than .dropDestination) ──
        .onDrop(of: [.fileURL, .url], isTargeted: entry.isDirectory ? $isURLTargeted : .constant(false)) { providers in
            guard entry.isDirectory, let onURLDrop else { return false }
            loadURLs(from: providers) { urls in
                guard !urls.isEmpty else { return }
                onURLDrop(urls)
            }
            return true
        }
        // ── Drop: another disk entry onto this folder ──
        .onDrop(of: [.diskEntry], isTargeted: entry.isDirectory ? $isEntryTargeted : .constant(false)) { providers in
            guard entry.isDirectory, let onEntryDrop else { return false }
            for provider in providers {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.diskEntry.identifier) { data, _ in
                    guard let data,
                          let transfer = try? JSONDecoder().decode(DiskEntryTransfer.self, from: data)
                    else { return }
                    DispatchQueue.main.async { onEntryDrop(transfer.entryID) }
                }
            }
            return true
        }
        // ── Visual focus indicator ──
        .overlay(
            isAnyTarget
            ? RoundedRectangle(cornerRadius: 4)
                .stroke(Color.accentColor, lineWidth: 2)
                .padding(.horizontal, 2)
            : nil
        )
    }

    // MARK: - Extract URL from NSItemProvider

    private func loadURLs(from providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
        var urls: [URL] = []
        let group = DispatchGroup()

        for provider in providers {
            // First try public.file-url
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    defer { group.leave() }
                    if let data = item as? Data,
                       let url = URL(dataRepresentation: data, relativeTo: nil) {
                        urls.append(url)
                    } else if let url = item as? URL {
                        urls.append(url)
                    } else if let str = item as? String, let url = URL(string: str) {
                        urls.append(url)
                    }
                }
            } else if provider.canLoadObject(ofClass: URL.self) {
                group.enter()
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    defer { group.leave() }
                    if let url { urls.append(url) }
                }
            }
        }

        group.notify(queue: .main) { completion(urls) }
    }

    // MARK: - Helpers

    private var iconName: String {
        if entry.isDirectory { return "folder.fill" }
        switch entry.name83.ext.lowercased() {
        case "prg", "tos", "ttp", "acc": return "cpu"
        case "txt", "nfo", "doc", "me":        return "doc.text"
        case "neo", "pi1", "pi2", "pi3",
             "pc1", "pc2", "pc3":        return "photo"
        case "mod", "snd", "ym":         return "waveform"
        case "arc", "zip", "lzh", "lha", "zoo", "arj", "pak":
            return "archivebox"
        case "bas":                       return "terminal"
        default:                          return "doc"
        }
    }

    private var iconColor: Color { entry.isDirectory ? .yellow : .cyan }

    private var attrString: String {
        let a = entry.attributes
        return [
            a.contains(.readOnly) ? "R" : "-",
            a.contains(.hidden)   ? "H" : "-",
            a.contains(.system)   ? "S" : "-",
            a.contains(.archive)  ? "A" : "-",
        ].joined()
    }

    private var rowBackgroundColor: Color {
        if isAnyTarget {
            return Color.accentColor.opacity(0.16)
        } else if isSelected {
            return Color.accentColor.opacity(0.20)
        } else if isHovered {
            return Color.accentColor.opacity(0.15)
        } else if isRowHovered {
            return Color.primary.opacity(0.05)
        } else {
            return Color.clear
        }
    }

    @ViewBuilder
    private func packedInfoPopover(info: AtariPackedInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(info.displayName)
                    .font(.system(size: 12, weight: .semibold))
                if info.isExecutable {
                    Text("PRG")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }

            if let ratio = info.compressionRatioText {
                Text("Size: \(ratio)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            if !info.members.isEmpty {
                Text("\(info.members.count) item\(info.members.count == 1 ? "" : "s") inside:")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(info.members, id: \.self) { member in
                            HStack(spacing: 6) {
                                Text(member.name)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .lineLimit(1)
                                Spacer()
                                if let sz = member.uncompressedSize {
                                    Text(AtariPackedInfo.formatBytes(sz))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 130)
            } else if !info.summaryItems.isEmpty {
                Text("Packed files in folder:")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(info.summaryItems, id: \.self) { item in
                            Text("• \(item)")
                                .font(.system(size: 10, design: .monospaced))
                        }
                    }
                }
                .frame(maxHeight: 130)
            }

            if !entry.isDirectory {
                Divider()

                HStack(spacing: 8) {
                    if info.isArchive || info.isUnpackableFile {
                        Button {
                            showCompressionPopover = false
                            onExtract?()
                        } label: {
                            Label(info.isArchive ? "Extract Archive…" : "Unpack & Save…", systemImage: "square.and.arrow.down")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    Button {
                        showCompressionPopover = false
                        onExportRaw?()
                    } label: {
                        Text("Save Raw…")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(12)
        .frame(width: 260)
    }
}
