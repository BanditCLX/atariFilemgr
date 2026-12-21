// CleanUIControls.swift — AtariFileMgr
// Shared, native-feeling macOS UI components for toolbar buttons, cards, and format badges.

import SwiftUI

// MARK: - HoverToolbarButton

struct HoverToolbarButton: View {
    let icon: String
    let label: String
    let tooltip: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    init(icon: String, label: String, tooltip: String? = nil, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.tooltip = tooltip ?? label
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .medium))
                if !label.isEmpty {
                    Text(label)
                        .font(.system(size: 12, weight: .medium))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered && isEnabled ? Color.primary.opacity(0.08) : Color.clear)
            )
            .foregroundStyle(isEnabled ? .primary : .tertiary)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .help(tooltip)
    }
}

// MARK: - HoverIconButton

struct HoverIconButton: View {
    let icon: String
    let tooltip: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered && isEnabled ? Color.primary.opacity(0.08) : Color.clear)
                )
                .foregroundStyle(isEnabled ? .primary : .tertiary)
                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .help(tooltip)
    }
}

// MARK: - InspectorCard

struct InspectorCard<Content: View>: View {
    let title: String?
    @ViewBuilder let content: () -> Content

    init(title: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor).opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color(NSColor.separatorColor).opacity(0.35), lineWidth: 1)
        )
    }
}

// MARK: - FormatBadgePill

struct FormatBadgePill: View {
    let info: AtariPackedInfo

    private var tintColor: Color {
        switch info.kind {
        case .packer:
            return info.isEncryptedContainer ? .gray : .orange
        case .protection:
            return .purple
        case .archive:
            return .indigo
        case .picture:
            return .blue
        case .directorySummary:
            return .teal
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            if info.isArchive {
                Image(systemName: "archivebox.fill")
                    .font(.system(size: 8.5))
            } else if info.kind == .protection {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 8.5))
            } else if info.kind == .directorySummary {
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: 8.5))
            } else {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 8))
            }
            Text(info.shortBadge)
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .lineLimit(1)
        }
        .foregroundStyle(tintColor)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(
            Capsule(style: .continuous)
                .fill(tintColor.opacity(0.13))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(tintColor.opacity(0.28), lineWidth: 0.5)
        )
    }
}
