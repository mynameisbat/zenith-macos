import Foundation
import ZenithFoundation

extension ZenithIslandState {
    public func addItem(name: String, fileURL: URL? = nil, textContent: String? = nil) {
        let item = IslandDropItem(name: name, fileURL: fileURL, textContent: textContent)
        droppedItems.insert(item, at: 0)
        // Keep shelf lean (max 8 items)
        if droppedItems.count > 8 {
            droppedItems.removeLast()
        }
    }

    /// Puts pictures that came without a file on the shelf, and returns how many: one that cannot be read or saved is
    /// left out.
    public func addPictures(_ pictures: [Data]) async -> Int {
        let files = await Task.detached(priority: .userInitiated) { [shelfFiles] in
            pictures.compactMap {
                do {
                    return try shelfFiles.save(picture: $0)
                } catch {
                    ErrorReporter.shared.report(error, operation: "save a dropped picture", category: .island, presentation: .logOnly)
                    return nil
                }
            }
        }.value
        for file in files { addItem(name: file.lastPathComponent, fileURL: file) }
        return files.count
    }

    public func removeItem(id: UUID) {
        if previewItem?.id == id {
            dismissPreview()
        }
        droppedItems.removeAll { $0.id == id }
    }

    public func clearAll() {
        dismissPreview()
        droppedItems.removeAll()
    }
}
