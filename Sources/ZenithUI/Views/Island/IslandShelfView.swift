import SwiftUI
import AppKit
import ZenithCore

/// The shelf's card: the files staged on the island, or where to drop them.
struct IslandShelfView: View {
    let islandState: ZenithIslandState

    var body: some View {
        HStack(spacing: 10) {
            if islandState.isDropTargeted {
                emptyShelfGuidance
                Label("Clean Photos", systemImage: "photo.stack.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.blue.opacity(0.3), in: .rect(cornerRadius: 16))
                    .background(PhotoShelfTarget())
            } else if islandState.droppedItems.isEmpty {
                emptyShelfGuidance
            } else {
                populatedShelfDock
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Empty Shelf Guidance

    private var emptyShelfGuidance: some View {
        HStack(spacing: 8) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 14, weight: .regular))
                .foregroundColor(.white.opacity(islandState.isDropTargeted ? 0.85 : 0.4))

            Text(islandState.isDropTargeted ? "Release to stage" : "Drop files here to stage")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white.opacity(islandState.isDropTargeted ? 0.95 : 0.4))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(islandState.isDropTargeted ? 0.09 : 0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    /// Empties the shelf. Several items, or what may exist nowhere else, are not dropped without asking.
    private func clearShelf() {
        let count = islandState.droppedItems.count
        let hasOnlyCopy = islandState.droppedItems.contains { item in
            item.textContent != nil || item.fileURL.map(ShelfFileStore.shared.owns) == true
        }
        if count > 1 || hasOnlyCopy {
            guard DestructiveConfirmation.confirm(
                title: count == 1 ? "Remove 1 item from the shelf?" : "Remove \(count) items from the shelf?",
                message: "Files stay where they are; only their place on the shelf goes. Text snippets, and anything else dropped without a file, are lost.",
                destructiveTitle: "Remove"
            ) else { return }
        }
        islandState.clearAll()
    }

    // MARK: - Populated Shelf Dock

    private var populatedShelfDock: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(islandState.droppedItems) { item in
                        IslandDropItemCardView(
                            item: item,
                            islandState: islandState,
                            onCopy: {
                                copyItemToClipboard(item: item)
                            },
                            makeItemProvider: {
                                makeItemProvider(for: item)
                            }
                        )
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
            )

            // Clear shelf button
            Button {
                clearShelf()
            } label: {
                Image(systemName: "trash.circle.fill")
                    .font(.system(size: 14))
                    .foregroundColor(.white.opacity(0.6))
                    .padding(4)
            }
            .buttonStyle(.plain)
            .help("Remove everything from the shelf")
            .accessibilityLabel("Clear the shelf")
        }
    }

    private func copyItemToClipboard(item: IslandDropItem) {
        let pboard = NSPasteboard.general
        pboard.clearContents()
        if let url = item.fileURL {
            pboard.writeObjects([url as NSURL, url.path as NSString])
            ShelfFileStore.shared.keepUntilQuit(url)
            ToastHUDController.shared.show(message: "Copied \(item.name)", icon: "doc.on.clipboard")
        } else if let text = item.textContent {
            pboard.setString(text, forType: .string)
            ToastHUDController.shared.show(message: "Copied to Clipboard", icon: "doc.on.clipboard")
        }
    }

    private func makeItemProvider(for item: IslandDropItem) -> NSItemProvider {
        if let url = item.fileURL {
            ShelfFileStore.shared.keepUntilQuit(url)
            let provider = NSItemProvider()
            // 1. URL representation (Standard for Finder, Telegram, Slack, Desktop, Notes)
            provider.registerObject(url as NSURL, visibility: .all)
            // 2. Plain text path (Fallback for web chat inputs, terminal, code editors)
            provider.registerObject(url.path as NSString, visibility: .all)

            // 3. Regular file data representation (only if not an app bundle or directory)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue {
                provider.registerFileRepresentation(forTypeIdentifier: "public.item", fileOptions: [], visibility: .all) { completion in
                    completion(url, false, nil)
                    return nil
                }
            }
            return provider
        } else if let text = item.textContent {
            return NSItemProvider(object: text as NSString)
        } else {
            return NSItemProvider(object: item.name as NSString)
        }
    }
}
