import SwiftUI
import AppKit
import ZenithCore

// MARK: - Shelf Item Card View with Rich Thumbnail & Preview Triggers

@MainActor
@Observable
final class IslandCardHoverState {
    var isHovered: Bool = false
}

@MainActor
@Observable
final class IslandCardThumbnailLoader {
    var image: CGImage?

    func load(for item: IslandDropItem) async {
        guard item.isImageFile, let url = item.fileURL else { return }
        if let cached = ImageThumbnailService.shared.cachedThumbnail(for: item.id) {
            self.image = cached
            return
        }
        let thumb = await ImageThumbnailService.shared.thumbnail(for: item.id, url: url, maxPixelDimension: 64)
        self.image = thumb
    }
}

public struct IslandDropItemCardView: View {
    public let item: IslandDropItem
    public let islandState: ZenithIslandState
    public var onCopy: () -> Void
    public var makeItemProvider: () -> NSItemProvider

    @State private var hoverState = IslandCardHoverState()
    @State private var loader = IslandCardThumbnailLoader()

    public init(
        item: IslandDropItem,
        islandState: ZenithIslandState,
        onCopy: @escaping () -> Void,
        makeItemProvider: @escaping () -> NSItemProvider
    ) {
        self.item = item
        self.islandState = islandState
        self.onCopy = onCopy
        self.makeItemProvider = makeItemProvider
    }

    private var isCurrentlyPreviewed: Bool {
        islandState.previewItem?.id == item.id
    }

    public var body: some View {
        VStack(spacing: 3) {
            ZStack(alignment: .topTrailing) {
                thumbnailBox

                // Delete individual item button
                Button {
                    islandState.removeItem(id: item.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.55))
                }
                .buttonStyle(.plain)
                .offset(x: 5, y: -4)
                .help("Remove from Shelf")
                .accessibilityLabel("Remove \(item.name) from the shelf")

                // Quick preview eye button on hover or active preview
                if hoverState.isHovered || isCurrentlyPreviewed {
                    Button {
                        islandState.togglePreview(for: item)
                    } label: {
                        ZStack {
                            Circle()
                                .fill(Color.black.opacity(0.8))
                                .frame(width: 17, height: 17)
                            Image(systemName: "eye.fill")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }
                    .buttonStyle(.plain)
                    .offset(x: -16, y: 16)
                    .help("Quick Preview")
                    .accessibilityLabel(isCurrentlyPreviewed ? "Close preview" : "Preview \(item.name)")
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }
            }

            Text(item.name)
                .font(.system(size: 9.5, weight: .regular))
                .foregroundColor(.white.opacity(0.85))
                .lineLimit(1)
                .frame(width: 60)
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isCurrentlyPreviewed ? ZenithTheme.accent.opacity(0.2) : (hoverState.isHovered ? Color.white.opacity(0.08) : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isCurrentlyPreviewed ? ZenithTheme.accent : Color.clear, lineWidth: 1.2)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                hoverState.isHovered = hovering
            }
        }
        .onTapGesture(count: 2) {
            islandState.togglePreview(for: item)
        }
        .onTapGesture(count: 1) {
            onCopy()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.name)
        .accessibilityHint("Click to copy, double-click to preview, or drag it out")
        .accessibilityAction(named: "Copy") { onCopy() }
        .accessibilityAction(named: "Preview") { islandState.togglePreview(for: item) }
        .onDrag {
            islandState.beginDragOut()
            return makeItemProvider()
        }
        .contextMenu {
            Button {
                islandState.togglePreview(for: item)
            } label: {
                Label("Quick Preview", systemImage: "eye.fill")
            }

            if let url = item.fileURL {
                if url.isFileURL && url.hasDirectoryPath {
                    Button {
                        islandState.close()
                        PhotoCleanerWindowController.shared.drop([url])
                    } label: {
                        Label("Clean Photos", systemImage: "photo.stack.fill")
                    }
                }
                Button {
                    IslandQuickLookCoordinator.shared.openQuickLook(for: url)
                } label: {
                    Label("Quick Look in macOS (Space)", systemImage: "macwindow")
                }

                Button {
                    ShelfFileStore.shared.keepUntilQuit(url)
                    NSWorkspace.shared.open(url)
                } label: {
                    Label("Open with Default App", systemImage: "arrow.up.forward.app")
                }

                Button {
                    ShelfFileStore.shared.keepUntilQuit(url)
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } label: {
                    Label("Reveal in Finder", systemImage: "folder")
                }

                Divider()

                if url.pathExtension.lowercased() == "app" {
                    Button {
                        IslandAppActionCoordinator.shared.confirmAndUninstall(appAt: url) {
                            islandState.removeItem(id: item.id)
                        }
                    } label: {
                        Label("Deep Uninstall App & Leftovers", systemImage: "trash.fill")
                    }

                    Button {
                        IslandAppActionCoordinator.shared.confirmAndSlim(appAt: url)
                    } label: {
                        Label("Slim Universal App (Strip Intel code)", systemImage: "scissors")
                    }

                    Divider()
                }
            }

            Button {
                onCopy()
            } label: {
                Label("Copy to Clipboard", systemImage: "doc.on.clipboard")
            }

            Button(role: .destructive) {
                islandState.removeItem(id: item.id)
            } label: {
                Label("Remove from Shelf", systemImage: "xmark")
            }
        }
        .task(id: item.id) {
            await loader.load(for: item)
        }
    }

    private var thumbnailBox: some View {
        Group {
            if item.isImageFile {
                if let thumb = loader.image {
                    Image(decorative: thumb, scale: 2.0)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 32, height: 32)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(Color.white.opacity(0.18), lineWidth: 0.5)
                        )
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                            .frame(width: 32, height: 32)
                        Image(systemName: "photo")
                            .font(.system(size: 14))
                            .foregroundColor(.white.opacity(0.4))
                    }
                }
            } else if let url = item.fileURL {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 30, height: 30)
            } else {
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 26))
                    .foregroundColor(.white.opacity(0.85))
                    .frame(width: 30, height: 30)
            }
        }
    }
}
