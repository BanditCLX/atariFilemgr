// LocalPaneView.swift — AtariFileMgr
// Left pane: browsing the local macOS filesystem with sidebar and file list.

import SwiftUI
import UniformTypeIdentifiers

struct LocalPaneView: View {
    @ObservedObject var vm: LocalPaneViewModel
    @ObservedObject var diskPaneVM: DiskPaneViewModel
    @EnvironmentObject var appVM: AppViewModel

    @State private var renameTarget: LocalItem?
    @State private var newName: String = ""
    @State private var showRenameAlert = false
    @State private var dragOver = false
    @State private var showSidebar = true

    var body: some View {
        VStack(spacing: 0) {
            // Navigation bar
            navigationBar

            Divider()

            // Content: sidebar + file list
            HStack(spacing: 0) {
                if showSidebar {
                    sidebar
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    Divider()
                }
                fileList
            }
        }
        .background(Color(NSColor.windowBackgroundColor))
    }

    // MARK: - Navigation bar

    private var navigationBar: some View {
        HStack(spacing: 4) {
            HoverIconButton(
                icon: "sidebar.left",
                tooltip: showSidebar ? "Hide Sidebar" : "Show Sidebar"
            ) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    showSidebar.toggle()
                }
            }

            Divider().frame(height: 14).padding(.horizontal, 2)

            HoverIconButton(icon: "chevron.left", tooltip: "Back") {
                vm.goBack()
            }
            .disabled(!vm.canGoBack)

            HoverIconButton(icon: "chevron.right", tooltip: "Forward") {
                vm.goForward()
            }
            .disabled(!vm.canGoForward)

            HoverIconButton(icon: "arrow.up", tooltip: "Parent Folder") {
                vm.goUp()
            }
            .disabled(vm.currentURL.path == "/")

            Divider().frame(height: 14).padding(.horizontal, 2)

            // Current folder name
            HStack(spacing: 5) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(vm.currentURL.lastPathComponent.isEmpty ? "/" : vm.currentURL.lastPathComponent)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(vm.currentURL.path)

            HoverIconButton(icon: "eye", tooltip: "View File") {
                guard let selected = vm.selectedItems.first else { return }
                if let data = try? Data(contentsOf: selected.url) {
                    appVM.viewFile(name: selected.name, data: data)
                }
            }
            .disabled(vm.selectedItems.count != 1 || vm.selectedItems.first?.isDirectory == true)

            HoverIconButton(icon: "arrow.clockwise", tooltip: "Refresh") {
                vm.refresh()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(.bar)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SidebarSection(title: "FAVORITES") {
                    ForEach(vm.favourites, id: \.url) { item in
                        SidebarRow(
                            icon: sidebarIcon(for: item.name),
                            label: item.name,
                            isSelected: vm.currentURL == item.url
                        ) {
                            vm.navigateTo(item.url)
                        }
                    }
                }

                SidebarSection(title: "VOLUMES") {
                    ForEach(vm.sidebarVolumes) { vol in
                        SidebarRow(
                            icon: "externaldrive.fill",
                            label: vol.name.isEmpty ? "Macintosh HD" : vol.name,
                            isSelected: vm.currentURL.path.hasPrefix(vol.url.path)
                        ) {
                            vm.navigateTo(vol.url)
                        }
                    }
                }
            }
            .padding(.bottom, 12)
        }
        .frame(width: 128)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.6))
    }

    // MARK: - File list

    private var fileList: some View {
        VStack(spacing: 0) {
            // Column headers
            columnHeaders

            Divider()

            // File rows
            if vm.isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.items.isEmpty {
                Text("Empty folder")
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(vm.items) { item in
                            let isSelected = vm.selectedItems.contains(item)
                            LocalFileRowView(
                                item: item,
                                isSelected: isSelected
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                let flags = NSEvent.modifierFlags
                                if flags.contains(.command) {
                                    if vm.selectedItems.contains(item) {
                                        vm.selectedItems.remove(item)
                                    } else {
                                        vm.selectedItems.insert(item)
                                    }
                                } else if flags.contains(.shift), let last = vm.selectedItems.first {
                                    if let lastIdx = vm.items.firstIndex(of: last),
                                       let curIdx = vm.items.firstIndex(of: item) {
                                        let start = min(lastIdx, curIdx)
                                        let end = max(lastIdx, curIdx)
                                        vm.selectedItems = Set(vm.items[start...end])
                                    }
                                } else {
                                    vm.selectedItems = [item]
                                }
                            }
                            .simultaneousGesture(
                                TapGesture(count: 2).onEnded {
                                    if item.isDirectory {
                                        vm.navigateTo(item.url)
                                    } else if isDiskImageFile(item.name) {
                                        appVM.openDisk(url: item.url)
                                    } else {
                                        if let data = try? Data(contentsOf: item.url) {
                                            appVM.viewFile(name: item.name, data: data)
                                        }
                                    }
                                }
                            )
                            .draggable(item.url) {
                                Label(
                                    vm.selectedItems.contains(item) && vm.selectedItems.count > 1
                                    ? "\(vm.selectedItems.count) files"
                                    : item.name,
                                    systemImage: item.systemImage
                                )
                                .padding(6)
                                .background(.regularMaterial)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                            .contextMenu {
                                if !item.isDirectory {
                                    if isDiskImageFile(item.name) {
                                        Button {
                                            appVM.openDisk(url: item.url)
                                        } label: {
                                            Label("Open Disk Image", systemImage: "opticaldisc")
                                        }
                                    }

                                    Button {
                                        if let data = try? Data(contentsOf: item.url) {
                                            appVM.viewFile(name: item.name, data: data)
                                        }
                                    } label: {
                                        Label(isSupportedImage(item.name) ? "View Image" : "View File", systemImage: "eye")
                                    }

                                    Button {
                                        unpackLocalFile(item)
                                    } label: {
                                        Label("Unpack / Extract (rg-pack)…", systemImage: "bolt.fill")
                                    }

                                    Divider()
                                }

                                Button {
                                    let targets = vm.selectedItems.contains(item) ? vm.selectedItems : [item]
                                    Task {
                                        diskPaneVM.isLoading = true
                                        for target in targets {
                                            do {
                                                try await diskPaneVM.importFile(url: target.url)
                                            } catch {
                                                diskPaneVM.errorMessage = error.localizedDescription
                                            }
                                        }
                                        diskPaneVM.refresh()
                                        diskPaneVM.isLoading = false
                                    }
                                } label: {
                                    Label("Copy to Right", systemImage: "arrow.right.doc.on.doc")
                                }
                                .disabled(appVM.openDiskImage == nil)

                                Button {
                                    let targets = vm.selectedItems.contains(item) ? vm.selectedItems : [item]
                                    Task {
                                        diskPaneVM.isLoading = true
                                        for target in targets {
                                            do {
                                                try await diskPaneVM.importFile(url: target.url)
                                                try? FileManager.default.removeItem(at: target.url)
                                            } catch {
                                                diskPaneVM.errorMessage = error.localizedDescription
                                            }
                                        }
                                        diskPaneVM.refresh()
                                        vm.refresh()
                                        diskPaneVM.isLoading = false
                                    }
                                } label: {
                                    Label("Move to Right", systemImage: "arrow.right")
                                }
                                .disabled(appVM.openDiskImage == nil)

                                Divider()

                                Button {
                                    TextInputDialog.show(
                                        title: "Rename",
                                        placeholder: item.name,
                                        defaultValue: item.name,
                                        confirmLabel: "Rename"
                                    ) { newName in
                                        guard let newName, !newName.isEmpty else { return }
                                        let parent = item.url.deletingLastPathComponent()
                                        let dest = parent.appendingPathComponent(newName)
                                        do {
                                            try FileManager.default.moveItem(at: item.url, to: dest)
                                            vm.refresh()
                                        } catch {
                                            appVM.presentError(error)
                                        }
                                    }
                                } label: {
                                    Label("Rename", systemImage: "pencil")
                                }

                                Button(role: .destructive) {
                                    let targets = vm.selectedItems.contains(item) ? vm.selectedItems : [item]
                                    for target in targets {
                                        do {
                                            try FileManager.default.removeItem(at: target.url)
                                        } catch {
                                            appVM.presentError(error)
                                        }
                                    }
                                    vm.refresh()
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
        .dropDestination(for: URL.self) { urls, _ in
            let destDir = vm.currentURL
            Task {
                let isFromDiskSelection = urls.contains { url in
                    url.path.contains(NSTemporaryDirectory()) &&
                    diskPaneVM.selectedEntries.contains { $0.displayName == url.lastPathComponent }
                }
                
                if isFromDiskSelection && !diskPaneVM.selectedEntries.isEmpty {
                    diskPaneVM.isLoading = true
                    for entry in diskPaneVM.selectedEntries {
                        do {
                            try await diskPaneVM.extractEntry(entry, to: destDir)
                        } catch {
                            appVM.presentError(error)
                        }
                    }
                    diskPaneVM.isLoading = false
                } else {
                    for url in urls {
                        let dest = destDir.appendingPathComponent(url.lastPathComponent)
                        if FileManager.default.fileExists(atPath: dest.path) {
                            let shouldOverwrite = await OverwriteDialog.ask(fileName: url.lastPathComponent)
                            if !shouldOverwrite { continue }
                            try? FileManager.default.removeItem(at: dest)
                        }
                        do {
                            try FileManager.default.copyItem(at: url, to: dest)
                        } catch {
                            appVM.presentError(error)
                        }
                    }
                }
                vm.refresh()
            }
            return true
        } isTargeted: { targeted in
            dragOver = targeted
        }
        .overlay(
            dragOver ? RoundedRectangle(cornerRadius: 4).stroke(.blue, lineWidth: 2).opacity(0.8) : nil
        )
        .contextMenu {
            Button {
                TextInputDialog.show(
                    title: "New Folder",
                    placeholder: "New Folder",
                    confirmLabel: "Create"
                ) { name in
                    guard let name, !name.isEmpty else { return }
                    let newDirURL = vm.currentURL.appendingPathComponent(name)
                    do {
                        try FileManager.default.createDirectory(at: newDirURL, withIntermediateDirectories: true)
                        vm.refresh()
                    } catch {
                        appVM.presentError(error)
                    }
                }
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
        }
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

            HStack(spacing: 4) {
                sortIndicator(for: .size)
                Text("Size")
            }
            .frame(width: 72, alignment: .trailing)
            .contentShape(Rectangle())
            .onTapGesture { vm.setSort(.size) }

            HStack(spacing: 4) {
                Text("Modified")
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
    private func sortIndicator(for col: LocalPaneViewModel.SortColumn) -> some View {
        if vm.sortColumn == col {
            Image(systemName: vm.sortAscending ? "chevron.up" : "chevron.down")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Unpack Local File

    private func unpackLocalFile(_ item: LocalItem) {
        let fileURL = item.url
        let currentDir = vm.currentURL
        Task {
            guard let data = try? Data(contentsOf: fileURL) else { return }
            let info = await Task.detached(priority: .userInitiated) {
                RGPackService.shared.inspect(data: data)
            }.value

            guard let info else {
                appVM.presentError(RGPackError.executionFailed("\(item.name) is not a recognized Atari packed file or archive."))
                return
            }

            if info.isArchive {
                SavePanel.showDirectoryPicker(
                    title: "Extract \(info.displayName) To…",
                    initialDirectory: currentDir
                ) { destDir in
                    guard let destDir else { return }
                    Task {
                        do {
                            try await Task.detached(priority: .userInitiated) {
                                try RGPackService.shared.extractArchive(data: data, to: destDir)
                            }.value
                            vm.refresh()
                        } catch {
                            appVM.presentError(error)
                        }
                    }
                }
            } else if info.isUnpackableFile || info.kind == .picture {
                do {
                    let unpacked = try await Task.detached(priority: .userInitiated) {
                        try RGPackService.shared.unpack(data: data, isExecutable: info.isExecutable)
                    }.value
                    SavePanel.showGenericSave(suggestedName: item.name, title: "Save Unpacked File (\(info.displayName))") { destURL in
                        guard let destURL else { return }
                        do {
                            try unpacked.write(to: destURL)
                            vm.refresh()
                        } catch {
                            appVM.presentError(error)
                        }
                    }
                } catch {
                    appVM.presentError(error)
                }
            } else {
                appVM.presentError(RGPackError.executionFailed("\(info.displayName) requires a decryption key to unpack."))
            }
        }
    }

    // MARK: - Helpers

    private func sidebarIcon(for name: String) -> String {
        switch name.lowercased() {
        case "home":      return "house.fill"
        case "desktop":   return "desktopcomputer"
        case "documents": return "doc.fill"
        case "downloads": return "arrow.down.circle.fill"
        default:          return "folder.fill"
        }
    }

    private func isDiskImageFile(_ filename: String) -> Bool {
        let ext = (filename as NSString).pathExtension.lowercased()
        return ["st", "msa", "stx", "dim", "ahd"].contains(ext)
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

// MARK: - SidebarSection / Row

struct SidebarSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 2)
            content()
        }
    }
}

struct SidebarRow: View {
    let icon: String
    let label: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .frame(width: 14)
                    .foregroundStyle(isSelected ? .white : .accentColor)
                Text(label)
                    .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? .white : .primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? Color.accentColor : (isHovered ? Color.primary.opacity(0.06) : Color.clear))
            )
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .onHover { isHovered = $0 }
    }
}
