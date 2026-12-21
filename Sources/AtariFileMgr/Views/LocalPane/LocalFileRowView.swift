// LocalFileRowView.swift — AtariFileMgr
// A single row in the local macOS filesystem pane.

import SwiftUI

struct LocalFileRowView: View {
    let item: LocalItem
    let isSelected: Bool

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            // Icon
            Image(systemName: item.systemImage)
                .font(.system(size: 13))
                .frame(width: 16)
                .foregroundStyle(item.isDirectory ? .yellow : .blue)

            // Name
            Text(item.name)
                .font(.system(size: 12))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Size
            Text(item.sizeString)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)

            // Date
            Text(item.dateString)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.20) : (isHovered ? Color.primary.opacity(0.05) : Color.clear))
                .padding(.horizontal, 4)
        )
        .onHover { isHovered = $0 }
    }
}
