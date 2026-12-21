// PhysicalLayoutInfoPane.swift — AtariFileMgr
// Pane on the right: displays boot sector info, cluster allocation map, and boot sector controls.

import SwiftUI

struct PhysicalLayoutInfoPane: View {
    @ObservedObject var vm: DiskPaneViewModel
    @EnvironmentObject var appVM: AppViewModel

    @State private var oemIDInput: String = ""

    private var fs: GEMDOSFilesystem? { appVM.filesystem }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if let fs = fs {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        diskParametersSection(fs: fs)
                        oemAndBootSection(fs: fs)
                        spaceUtilizedSection(fs: fs)
                        clusterMapSection(fs: fs)
                    }
                    .padding(12)
                }
            } else {
                emptyState
            }
        }
        .background(Color(NSColor.windowBackgroundColor))
        .onAppear {
            if let fs = fs {
                oemIDInput = fs.bootSector.oemName.trimmingCharacters(in: .whitespaces)
            }
        }
        .onChange(of: appVM.filesystem?.bootSector.oemName) { newName in
            if let name = newName {
                oemIDInput = name.trimmingCharacters(in: .whitespaces)
            }
        }
    }

    // MARK: - Header bar

    private var headerBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Text("Disk Inspector")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            Spacer()
            if let fs = appVM.filesystem, fs.isNonDOSDisk {
                Text("Custom Boot")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule(style: .continuous).fill(Color.orange.opacity(0.12)))
            }
            if let img = appVM.openDiskImage {
                Text(img.formatName)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.06)))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(.bar)
    }

    // MARK: - Subviews

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text("No Disk Loaded")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func diskParametersSection(fs: GEMDOSFilesystem) -> some View {
        InspectorCard(title: "Image & Geometry") {
            Text(appVM.diskSourceURL?.lastPathComponent ?? "New Disk")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .lineLimit(1)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    ParameterCell(label: "Logical Cap", value: formatBytes(fs.bootSector.totalSectors * 512))
                    ParameterCell(label: "Physical Size", value: formatBytes(fs.totalBytes))
                }
                GridRow {
                    ParameterCell(label: "Sect / Cluster", value: "\(fs.bootSector.sectorsPerCluster)")
                    ParameterCell(label: "Bytes / Sector", value: "\(fs.bootSector.bytesPerSector)")
                }
                GridRow {
                    ParameterCell(label: "Sect / FAT", value: "\(fs.bootSector.sectorsPerFAT)")
                    ParameterCell(label: "FAT Copies", value: "\(fs.bootSector.fatCount)")
                }
                if let geo = appVM.openDiskImage?.geometry {
                    GridRow {
                        ParameterCell(label: "Tracks / Sides", value: "\(geo.tracks) / \(geo.sides)")
                        ParameterCell(label: "Sect / Track", value: "\(geo.sectorsPerTrack) (\(geo.totalSectors) total)")
                    }
                }
            }
        }
    }

    private func oemAndBootSection(fs: GEMDOSFilesystem) -> some View {
        InspectorCard(title: "Boot Sector & OEM") {
            HStack(spacing: 8) {
                Text("OEM ID")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("ATARI", text: $oemIDInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: 110)
                    .onChange(of: oemIDInput) { newValue in
                        oemIDInput = String(newValue.prefix(8))
                    }
                Button("Set") {
                    vm.setOEMName(oemIDInput)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            HStack(spacing: 8) {
                StatusDotPill(label: "Boot Code", active: fs.bootSector.hasBootCode)
                StatusDotPill(label: "Bootable", active: fs.bootSector.isBootable)
            }

            HStack(spacing: 6) {
                Button("Make Bootable") {
                    vm.makeBootable()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(fs.bootSector.isBootable)

                Button("View Boot") {
                    appVM.viewHex(name: "BOOTSECTOR.BIN", data: fs.bootSector.rawData)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Install Boot") {
                    vm.installStandardBootCode()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func spaceUtilizedSection(fs: GEMDOSFilesystem) -> some View {
        let total = fs.effectiveClusterCount
        let free = fs.clusterSize > 0 ? min(total, fs.freeBytes / fs.clusterSize) : 0
        let used = max(0, total - free)
        let percentage = total > 0 ? max(0.0, min(100.0, (Double(used) / Double(total)) * 100.0)) : 0.0

        let clusterSizeKB = max(1, fs.clusterSize / 1024)
        let usedKB = used * clusterSizeKB
        let totalKB = total * clusterSizeKB
        let freeKB = free * clusterSizeKB

        return InspectorCard(title: "Storage Utilization") {
            if fs.isNonDOSDisk {
                Text("Non-GEMDOS disk — FAT12 cluster usage is not applicable.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Text("\(usedKB) KB used of \(totalKB) KB")
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                    Text(String(format: "%.1f%%", percentage))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                ProgressView(value: percentage, total: 100.0)
                    .progressViewStyle(.linear)

                HStack {
                    Text("\(used) / \(total) clusters")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(free) free (\(freeKB) KB)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func clusterMapSection(fs: GEMDOSFilesystem) -> some View {
        let isHoverActive = vm.hoveredEntry != nil
        return InspectorCard {
            if fs.isNonDOSDisk || fs.effectiveClusterCount <= 0 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Cluster Allocation Map")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("Cluster map unavailable for non-GEMDOS disks.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            } else {
                ClusterAllocationMapView(
                    totalClusters: fs.effectiveClusterCount,
                    selectedEntryClusters: isHoverActive ? [] : vm.selectedEntryClusters,
                fs: fs,
                onHoverCluster: { cluster, isHovering in
                    if isHovering {
                        if !vm.selectedEntries.isEmpty {
                            vm.selectedEntries.removeAll()
                        }
                        if let result = vm.findEntry(forCluster: cluster) {
                            vm.hoveredEntry = result.entry
                        } else {
                            vm.hoveredEntry = nil
                        }
                    } else {
                        vm.hoveredEntry = nil
                    }
                },
                onHoverMap: {
                    if !vm.selectedEntries.isEmpty {
                        vm.selectedEntries.removeAll()
                    }
                },
                onTapCluster: { cluster in
                    vm.openClusterFileInHexEditor(cluster: cluster)
                },
                hoverTextProvider: { cluster in
                    let fatVal = fs.getFatEntry(for: cluster)
                    if fatVal == 0x000 {
                        return "Clust \(cluster): Free"
                    } else if fatVal == 0xFF7 {
                        return "Clust \(cluster): Bad"
                    }
                    if let result = vm.findEntry(forCluster: cluster) {
                        let status = result.isDeleted ? "Deleted" : (result.entry.isDirectory ? "Directory" : "Allocated")
                        let sizeStr = result.entry.isDirectory ? "" : " (\(result.entry.sizeString))"
                        return "Clust \(cluster): \(result.entry.displayName)\(sizeStr) · \(status)"
                    }
                    return "Clust \(cluster): Allocated"
                },
                clustersForClusterOwner: { cluster in
                    if let result = vm.findEntry(forCluster: cluster) {
                        let chain = fs.getClusterChain(for: result.entry, isDeleted: result.isDeleted)
                        return Set(chain)
                    }
                    return []
                }
            ).equatable()
            }
        }
    }

    // MARK: - Helpers

    private func formatBytes(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        return String(format: "%.1f KB", Double(bytes) / 1024.0)
    }

    private func formatBytes<T: BinaryInteger>(_ bytes: T) -> String {
        formatBytes(Int(bytes))
    }
}

// MARK: - ClusterAllocationMapView

struct ClusterAllocationMapView: View, Equatable {
    let totalClusters: Int
    let selectedEntryClusters: Set<UInt16>
    let fs: GEMDOSFilesystem
    let onHoverCluster: (UInt16, Bool) -> Void
    let onHoverMap: (() -> Void)?
    let onTapCluster: (UInt16) -> Void
    let hoverTextProvider: (UInt16) -> String
    let clustersForClusterOwner: (UInt16) -> Set<UInt16>

    @State private var hoveredCluster: Int? = nil

    static func == (lhs: ClusterAllocationMapView, rhs: ClusterAllocationMapView) -> Bool {
        return lhs.totalClusters == rhs.totalClusters &&
               lhs.selectedEntryClusters == rhs.selectedEntryClusters &&
               lhs.fs === rhs.fs
    }

    var body: some View {
        let hoveredChain: Set<UInt16> = {
            guard let hc = hoveredCluster else { return [] }
            return clustersForClusterOwner(UInt16(hc))
        }()
        
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Cluster Allocation Map")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
            }

            Text(hoverText)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(height: 15, alignment: .leading)
                .padding(.bottom, 4)

            let columns = Array(repeating: GridItem(.flexible(minimum: 2, maximum: 15), spacing: 1.5), count: 36)

            LazyVGrid(columns: columns, spacing: 1.5) {
                ForEach(0..<totalClusters, id: \.self) { index in
                    let cluster = UInt16(index + 2)
                    let fatVal = fs.getFatEntry(for: cluster)
                    let isFree = fatVal == 0x000
                    let isBad = fatVal == 0xFF7
                    let isSelected = selectedEntryClusters.contains(cluster)
                    let isHoveredOwner = hoveredChain.contains(cluster)
                    let isHighlighted = isSelected || isHoveredOwner

                    let cellColor: Color = {
                        if isHighlighted { return Color.accentColor }
                        if isBad { return Color.red }
                        if isFree { return Color.gray.opacity(0.12) }
                        return Color.gray.opacity(0.55)
                    }()

                    let strokeColor: Color = {
                        if isHighlighted { return Color.accentColor }
                        if isBad { return Color.red }
                        return Color(NSColor.textColor).opacity(0.18)
                    }()

                    RoundedRectangle(cornerRadius: 1.0)
                        .fill(cellColor)
                        .overlay(
                            RoundedRectangle(cornerRadius: 1.0)
                                .stroke(strokeColor, lineWidth: isHighlighted ? 0.8 : 0.4)
                        )
                        .frame(height: 6)
                        .onHover { isHovering in
                            if isHovering {
                                hoveredCluster = Int(cluster)
                            } else {
                                if hoveredCluster == Int(cluster) {
                                    hoveredCluster = nil
                                }
                            }
                            onHoverCluster(cluster, isHovering)
                        }
                        .onTapGesture {
                            onTapCluster(cluster)
                        }
                }
            }
            .id(selectedEntryClusters) // Forces immediate redraw when selection changes

            HStack(spacing: 10) {
                ClusterLegendDot(color: .gray.opacity(0.55), label: "Used")
                ClusterLegendDot(color: .accentColor, label: "Selected")
                ClusterLegendDot(color: .gray.opacity(0.18), label: "Free")
                ClusterLegendDot(color: .red, label: "Bad")
            }
            .padding(.top, 6)
        }
        .onHover { isHovering in
            if isHovering {
                onHoverMap?()
            }
        }
    }

    private var hoverText: String {
        guard let clusterNum = hoveredCluster else { return "Hover a cluster to inspect" }
        return hoverTextProvider(UInt16(clusterNum))
    }
}

// MARK: - Inspector Helpers

private struct ParameterCell: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
        }
    }
}

private struct StatusDotPill: View {
    let label: String
    let active: Bool

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(active ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(active ? .primary : .secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }
}

private struct ClusterLegendDot: View {
    let color: Color
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
        }
    }
}
