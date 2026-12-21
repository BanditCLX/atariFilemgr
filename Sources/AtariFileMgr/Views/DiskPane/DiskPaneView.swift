// DiskPaneView.swift — AtariFileMgr
// Right pane: browsing and editing the open Atari ST disk image.

import SwiftUI
import UniformTypeIdentifiers

struct DiskPaneView: View {
    @ObservedObject var vm: DiskPaneViewModel
    @ObservedObject var localVM: LocalPaneViewModel
    @EnvironmentObject var appVM: AppViewModel

    @State private var renameTarget: GEMDOSEntry?
    @State private var dragOver = false
    @State private var showDeleteConfirm = false
    @State private var showRecovery = false

    var body: some View {
        VStack(spacing: 0) {
            // Path / breadcrumb bar
            breadcrumbBar

            Divider()

            if appVM.openDiskImage == nil {
                // Empty state
                emptyState
            } else if let fs = appVM.filesystem, fs.isNonDOSDisk {
                nonDOSState(fs: fs)
            } else {
                // File list
                VStack(spacing: 0) {
                    columnHeaders
                    Divider()
                    fileList
                }
            }
        }
        .background(Color(NSColor.windowBackgroundColor))
        // Delete (Alert without TextField — works correctly)
        .alert("Delete \(vm.selectedEntries.count) item(s)?",
               isPresented: $showDeleteConfirm) {
            Button("Delete", role: .destructive) { vm.deleteSelected() }
            Button("Cancel", role: .cancel) {}
        }
        .alert(vm.errorMessage ?? "", isPresented: .init(
            get: { vm.errorMessage != nil },
            set: { if !$0 { vm.errorMessage = nil } }
        )) {
            Button("OK") { vm.errorMessage = nil }
        }
        .sheet(isPresented: $showRecovery) {
            DeletedFilesSheetView(vm: vm, isPresented: $showRecovery)
        }
    }

    // MARK: - Breadcrumb bar

    private var breadcrumbBar: some View {
        HStack(spacing: 4) {
            HoverIconButton(icon: "arrow.up", tooltip: "Parent Directory") {
                vm.goUp()
            }
            .disabled(vm.breadcrumbs.count <= 1)

            Divider().frame(height: 14).padding(.horizontal, 2)

            // Disk name + Breadcrumb trail
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    Image(systemName: "opticaldisc")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    if let diskName = appVM.diskSourceURL?.lastPathComponent {
                        Text(diskName)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }

                    ForEach(Array(vm.breadcrumbs.enumerated()), id: \.offset) { idx, crumb in
                        if idx > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        Button(idx == 0 ? "Root" : crumb.name) {
                            vm.navigateToBreadcrumb(index: idx)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: idx == vm.breadcrumbs.count - 1 ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(idx == vm.breadcrumbs.count - 1 ? .primary : .secondary)
                    }
                }
            }

            Spacer()

            // Action buttons
            HStack(spacing: 2) {
                HoverIconButton(icon: "folder.badge.plus", tooltip: "New Folder (F7)") {
                    TextInputDialog.show(
                        title: "New Folder",
                        message: "Folder name (max. 8 characters, GEMDOS 8.3 format)",
                        placeholder: "NEWDIR",
                        confirmLabel: "Create"
                    ) { name in
                        guard let name else { return }
                        vm.createDirectory(name: name)
                    }
                }
                .disabled(appVM.openDiskImage == nil)

                HoverIconButton(icon: "pencil", tooltip: "Rename (F9)") {
                    guard let entry = vm.selectedEntries.first else { return }
                    TextInputDialog.show(
                        title: "Rename",
                        placeholder: entry.displayName,
                        defaultValue: entry.displayName,
                        confirmLabel: "Rename"
                    ) { newName in
                        guard let newName else { return }
                        vm.rename(entry, to: newName)
                    }
                }
                .disabled(vm.selectedEntries.count != 1)

                HoverIconButton(icon: "trash", tooltip: "Delete (F8)") {
                    showDeleteConfirm = true
                }
                .disabled(vm.selectedEntries.isEmpty)

                Divider().frame(height: 14).padding(.horizontal, 2)

                HoverIconButton(icon: "eye", tooltip: "View File") {
                    guard let entry = vm.selectedEntries.first else { return }
                    if let data = try? appVM.filesystem?.readFile(entry) {
                        appVM.viewFile(name: entry.displayName, data: data)
                    }
                }
                .disabled(vm.selectedEntries.count != 1 || vm.selectedEntries.first?.isDirectory == true)

                HoverIconButton(icon: "trash.slash", tooltip: "Recover Deleted Files") {
                    showRecovery = true
                }
                .disabled(appVM.openDiskImage == nil)

                HoverIconButton(icon: "arrow.clockwise", tooltip: "Refresh") {
                    vm.refresh()
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(.bar)
    }

    // MARK: - Column headers

    private var columnHeaders: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Text("Name")
                sortIndicator(for: .name)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { vm.setSort(.name) }

            HStack(spacing: 2) {
                Text("Attr")
                sortIndicator(for: .attr)
            }
            .frame(width: 38, alignment: .center)
            .contentShape(Rectangle())
            .onTapGesture { vm.setSort(.attr) }

            HStack(spacing: 4) {
                sortIndicator(for: .size)
                Text("Size")
            }
            .frame(width: 76, alignment: .trailing)
            .contentShape(Rectangle())
            .onTapGesture { vm.setSort(.size) }

            HStack(spacing: 4) {
                Text("Date")
                sortIndicator(for: .date)
            }
            .frame(width: 110, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { vm.setSort(.date) }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.45))
    }

    @ViewBuilder
    private func sortIndicator(for col: DiskPaneViewModel.SortColumn) -> some View {
        if vm.sortColumn == col {
            Image(systemName: vm.sortAscending ? "chevron.up" : "chevron.down")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - File list

    private var fileList: some View {
        Group {
            if vm.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.entries.isEmpty {
                Text("Directory is empty")
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(vm.entries) { entry in
                            let isHoverActive = vm.hoveredEntry != nil
                            let isSelected = isHoverActive ? false : vm.selectedEntries.contains(entry)
                            let isHovered = vm.hoveredEntry == entry
                            let packedInfo = vm.compressionInfoByID[entry.id]
                            DiskFileRowView(
                                entry: entry,
                                isSelected: isSelected,
                                isHovered: isHovered,
                                packedInfo: packedInfo,
                                onExtract: {
                                    extractAndSave(entry: entry)
                                },
                                onExportRaw: {
                                    exportRawFile(entry: entry)
                                },
                                // Drop macOS files onto this folder
                                onURLDrop: entry.isDirectory ? { urls in
                                    let isFromLocalSelection = urls.contains { url in
                                        localVM.selectedItems.contains { $0.url == url }
                                    }
                                    if isFromLocalSelection && !localVM.selectedItems.isEmpty {
                                        let selectedURLs = localVM.selectedItems.map(\.url)
                                        vm.importFiles(urls: selectedURLs, intoCluster: entry.startCluster)
                                    } else {
                                        vm.importFiles(urls: urls, intoCluster: entry.startCluster)
                                    }
                                } : nil,
                                // Intra-disk move: another entry onto this folder
                                onEntryDrop: entry.isDirectory ? { draggedID in
                                    if let source = vm.entries.first(where: { $0.id == draggedID }) {
                                        vm.moveEntry(source, intoCluster: entry.startCluster)
                                    }
                                } : nil
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                let flags = NSEvent.modifierFlags
                                if flags.contains(.command) {
                                    if vm.selectedEntries.contains(entry) {
                                        vm.selectedEntries.remove(entry)
                                    } else {
                                        vm.selectedEntries.insert(entry)
                                    }
                                } else if flags.contains(.shift), let last = vm.selectedEntries.first {
                                    if let lastIdx = vm.entries.firstIndex(of: last),
                                       let curIdx = vm.entries.firstIndex(of: entry) {
                                        let start = min(lastIdx, curIdx)
                                        let end = max(lastIdx, curIdx)
                                        vm.selectedEntries = Set(vm.entries[start...end])
                                    }
                                } else {
                                    vm.selectedEntries = [entry]
                                }
                            }
                            .simultaneousGesture(
                                TapGesture(count: 2).onEnded {
                                    if entry.isDirectory {
                                        vm.navigateTo(entry: entry)
                                    } else {
                                        if let data = try? appVM.filesystem?.readFile(entry) {
                                            appVM.viewFile(name: entry.displayName, data: data)
                                        }
                                    }
                                }
                            )
                            // Drag: entry as DiskEntryTransfer (for intra-disk move & extraction)
                            .draggable(DiskEntryTransfer(
                                entryID: entry.id,
                                tempURL: vm.prepareDragURL(for: entry) ?? URL(fileURLWithPath: "")
                            ))
                            .contextMenu {
                                if !entry.isDirectory {
                                    Button {
                                        if let data = try? appVM.filesystem?.readFile(entry) {
                                            appVM.viewFile(name: entry.displayName, data: data)
                                        }
                                    } label: {
                                        Label(isSupportedImage(entry.displayName) ? "View Image" : "View File", systemImage: "eye")
                                    }

                                    if let info = packedInfo {
                                        if info.isArchive {
                                            Button {
                                                extractAndSave(entry: entry)
                                            } label: {
                                                Label("Extract Archive…", systemImage: "archivebox")
                                            }
                                        } else if info.isUnpackableFile {
                                            Button {
                                                extractAndSave(entry: entry)
                                            } label: {
                                                Label("Unpack & Save…", systemImage: "bolt.fill")
                                            }
                                        }
                                        Button {
                                            exportRawFile(entry: entry)
                                        } label: {
                                            Label("Save Raw File…", systemImage: "square.and.arrow.down")
                                        }
                                    }

                                    Divider()
                                }

                                Button {
                                    let destDir = localVM.currentURL
                                    let targets = vm.selectedEntries.contains(entry) ? vm.selectedEntries : [entry]
                                    Task {
                                        vm.isLoading = true
                                        for target in targets {
                                            do {
                                                try await vm.extractEntry(target, to: destDir)
                                            } catch {
                                                vm.errorMessage = error.localizedDescription
                                            }
                                        }
                                        localVM.refresh()
                                        vm.isLoading = false
                                    }
                                } label: {
                                    Label("Copy to Left", systemImage: "arrow.left.doc.on.doc")
                                }

                                Button {
                                    let destDir = localVM.currentURL
                                    let targets = vm.selectedEntries.contains(entry) ? vm.selectedEntries : [entry]
                                    Task {
                                        vm.isLoading = true
                                        for target in targets {
                                            do {
                                                try await vm.extractEntry(target, to: destDir)
                                                try appVM.filesystem?.delete(target)
                                                appVM.isDirty = true
                                            } catch {
                                                vm.errorMessage = error.localizedDescription
                                            }
                                        }
                                        vm.refresh()
                                        localVM.refresh()
                                        vm.isLoading = false
                                    }
                                } label: {
                                    Label("Move to Left", systemImage: "arrow.left")
                                }

                                Divider()

                                Button {
                                    TextInputDialog.show(
                                        title: "Rename",
                                        placeholder: entry.displayName,
                                        defaultValue: entry.displayName,
                                        confirmLabel: "Rename"
                                    ) { newName in
                                        guard let newName, !newName.isEmpty else { return }
                                        vm.rename(entry, to: newName)
                                    }
                                } label: {
                                    Label("Rename", systemImage: "pencil")
                                }

                                Button(role: .destructive) {
                                    if !vm.selectedEntries.contains(entry) {
                                        vm.selectedEntries = [entry]
                                    }
                                    showDeleteConfirm = true
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .background(
            Color.clear
                .contentShape(Rectangle())
                .onDrop(of: [.fileURL, .url], isTargeted: $dragOver) { providers in
                    loadURLs(from: providers) { urls in
                        guard !urls.isEmpty else { return }
                        let isFromLocalSelection = urls.contains { url in
                            localVM.selectedItems.contains { $0.url == url }
                        }
                        if isFromLocalSelection && !localVM.selectedItems.isEmpty {
                            let selectedURLs = localVM.selectedItems.map(\.url)
                            vm.importFiles(urls: selectedURLs)
                        } else {
                            vm.importFiles(urls: urls)
                        }
                    }
                    return true
                }
        )
        .overlay(
            dragOver
            ? RoundedRectangle(cornerRadius: 0)
                .stroke(Color.accentColor, lineWidth: 2)
                .opacity(0.5)
            : nil
        )
        .contextMenu {
            Button {
                TextInputDialog.show(
                    title: "New Folder",
                    placeholder: "NEWDIR",
                    confirmLabel: "Create"
                ) { name in
                    guard let name, !name.isEmpty else { return }
                    vm.createDirectory(name: name)
                }
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
        }
    }


    // MARK: - Non-DOS / Custom Boot state

    private func nonDOSState(fs: GEMDOSFilesystem) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "cpu")
                .font(.system(size: 42))
                .foregroundStyle(.secondary)
            VStack(spacing: 4) {
                Text("Non-GEMDOS / Custom Boot Disk")
                    .font(.system(size: 15, weight: .semibold))
                Text("This disk uses a custom bootloader or trackloader\ninstead of a standard GEMDOS/FAT12 filesystem.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button("View Boot Sector in Hex…") {
                appVM.viewHex(name: "BOOTSECTOR.BIN", data: fs.bootSector.rawData)
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "opticaldisc")
                .font(.system(size: 46))
                .foregroundStyle(.tertiary)
            VStack(spacing: 4) {
                Text("No Disk Image Open")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("Drop an .st, .msa, .stx, .dim or .ahd image here,\nor open / create one below.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 10) {
                Button("Open Disk…") {
                    NotificationCenter.default.post(name: .showOpenDisk, object: nil)
                }
                .buttonStyle(.borderedProminent)

                Button("New Disk…") {
                    NotificationCenter.default.post(name: .showNewDisk, object: nil)
                }
                .buttonStyle(.bordered)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dropDestination(for: URL.self) { urls, _ in
            if let url = urls.first {
                let ext = url.pathExtension.lowercased()
                if ["st", "msa", "stx", "dim", "ahd"].contains(ext) {
                    appVM.openDisk(url: url)
                    return true
                }
            }
            return false
        }
    }

    // MARK: - Extract URLs from NSItemProvider for onDrop
    private func loadURLs(from providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
        var urls: [URL] = []
        let group = DispatchGroup()

        for provider in providers {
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

    private func extractAndSave(entry: GEMDOSEntry) {
        guard let fs = appVM.filesystem else { return }
        guard let packedData = try? fs.readFile(entry) else {
            vm.errorMessage = "Failed to read \(entry.displayName)."
            return
        }

        let info = vm.compressionInfoByID[entry.id] ?? RGPackService.shared.inspect(data: packedData)
        guard let info else {
            exportRawFile(entry: entry)
            return
        }

        if info.isArchive {
            SavePanel.showDirectoryPicker(
                title: "Extract \(info.displayName) To…",
                initialDirectory: localVM.currentURL
            ) { destDir in
                guard let destDir else { return }
                Task {
                    vm.isLoading = true
                    do {
                        try await Task.detached(priority: .userInitiated) {
                            try RGPackService.shared.extractArchive(data: packedData, to: destDir)
                        }.value
                        if destDir.standardizedFileURL == localVM.currentURL.standardizedFileURL {
                            localVM.refresh()
                        }
                    } catch {
                        vm.errorMessage = error.localizedDescription
                    }
                    vm.isLoading = false
                }
            }
        } else if info.isUnpackableFile {
            Task {
                vm.isLoading = true
                do {
                    let decompressed = try await Task.detached(priority: .userInitiated) {
                        try RGPackService.shared.unpack(data: packedData, isExecutable: info.isExecutable)
                    }.value
                    vm.isLoading = false
                    SavePanel.showGenericSave(suggestedName: entry.displayName, title: "Save Unpacked File (\(info.displayName))") { url in
                        guard let url else { return }
                        do {
                            try decompressed.write(to: url)
                            if url.deletingLastPathComponent().standardizedFileURL == localVM.currentURL.standardizedFileURL {
                                localVM.refresh()
                            }
                        } catch {
                            vm.errorMessage = "Failed to save file: \(error.localizedDescription)"
                        }
                    }
                } catch {
                    vm.isLoading = false
                    vm.errorMessage = "Decompression failed: \(error.localizedDescription)"
                }
            }
        } else {
            exportRawFile(entry: entry)
        }
    }

    private func exportRawFile(entry: GEMDOSEntry) {
        guard let fs = appVM.filesystem else { return }
        do {
            let data = try fs.readFile(entry)
            SavePanel.showGenericSave(suggestedName: entry.displayName, title: "Export File") { url in
                guard let url = url else { return }
                do {
                    try data.write(to: url)
                } catch {
                    vm.errorMessage = "Failed to save file: \(error.localizedDescription)"
                }
            }
        } catch {
            vm.errorMessage = "Failed to read file: \(error.localizedDescription)"
        }
    }

    private func isSupportedImage(_ filename: String) -> Bool {
        let ext = (filename as NSString).pathExtension.lowercased()
        return ext == "pi1" || ext == "pi2" || ext == "pi3" ||
               ext == "pc1" || ext == "pc2" || ext == "pc3" ||
               ext == "neo" || ext == "pac" || ext == "spu" ||
               ext == "spc" || ext == "pcs" ||
               ext == "png" || ext == "jpg" || ext == "jpeg" ||
               ext == "gif" || ext == "bmp" || ext == "tiff" || ext == "tif" || ext == "webp"
    }
}

// MARK: - End of DiskPaneView
