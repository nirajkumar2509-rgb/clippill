import SwiftUI

/// The picture for an item: the image itself, the file's own icon, or a plain symbol
/// for text and links. Kept neutral on purpose: colour comes only from real content.
struct ItemIcon: View {
    let item: ClipItem
    let model: AppModel
    var size: CGFloat = 32

    var body: some View {
        content
            .frame(width: size, height: size)
    }

    @ViewBuilder
    private var content: some View {
        let corner = size * 0.24
        switch item.kind {
        case .image:
            if let image = model.thumbnail(for: item) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            } else {
                tile(corner: corner)
            }
        case .file:
            if let path = item.fileURLs?.first, let icon = Icons.file(path) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
            } else {
                tile(corner: corner)
            }
        case .text, .link:
            tile(corner: corner)
        }
    }

    private func tile(corner: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(Color.primary.opacity(0.06))
            .overlay(
                Image(systemName: item.kind.symbol)
                    .font(.system(size: size * 0.4, weight: .regular))
                    .foregroundStyle(.secondary)
            )
    }
}

/// A row in the history window.
struct ItemRow: View {
    let item: ClipItem
    let model: AppModel
    let isSelected: Bool
    var isUnavailable = false

    var body: some View {
        HStack(spacing: 12) {
            ItemIcon(item: item, model: model, size: 34)
                .opacity(isUnavailable ? 0.4 : 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isUnavailable ? .secondary : .primary)
                    .lineLimit(2)
                HStack(spacing: 5) {
                    Text(details)
                        .lineLimit(1)
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if item.pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(45))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected ? Color.primary.opacity(0.09) : Color.clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var details: String {
        var parts: [String] = isUnavailable ? ["Unavailable"] : []
        if let host = item.linkHost { parts.append(host) }
        if let app = Icons.app(item.sourceApp)?.name { parts.append(app) }
        parts.append(RelativeTime.string(for: item.createdAt))
        return parts.joined(separator: " · ")
    }
}
