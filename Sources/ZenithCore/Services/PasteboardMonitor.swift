import Foundation
import AppKit
import CoreGraphics
import UniformTypeIdentifiers

/// Concrete implementation of PasteboardServiceProtocol monitoring NSPasteboard.
public final class PasteboardMonitor: PasteboardServiceProtocol, @unchecked Sendable {
    /// The app's monitor of the general pasteboard. Only this one asks which app is in front.
    public static let shared = PasteboardMonitor(frontmostApplication: WorkspaceFrontmostApplicationProvider())

    private let queue = DispatchQueue(label: "com.zenith.pasteboard.monitor", qos: .utility)
    private let lock = NSLock()

    private let pasteboard: NSPasteboard
    public let pollingInterval: TimeInterval

    private var timer: DispatchSourceTimer?
    private var isMonitoringInternal: Bool = false
    private var onChangeHandler: (@Sendable (ClipboardItem) -> Void)?

    private var lastObservedChangeCount: Int = 0
    private var lastSuppressedChangeCount: Int = -1

    /// Which app a copy came from. Nil (the default, and what tests use) means unknown: no copy is skipped for its app.
    private let frontmostApplication: FrontmostApplicationProviding?
    private var _captureOptions = ClipboardCaptureOptions()
    private var _changeObserver: (@MainActor @Sendable (Int) -> Void)?
    private var _ownWriteObserver: (@MainActor @Sendable (Int) -> Void)?

    public init(
        pasteboard: NSPasteboard = .general,
        pollingInterval: TimeInterval = 0.5,
        frontmostApplication: FrontmostApplicationProviding? = nil
    ) {
        self.pasteboard = pasteboard
        self.pollingInterval = pollingInterval
        self.frontmostApplication = frontmostApplication
        self.lastObservedChangeCount = pasteboard.changeCount
    }

    /// Ignored apps and link cleaning, applied to each copy as it is read (`ClipboardPrivacySettings` sets them).
    public var captureOptions: ClipboardCaptureOptions {
        get { lock.withLock { _captureOptions } }
        set { lock.withLock { _captureOptions = newValue } }
    }

    /// Called on the main thread with the pasteboard's change count whenever it holds something new: a copy made
    /// elsewhere (kept in the history or not) or one of Zenith's own writes. Not called for `clear()`.
    public var changeObserver: (@MainActor @Sendable (Int) -> Void)? {
        get { lock.withLock { _changeObserver } }
        set { lock.withLock { _changeObserver = newValue } }
    }

    /// Called on the main thread with the change count of a write marked with `markOwnWrite`: the clipboard was
    /// rewritten, but nothing was copied.
    public var ownWriteObserver: (@MainActor @Sendable (Int) -> Void)? {
        get { lock.withLock { _ownWriteObserver } }
        set { lock.withLock { _ownWriteObserver = newValue } }
    }

    /// Looks at the pasteboard now instead of waiting for the next poll (main thread): before Zenith puts a snippet
    /// over a copy it may not have seen yet, and in tests.
    public func checkForChanges() {
        pollPasteboard()
    }

    private func notifyChange(_ count: Int) {
        notify(changeObserver, count)
    }

    private func notify(_ observer: (@MainActor @Sendable (Int) -> Void)?, _ count: Int) {
        guard let observer else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated { observer(count) }
        } else {
            DispatchQueue.main.async { observer(count) }
        }
    }

    public var isMonitoring: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isMonitoringInternal
    }

    public var changeCount: Int {
        pasteboard.changeCount
    }

    public func startMonitoring(onChange: @escaping @Sendable (ClipboardItem) -> Void) {
        lock.lock()
        defer { lock.unlock() }

        self.onChangeHandler = onChange
        guard !isMonitoringInternal else { return }
        isMonitoringInternal = true
        lastObservedChangeCount = pasteboard.changeCount

        // Main thread polling per AppKit NSPasteboard thread-safety rules (MED-05)
        let timerSource = DispatchSource.makeTimerSource(queue: DispatchQueue.main)
        let leewayMs = max(50, Int(pollingInterval * 300))
        timerSource.schedule(
            deadline: .now() + pollingInterval,
            repeating: pollingInterval,
            leeway: .milliseconds(leewayMs)
        )
        timerSource.setEventHandler { [weak self] in
            self?.pollPasteboard()
        }
        self.timer = timerSource
        timerSource.resume()
    }

    public func stopMonitoring() {
        lock.lock()
        defer { lock.unlock() }

        guard isMonitoringInternal else { return }
        isMonitoringInternal = false
        onChangeHandler = nil
        timer?.cancel()
        timer = nil
    }

    public func copyItemToPasteboard(_ item: ClipboardItem) {
        lock.lock()
        let newCount: Int = autoreleasepool {
            pasteboard.clearContents()
            switch item.payload {
            case .plainText(let text):
                pasteboard.setString(text, forType: .string)
            case .richText(let rtfData, let plainText):
                pasteboard.setData(rtfData, forType: .rtf)
                if !plainText.isEmpty {
                    pasteboard.setString(plainText, forType: .string)
                }
            case .image(let data, _, _):
                pasteboard.setData(data, forType: .png)
            }

            let newCount = pasteboard.changeCount
            lastSuppressedChangeCount = newCount
            lastObservedChangeCount = newCount
            return newCount
        }
        lock.unlock()
        notifyChange(newCount)
    }

    public func writeImageToPasteboard(_ image: CGImage) {
        lock.lock()
        let newCount: Int = autoreleasepool {
            pasteboard.clearContents()
            let bitmapRep = NSBitmapImageRep(cgImage: image)
            if let pngData = bitmapRep.representation(using: .png, properties: [:]) {
                pasteboard.setData(pngData, forType: .png)
            }
            // Not marked as Zenith's own write: copying an annotated capture is a new copy the user made, and it
            // belongs in the history like the text that Copy Text puts there. (Writing an item back from the history
            // stays suppressed, above, so pasting from the history does not add it twice.)
            return pasteboard.changeCount
        }
        lock.unlock()
        notifyChange(newCount)
    }

    /// Marks a pasteboard write made elsewhere in Zenith (a snippet, and putting the user's clipboard back after
    /// it) as Zenith's own, so the history does not record it as a copy.
    public func markOwnWrite(changeCount: Int) {
        lock.withLock {
            lastSuppressedChangeCount = changeCount
            lastObservedChangeCount = changeCount
        }
        notify(ownWriteObserver, changeCount)
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }

        autoreleasepool {
            pasteboard.clearContents()
            let newCount = pasteboard.changeCount
            lastSuppressedChangeCount = newCount
            lastObservedChangeCount = newCount
        }
    }

    // MARK: - Polling & Ingestion (MED-05 & HIGH-18)

    private func pollPasteboard() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.pollPasteboard()
            }
            return
        }

        autoreleasepool {
            // Step 1: Check changeCount on Main Thread (< 1 µs)
            let currentCount = pasteboard.changeCount

            lock.lock()
            guard isMonitoringInternal else {
                lock.unlock()
                return
            }

            if currentCount == lastObservedChangeCount || currentCount == lastSuppressedChangeCount {
                lock.unlock()
                return
            }

            lastObservedChangeCount = currentCount
            let handler = onChangeHandler
            let options = _captureOptions
            lock.unlock()

            // Step 2: Read raw data snapshot on Main Thread within autoreleasepool
            guard let copiedTypes = pasteboard.types, !copiedTypes.isEmpty else { return }
            var currentTypes = copiedTypes

            // Passwords, generated or temporary copies, and copies made in an ignored app stay out of the history.
            let sourceBundleID = frontmostApplication?.frontmostBundleIdentifier()
            let decision = ClipboardCapturePolicy.decide(
                types: copiedTypes.map(\.rawValue),
                itemTypes: (pasteboard.pasteboardItems ?? []).map { $0.types.map(\.rawValue) },
                frontmostBundleIdentifier: sourceBundleID,
                options: options
            )
            guard decision == .record else {
                notifyChange(currentCount)
                return
            }

            // A copied link with tracking parameters is written back cleaned. That write is Zenith's own, so the
            // next poll does not see it as a new copy, and only the cleaned link is kept.
            var cleanedText: String?
            if options.cleanLinksOnCopy,
               let items = pasteboard.pasteboardItems, items.count == 1,
               // The types the copying app declared, not the legacy names the system derives from them.
               let cleaned = ClipboardCapturePolicy.cleanedLinkRewrite(
                   types: items[0].types.map(\.rawValue),
                   string: pasteboard.string(forType: .string)
               ) {
                let newCount = rewriteLink(cleaned, originalTypes: copiedTypes)
                cleanedText = cleaned
                currentTypes = pasteboard.types ?? [.string]
                notifyChange(newCount)
            } else {
                notifyChange(currentCount)
            }

            let types = currentTypes
            let pngData = types.contains(.png) ? pasteboard.data(forType: .png) : nil
            let tiffData = (pngData == nil && types.contains(.tiff)) ? pasteboard.data(forType: .tiff) : nil
            let rtfData = types.contains(.rtf) ? pasteboard.data(forType: .rtf) : nil
            let plainText = cleanedText
                ?? ((types.contains(.string) || rtfData != nil) ? pasteboard.string(forType: .string) : nil)

            // Step 3: Offload heavy text/image parsing and thumbnail creation to background queue
            queue.async { [weak self] in
                guard let self = self else { return }
                autoreleasepool {
                    if let item = self.processRawPasteboardSnapshot(
                        types: types,
                        pngData: pngData,
                        tiffData: tiffData,
                        rtfData: rtfData,
                        plainText: plainText,
                        sourceBundleID: sourceBundleID
                    ) {
                        handler?(item)
                    }
                }
            }
        }
    }

    /// Replaces a copied link with its cleaned form, keeping the URL flavor and the link's title if it had them.
    /// Returns the new change count, which is marked as Zenith's own write.
    private func rewriteLink(_ cleaned: String, originalTypes: [NSPasteboard.PasteboardType]) -> Int {
        let urlNameType = NSPasteboard.PasteboardType("public.url-name")
        let urlName = originalTypes.contains(urlNameType) ? pasteboard.string(forType: urlNameType) : nil
        let link = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        lock.lock()
        defer { lock.unlock() }
        pasteboard.clearContents()
        pasteboard.setString(cleaned, forType: .string)
        if originalTypes.contains(.URL) {
            pasteboard.setString(link, forType: .URL)
        }
        if let urlName {
            pasteboard.setString(urlName, forType: urlNameType)
        }
        let newCount = pasteboard.changeCount
        lastSuppressedChangeCount = newCount
        lastObservedChangeCount = newCount
        return newCount
    }

    private func processRawPasteboardSnapshot(
        types: [NSPasteboard.PasteboardType],
        pngData: Data?,
        tiffData: Data?,
        fileImageData: (data: Data, width: Int, height: Int)? = nil,
        rtfData: Data?,
        plainText: String?,
        sourceBundleID: String? = nil
    ) -> ClipboardItem? {
        // Oversized copies are not kept in history (they are still on the system pasteboard). This runs before any
        // TIFF-to-PNG conversion so a huge image is not decoded just to be thrown away.
        let limit = ClipboardLimits.maxItemBytes
        if (pngData?.count ?? 0) > limit || (tiffData?.count ?? 0) > limit
            || (rtfData?.count ?? 0) > limit || (plainText?.utf8.count ?? 0) > limit {
            NSLog("[Clipboard] Not keeping an item larger than %d MB in history", limit / 1_048_576)
            return nil
        }

        // 1. PNG Image
        if let pngData = pngData, !pngData.isEmpty {
            let (w, h) = extractDimensions(from: pngData)
            return ClipboardItem.image(data: pngData, width: w, height: h, sourceBundleID: sourceBundleID)
        }

        // 2. TIFF Image
        if let tiffData = tiffData, !tiffData.isEmpty {
            if let rep = NSBitmapImageRep(data: tiffData),
               let converted = rep.representation(using: .png, properties: [:]) {
                let w = rep.pixelsWide > 0 ? rep.pixelsWide : Int(rep.size.width)
                let h = rep.pixelsHigh > 0 ? rep.pixelsHigh : Int(rep.size.height)
                return ClipboardItem.image(data: converted, width: w, height: h, sourceBundleID: sourceBundleID)
            } else {
                let (w, h) = extractDimensions(from: tiffData)
                return ClipboardItem.image(data: tiffData, width: w, height: h, sourceBundleID: sourceBundleID)
            }
        }

        // 3. Image file copied from Finder (fileURL)
        if let fileImg = fileImageData {
            return ClipboardItem.image(data: fileImg.data, width: fileImg.width, height: fileImg.height, sourceBundleID: sourceBundleID)
        }

        // 4. Rich Text (RTF)
        if let rtfData = rtfData, !rtfData.isEmpty {
            return ClipboardItem.richText(rtfData: rtfData, plainText: plainText ?? "", sourceBundleID: sourceBundleID)
        }

        // 5. Plain Text
        if let text = plainText, !text.isEmpty {
            return ClipboardItem.text(text, sourceBundleID: sourceBundleID)
        }

        return nil
    }

    public func extractClipboardItem(from pb: NSPasteboard) -> ClipboardItem? {
        autoreleasepool {
            guard let types = pb.types, !types.isEmpty else { return nil }

            // 1. Sensitive filtering
            if SensitivePasteboardMarker.containsSensitiveType(in: types) {
                return nil
            }
            if let pbItems = pb.pasteboardItems {
                for pbItem in pbItems {
                    if SensitivePasteboardMarker.containsSensitiveType(in: pbItem.types) {
                        return nil
                    }
                }
            }

            let pngData = types.contains(.png) ? pb.data(forType: .png) : nil
            let tiffData = (pngData == nil && types.contains(.tiff)) ? pb.data(forType: .tiff) : nil

            var fileImageData: (data: Data, width: Int, height: Int)? = nil
            if pngData == nil && tiffData == nil && (types.contains(.fileURL) || types.map(\.rawValue).contains("public.file-url")) {
                if let fileURL = pb.readObjects(forClasses: [NSURL.self], options: nil)?.first as? URL,
                   fileURL.isFileURL {
                    let ext = fileURL.pathExtension.lowercased()
                    let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "gif", "webp", "bmp"]
                    if imageExtensions.contains(ext),
                       let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe),
                       !data.isEmpty,
                       data.count <= 25 * 1024 * 1024 {
                        let (w, h) = extractDimensions(from: data)
                        if w > 0 && h > 0 {
                            fileImageData = (data: data, width: w, height: h)
                        }
                    }
                }
            }

            let rtfData = types.contains(.rtf) ? pb.data(forType: .rtf) : nil
            let plainText = (types.contains(.string) || rtfData != nil) ? pb.string(forType: .string) : nil

            return processRawPasteboardSnapshot(
                types: types,
                pngData: pngData,
                tiffData: tiffData,
                fileImageData: fileImageData,
                rtfData: rtfData,
                plainText: plainText
            )
        }
    }

    private func extractDimensions(from data: Data) -> (Int, Int) {
        autoreleasepool {
            if let source = CGImageSourceCreateWithData(data as CFData, nil),
               let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                let w = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
                let h = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
                if w > 0 && h > 0 { return (w, h) }
            }
            if let img = NSImage(data: data) {
                return (Int(img.size.width), Int(img.size.height))
            }
            return (0, 0)
        }
    }
}
