// MainWindowView.swift — AtariFileMgr
// Root view: full application layout with toolbar, dual-pane file manager,
// bottom action bar, and status bar.

import SwiftUI
import UniformTypeIdentifiers

struct MainWindowView: View {
    @EnvironmentObject var appVM: AppViewModel
    @StateObject private var localVM  = LocalPaneViewModel()
    @StateObject private var diskVM   = DiskPaneViewModel(appViewModel: AppViewModel.shared)

    // Dialogs
    @State private var showNewDisk     = false
    @State private var showProperties  = false
    @State private var showAbout       = false
    @State private var showInspector   = true
    @State private var splitFraction1: CGFloat = 0.32
    @State private var splitFraction2: CGFloat = 0.68
    @State private var isHoveringDivider1 = false
    @State private var isHoveringDivider2 = false

    var body: some View {
        VStack(spacing: 0) {
            // ── Main toolbar ──────────────────────────────────────────────
            mainToolbar

            Divider()

            GeometryReader { geo in
                HStack(spacing: 0) {
                    LocalPaneView(vm: localVM, diskPaneVM: diskVM)
                        .frame(width: geo.size.width * splitFraction1)

                    dividerHandle1(in: geo)

                    DiskPaneView(vm: diskVM, localVM: localVM)
                        .frame(maxWidth: .infinity)

                    if showInspector {
                        dividerHandle2(in: geo)

                        PhysicalLayoutInfoPane(vm: diskVM)
                            .frame(width: geo.size.width * (1.0 - splitFraction2))
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .coordinateSpace(name: "splitContainer")
                .frame(maxHeight: .infinity)
            }

            // ── Status bar ────────────────────────────────────────────────
            Divider()
            statusBar
        }
        .background(WindowAccessor())
        .sheet(isPresented: $showNewDisk)   { NewDiskSheetView(isPresented: $showNewDisk).environmentObject(appVM) }
        .sheet(isPresented: $showProperties) { propertiesSheet }
        .sheet(isPresented: $showAbout)      { aboutSheet }
        .onChange(of: appVM.showViewer) { show in
            if show, let name = appVM.viewerImageName, let data = appVM.viewerImageData {
                AtariSTImageViewerWindowManager.shared.show(filename: name, fileData: data, initialMode: appVM.viewerInitialMode)
            } else if !show {
                AtariSTImageViewerWindowManager.shared.close()
            }
        }
        .alert("Error", isPresented: $appVM.showError) {
            Button("OK") { appVM.showError = false }
        } message: {
            Text(appVM.errorMessage ?? "An unknown error occurred.")
        }
        .onReceive(NotificationCenter.default.publisher(for: .showNewDisk))  { _ in
            Task {
                if await appVM.checkDiscardChanges() {
                    showNewDisk = true
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .showOpenDisk)) { _ in
            Task {
                if await appVM.checkDiscardChanges() {
                    openDisk()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .showSaveAs))   { _ in saveAs() }
        .onReceive(NotificationCenter.default.publisher(for: .showAbout))    { _ in showAbout = true }
        .onReceive(NotificationCenter.default.publisher(for: .diskLoaded))   { _ in diskVM.navigateToRoot() }
    }

    // MARK: - Main toolbar

    private var mainToolbar: some View {
        HStack(spacing: 4) {
            // App icon
            if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "png") ??
                         Bundle.module.url(forResource: "AppIcon", withExtension: "png"),
               let nsImage = NSImage(contentsOf: url) {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 20, height: 20)
                    .padding(.trailing, 4)
            }

            // File group
            HoverToolbarButton(icon: "plus.square", label: "New", tooltip: "New Disk Image (⌘N)") {
                Task {
                    if await appVM.checkDiscardChanges() {
                        showNewDisk = true
                    }
                }
            }

            HoverToolbarButton(icon: "folder", label: "Open", tooltip: "Open Disk Image (⌘O)") {
                Task {
                    if await appVM.checkDiscardChanges() {
                        openDisk()
                    }
                }
            }

            if !appVM.recentFiles.isEmpty {
                Menu {
                    ForEach(appVM.recentFiles, id: \.self) { url in
                        Button(url.lastPathComponent) {
                            appVM.openDisk(url: url)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "clock")
                            .font(.system(size: 12, weight: .medium))
                        Text("Recent")
                            .font(.system(size: 12, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Open Recent Disk Image")
            }

            Divider()
                .frame(height: 16)
                .padding(.horizontal, 4)

            // Save group
            HoverToolbarButton(icon: "square.and.arrow.down", label: "Save", tooltip: "Save Disk Image (⌘S)") {
                if appVM.diskSourceURL != nil { appVM.save() }
                else { saveAs() }
            }
            .disabled(appVM.openDiskImage == nil)

            HoverToolbarButton(icon: "square.and.arrow.down.on.square", label: "Save As", tooltip: "Save Disk Image As… (⇧⌘S)") {
                saveAs()
            }
            .disabled(appVM.openDiskImage == nil)

            Spacer()

            // Dirty indicator pill
            if appVM.isDirty {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                    Text("Unsaved")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.orange)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule(style: .continuous).fill(Color.orange.opacity(0.12)))
                .help("Disk image has unsaved changes")
            }

            HoverIconButton(
                icon: "sidebar.right",
                tooltip: showInspector ? "Hide Disk Inspector" : "Show Disk Inspector"
            ) {
                withAnimation(.easeInOut(duration: 0.18)) {
                    showInspector.toggle()
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
    }

    // MARK: - Divider handle (resizable pane split)

    private func dividerHandle1(in geo: GeometryProxy) -> some View {
        ZStack {
            Rectangle()
                .fill(Color.clear)
                .frame(width: 7)
            Rectangle()
                .fill(isHoveringDivider1 ? Color.accentColor.opacity(0.6) : Color(NSColor.separatorColor).opacity(0.7))
                .frame(width: isHoveringDivider1 ? 2 : 1)
        }
        .contentShape(Rectangle())
        .layoutPriority(1)
        .gesture(
            DragGesture(coordinateSpace: .named("splitContainer"))
                .onChanged { value in
                    let maxFrac = showInspector ? splitFraction2 - 0.15 : 0.80
                    let newFraction = value.location.x / geo.size.width
                    splitFraction1 = max(0.18, min(maxFrac, newFraction))
                }
        )
        .onHover { inside in
            isHoveringDivider1 = inside
            if inside {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
    }

    private func dividerHandle2(in geo: GeometryProxy) -> some View {
        ZStack {
            Rectangle()
                .fill(Color.clear)
                .frame(width: 7)
            Rectangle()
                .fill(isHoveringDivider2 ? Color.accentColor.opacity(0.6) : Color(NSColor.separatorColor).opacity(0.7))
                .frame(width: isHoveringDivider2 ? 2 : 1)
        }
        .contentShape(Rectangle())
        .layoutPriority(1)
        .gesture(
            DragGesture(coordinateSpace: .named("splitContainer"))
                .onChanged { value in
                    let newFraction = value.location.x / geo.size.width
                    splitFraction2 = max(splitFraction1 + 0.18, min(0.84, newFraction))
                }
        )
        .onHover { inside in
            isHoveringDivider2 = inside
            if inside {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
    }

    // MARK: - Status bar

    private var statusBar: some View {
        HStack(spacing: 12) {
            // Left pane status
            Label {
                Text(localVM.currentURL.path)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } icon: {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider().frame(height: 12)

            // Right pane status
            Label {
                Text(diskVM.diskInfoString)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } icon: {
                Image(systemName: "opticaldisc")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider().frame(height: 12)

            // Branding / Info trigger
            Button {
                showAbout = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10))
                    Text("v2.0 · Bandit CLiMATiCS")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("About AtariFileMgr & Packer Info")
        }
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(Color(NSColor.windowBackgroundColor))
    }

    // MARK: - Properties sheet

    private var propertiesSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Disk Properties")
                .font(.title2).fontWeight(.semibold)
            Divider()
            if let img = appVM.openDiskImage, let fs = appVM.filesystem {
                let geo = img.geometry
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                    GridRow { Text("Format:").foregroundStyle(.secondary); Text(img.formatName) }
                    GridRow { Text("Geometry:").foregroundStyle(.secondary); Text(geo.description) }
                    GridRow { Text("Total:").foregroundStyle(.secondary); Text("\(geo.totalBytes / 1024) KB") }
                    GridRow { Text("Free:").foregroundStyle(.secondary); Text("\(fs.freeBytes / 1024) KB") }
                    GridRow { Text("Used:").foregroundStyle(.secondary); Text("\(fs.usedBytes / 1024) KB") }
                    GridRow { Text("Cluster:").foregroundStyle(.secondary); Text("\(fs.clusterSize) bytes") }
                }
            }
            Spacer()
            Button("Close") { showProperties = false }
                .frame(maxWidth: .infinity)
        }
        .padding(24)
        .frame(width: 320, height: 280)
    }

    // MARK: - About / Info sheet

    private var aboutSheet: some View {
        VStack(spacing: 16) {
            if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "png") ??
                         Bundle.module.url(forResource: "AppIcon", withExtension: "png"),
               let nsImage = NSImage(contentsOf: url) {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 64, height: 64)
            }

            VStack(spacing: 4) {
                Text("AtariFileMgr")
                    .font(.title2).fontWeight(.bold)
                Text("Version 2.0")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    Text("Made by Bandit / CLiMATiCS ·")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Link("www.climatics.ch", destination: URL(string: "https://www.climatics.ch")!)
                        .font(.system(size: 11))
                }
                .padding(.top, 2)
            }

            InspectorCard(title: "Unpacker Engine") {
                Text("All Atari ST packers, protection envelopes, and retro archive formats are unpacked using Reservoir Gods' rg-pack (v0.4.23).")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Link("Reservoir Gods rg-pack · Packography",
                     destination: URL(string: "https://www.reservoir-gods.com/tools/rg-pack/packography.html")!)
                    .font(.system(size: 11.5, weight: .medium))

                Text("https://www.reservoir-gods.com/tools/rg-pack/packography.html")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
            }

            Button("Close") {
                showAbout = false
            }
            .keyboardShortcut(.escape)
            .buttonStyle(.borderedProminent)
        }
        .padding(24)
        .frame(width: 440)
    }

    // MARK: - Copy/Move helpers

    private var canCopyOrMove: Bool {
        // Can copy from Mac → Disk or Disk → Mac
        !localVM.selectedItems.isEmpty || !diskVM.selectedEntries.isEmpty
    }

    private func copySelection() {
        let localSelected = localVM.selectedItems
        let diskSelected  = diskVM.selectedEntries
        let destMacDir    = localVM.currentURL
        
        Task {
            diskVM.isLoading = true
            // Mac → Disk
            for item in localSelected {
                do {
                    try await diskVM.importFile(url: item.url)
                } catch {
                    diskVM.errorMessage = error.localizedDescription
                }
            }
            // Disk → Mac
            for entry in diskSelected {
                do {
                    try await diskVM.extractEntry(entry, to: destMacDir)
                } catch {
                    diskVM.errorMessage = error.localizedDescription
                }
            }
            diskVM.refresh()
            localVM.refresh()
            diskVM.isLoading = false
        }
    }

    private func moveSelection() {
        let localSelected = localVM.selectedItems
        let diskSelected  = diskVM.selectedEntries
        let destMacDir    = localVM.currentURL
        
        Task {
            diskVM.isLoading = true
            // Mac → Disk (Move)
            for item in localSelected {
                do {
                    try await diskVM.importFile(url: item.url)
                    // Since it's a move, delete from macOS side (simulate)
                    try? FileManager.default.removeItem(at: item.url)
                } catch {
                    diskVM.errorMessage = error.localizedDescription
                }
            }
            // Disk → Mac (Move)
            for entry in diskSelected {
                do {
                    try await diskVM.extractEntry(entry, to: destMacDir)
                    try appVM.filesystem?.delete(entry)
                    appVM.isDirty = true
                } catch {
                    diskVM.errorMessage = error.localizedDescription
                }
            }
            diskVM.refresh()
            localVM.refresh()
            diskVM.isLoading = false
        }
    }

    // MARK: - Open / Save helpers

    /// Opens NSOpenPanel and loads the selected disk image.
    private func openDisk() {
        OpenPanel.show { url in
            guard let url else { return }
            appVM.openDisk(url: url)
        }
    }

    /// Opens NSSavePanel and saves the current image under a new path.
    private func saveAs() {
        guard appVM.openDiskImage != nil else { return }
        let suggestedName = appVM.diskSourceURL?.lastPathComponent ?? "NewDisk.st"
        SavePanel.show(suggestedName: suggestedName) { url in
            guard let url else { return }
            appVM.saveAs(url: url)
        }
    }
}

// MARK: - End of MainWindowView


