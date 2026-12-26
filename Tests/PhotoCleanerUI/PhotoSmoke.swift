import AppKit
import SwiftUI
@testable import ZenithCore

/// Runs via scripts/test_photo_ui.sh. No user library, permission prompt, index or visible window.
@main
@MainActor
struct PhotoSmoke {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        _ = NSApplication.shared
        print("Testing window lifecycle")
        let controller = PhotoCleanerWindowController {
            PhotoCleanerModel(writes: .init(coordinate: { _, _, access in access() },
                trash: { _ in fatalError("Virtual files cannot be moved") },
                photos: { source, _ in
                    guard source is FakePhotoSource else { fatalError("No Photos library") }
                    return source.id == .library("failure") ? .failed : .processed
                }), coordinator: .init(similarity: SimilarityDetector { item, _ in
                    let best = item.name == "Lagoon-2.png"
                    return PhotoFeatures(hash: 42, vector: [best ? 0 : 0.29],
                                         quality: .init(aesthetics: best ? 0.9 : 0.6, exposure: best ? 1 : 0.7))
                }, contentAnalyzer: .init { _, _ in
                    let words = ["Đơn hàng", "Store receipt", "Total $123.45"]
                    let lines = words.enumerated().map { i, string in
                        VisionRecognizedTextLine(text: string, confidence: 1,
                            normalizedBoundingBox: CGRect(x: 0.1, y: 0.8 - 0.2 * Double(i), width: 0.5, height: 0.1))
                    }
                    return .init(textResult: .init(fullText: words.joined(separator: "\n"), lines: lines, executionDuration: 0, imageSize: .zero),
                                 barcodes: [.init(payload: "ignored", symbology: .qr, confidence: 1, normalizedBoundingBox: .zero)],
                                 executionDuration: 0)
                }))
        }
        let window = controller.presentationWindow()
        precondition(window === controller.presentationWindow())
        precondition(window.contentMinSize == NSSize(width: 760, height: 520))
        guard let window = window as? PhotoWindow, let model = window.model else { fatalError("Missing controller") }
        precondition(model.phase == .ready && model.sources.isEmpty && !window.isVisible)
        precondition(window.contentView?.bounds.size == NSSize(width: 1080, height: 720))

        // CP-TEST-303. Route only the actual rendered Shelf target, in its own window.
        let shelfHost = NSHostingView(rootView: Color.blue.background(PhotoShelfTarget()).frame(width: 150, height: 52))
        let shelf = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 150, height: 52),
                             styleMask: .borderless, backing: .buffered, defer: false)
        shelf.isReleasedWhenClosed = false
        shelf.contentView = shelfHost
        shelfHost.layoutSubtreeIfNeeded()
        let center = NSPoint(x: 75, y: 26)
        precondition(PhotoShelfTarget.contains(center, window: shelf))
        precondition(!PhotoShelfTarget.contains(NSPoint(x: 175, y: 26), window: shelf))
        precondition(!PhotoShelfTarget.contains(center, window: window))
        shelf.close()
        let shelfController = PhotoCleanerWindowController { PhotoCleanerModel() }
        let dropped = shelfController.presentationWindow(restoringSchedule: false)
        precondition(dropped === shelfController.presentationWindow())
        dropped.close()

        func render(_ state: String, _ mode: ColorScheme, compact: Bool = false) async throws {
            let size = compact ? CGSize(width: 760, height: 520) : CGSize(width: 1080, height: 720)
            let bounds = NSRect(origin: .zero, size: size)
            let view = PhotoCleanerView(model: model).frame(width: size.width, height: size.height)
                .environment(\.colorScheme, mode)
            let host = NSHostingView(rootView: view)
            let surface = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
            surface.isReleasedWhenClosed = false
            surface.appearance = NSAppearance(named: mode == .light ? .aqua : .darkAqua)
            surface.contentView = host
            defer { surface.close() }
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(450))
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: bounds) else { fatalError("No bitmap") }
            host.cacheDisplay(in: bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("Invalid bitmap") }
            precondition(host.bounds.size == size && !surface.isVisible && png.count > 1000)
            try png.write(to: root.appendingPathComponent(state + ".png"))
            print(state, png.count)
        }

        func key(_ code: UInt16, _ text: String = "", _ flags: NSEvent.ModifierFlags = []) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                         windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text,
                                         isARepeat: false, keyCode: code)!
            precondition(window.handle(event, model: model))
        }

        try await render("idle", .light)
        try await render("compact", .dark, compact: true)
        let source = PhotoSourceID.folder(volume: "fixture", root: "demo")
        var items: [PhotoAsset] = []
        var originals: [PhotoAsset.ID: Data] = [:]
        for (i, name) in ["Lagoon", "Sierra", "Sunset"].enumerated() {
            let bytes = try artwork(i)
            for n in 1...(i == 0 ? 3 : 2) {
                let file = "\(name)-\(n).png"
                let asset = PhotoAsset(id: .file(volume: "fixture", resource: file), sources: [source], revision: "1",
                                       name: file, createdAt: Date(timeIntervalSince1970: 1_760_000_000),
                                       byteCount: Int64(bytes.count), details: .init(width: 640, height: 400,
                                       path: "/Demo/\(file)", format: "public.png", captureDate: Date(timeIntervalSince1970: 1_760_000_000)))!
                items.append(asset)
                originals[asset.id] = bytes
            }
        }
        let fake = FakePhotoSource(id: source, assets: items, originals: originals, access: .authorized)
        model.replaceSources([fake], folders: [source: URL(fileURLWithPath: "/Demo")])
        await model.scan()
        precondition(model.groups.count == 3 && model.policy.selected.isEmpty && model.notice == nil)
        key(125)
        precondition(model.focus == model.groups[1].members[0].id)
        key(126)
        let field = NSTextField()
        window.contentView?.addSubview(field)
        precondition(window.makeFirstResponder(field))
        let shortcut = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                          windowNumber: 0, context: nil, characters: "a", charactersIgnoringModifiers: "a",
                                          isARepeat: false, keyCode: 0)!
        precondition(!window.handle(shortcut, model: model) && model.policy.selected.isEmpty)
        window.makeFirstResponder(nil)
        field.removeFromSuperview()
        key(124)
        let target = model.focus!
        key(36)
        precondition(model.policy.selected == [target])
        key(49)
        precondition(model.layer == .preview)
        try await render("preview", .dark)
        key(53)
        precondition(model.layer == .grid && model.focus == target)
        key(40, "k")
        precondition(model.policy.selected.isEmpty && model.policy.keeper(for: target) == target)
        key(123)
        key(0, "a", .command)
        precondition(model.policy.selected.count == 4)
        try await render("groups", .light)
        try await render("groupsDark", .dark, compact: true)
        model.compare(target)
        try await render("compare", .light, compact: true)
        key(53)
        key(51, "", .command)
        precondition(model.layer == .review)
        try await render("review", .dark)
        model.confirm(.files)
        try await render("confirm", .light, compact: true)
        precondition(model.canSubmit)
        key(49)
        precondition(model.layer == .confirmation(.files) && model.report == nil)
        key(36)
        precondition(model.layer == .review && model.approvalID == nil)
        model.confirm(.files)
        key(53)
        precondition(model.layer == .review && model.policy.selected.count == 4)
        model.confirm(.files)
        await model.approve(model.approvalID!)
        precondition(model.report?.count(.skipped) == 4 && model.policy.selected.isEmpty)
        try await render("report", .dark, compact: true)
        model.dismissReport()
        model.replaceSources([FakePhotoSource(id: source, assets: [], originals: [:], access: .authorized)])
        await model.scan()
        precondition(model.phase == .finished && model.summary.count == 0)
        try await render("empty", .light)
        let denied = FakePhotoSource(id: .library("none"), assets: [], originals: [:], access: .denied)
        await model.addLibrary(denied)
        precondition(model.notice == .denied && !model.hasLibrary)
        try await render("denied", .dark, compact: true)

        // Hold the producer at the first callback so that cancellation is deterministic.
        let paused = PausedVolume()
        model.replaceSources([paused])
        let scan = Task { await model.scan() }
        let deadline = ContinuousClock.now + .seconds(4)
        while model.progress == nil && ContinuousClock.now < deadline { await Task.yield() }
        precondition(model.phase == .scanning)
        let activity = model.activity
        precondition(controller.presentationWindow() === window && activity != nil && controller.activity == activity)
        let badge = NSHostingView(rootView: PhotoIslandProgress(size: 38, controller: controller))
        precondition(badge.fittingSize == NSSize(width: 38, height: 38))
        try await render("scanning", .light)
        model.cancel()
        await scan.value
        precondition(model.phase == .cancelled && controller.activity == nil)
        try await render("cancelled", .dark)

        let bytes = originals[items[0].id]!
        for state in ["partial", "failure", "success"] {
            let library = PhotoSourceID.library(state)
            let photos = (0..<3).map { i in
                PhotoAsset(id: .library(library: state, local: String(i)), sources: [library],
                           revision: "1", name: "Lagoon-\(i).png", byteCount: Int64(bytes.count))!
            }
            let virtual = FakePhotoSource(id: library, assets: photos,
                originals: Dictionary(uniqueKeysWithValues: photos.map { ($0.id, bytes) }), access: .authorized)
            model.replaceSources([fake, virtual], folders: [source: URL(fileURLWithPath: "/Demo")])
            await model.scan()
            if state == "partial" {
                model.navigate(.comparison)
                precondition(model.comparison?.matches.count == 1)
                try await render("comparison", .light, compact: true)
                model.navigate(.duplicates)
            }
            model.smartSelect()
            model.review()
            model.confirm(.library(state))
            precondition(model.canSubmit)
            if state == "partial" {
                try await render("icloud", .dark, compact: true)
                let target = model.sections.first { $0.scope == .library(state) }!.targets.first!
                await virtual.failSecondRead(target.id)
            }
            await model.approve(model.approvalID!)
            let report = model.report!
            precondition(model.policy.selected.isEmpty && report.scope == .library(state))
            precondition(report.count(.processed) == (state == "partial" ? 1 : state == "success" ? 2 : 0))
            precondition(report.count(.skipped) == (state == "partial" ? 1 : 0))
            precondition(report.count(.failed) == (state == "failure" ? 2 : 0))
            try await render(state, state == "success" ? .light : .dark, compact: true)
            model.dismissReport()
        }
        let variants = Array(items.prefix(3))
        var images: [PhotoAsset.ID: Data] = [:]
        for (i, item) in variants.enumerated() { images[item.id] = try artwork(0, shift: i*32) }
        model.replaceSources([FakePhotoSource(id: source, assets: variants.enumerated().map { i, item in
            PhotoAsset(id: item.id, sources: [source], revision: "m7", name: item.name,
                       createdAt: Date(timeIntervalSince1970: 1_760_000_000 + Double(i)),
                       byteCount: Int64(images[item.id]!.count), details: item.details)!
        }, originals: images, access: .authorized)], folders: [source: URL(fileURLWithPath: "/Demo")])
        model.navigate(.similar)
        await model.scan()
        precondition(model.groups.count == 1 && model.match(model.groups[0])?.best == variants[1].id)
        key(0, "a", .command)
        precondition(model.policy.selected.isEmpty)
        try await render("similar", .light)
        key(36)
        precondition(model.policy.selected.count == 1)
        try await render("similar-compact", .dark, compact: true)
        key(51, "", .command)
        model.confirm(.files)
        precondition(model.canSubmit)
        try await render("similar-confirm", .light)
        key(53)
        key(53)
        await model.ignore(model.groups[0])
        precondition(model.groups.isEmpty && model.policy.selected.isEmpty)
        try await render("similar-ignored", .dark)
        await model.restoreIgnored()
        precondition(model.groups.count == 1)
        var catalog: [PhotoAsset] = []
        for (n, item) in variants.enumerated() {
            var details = item.details
            details.isScreenshot = true
            details.captureDate = n == 2 ? nil : Date(timeIntervalSince1970: 1_760_000_000 - Double(n*86400))
            catalog.append(PhotoAsset(id: item.id, sources: [source], revision: "m8", name: item.name,
                                      byteCount: Int64(10_000_000 + n * 3_000_000),
                                      protections: n == 2 ? [.raw] : [], details: details)!)
        }
        model.replaceSources([FakePhotoSource(id: source, assets: catalog, originals: [:], access: .authorized, previews: images)],
                             folders: [source: URL(fileURLWithPath: "/Demo")])
        model.navigate(.screenshots)
        await model.scan()
        model.setAge(.over30)
        precondition(model.browseItems.count == 2)
        try await render("screenshots", .light)
        model.setAge(.undated)
        precondition(model.browseItems.count == 1)
        try await render("undated", .dark, compact: true)
        model.navigate(.large)
        precondition(model.browseItems.first?.protections.contains(.raw) == true)
        try await render("large", .dark)
        key(49)
        precondition(model.layer == .preview)
        key(124)
        precondition(model.focus == catalog[1].id)
        try await render("catalog-preview", .light, compact: true)
        key(53)
        model.smartSelect()
        model.review()
        precondition(model.policy.selected.isEmpty && model.layer == .grid)
        let blurred = try softLandscape()
        let soft = PhotoAsset(id: catalog[0].id, sources: [source], revision: "soft", name: "Mist.png",
                              byteCount: Int64(blurred.count), details: .init(width: 256, height: 256, path: "/Demo/Mist.png"))!
        model.replaceSources([FakePhotoSource(id: source, assets: [soft], originals: [soft.id: blurred], access: .authorized)],
                             folders: [source: URL(fileURLWithPath: "/Demo")])
        model.navigate(.blurry)
        await model.scan()
        precondition(model.browseItems == [soft] && !model.canSubmit)
        try await render("blur", .light)
        model.replaceSources([fake], folders: [source: URL(fileURLWithPath: "/Demo")])
        model.navigate(.settings)
        await model.refreshSettings()
        precondition(!model.canScan && model.automation.frequency == .off)
        try await render("settings", .light)
        await model.configureSchedule(.weekly)
        precondition(model.automation.frequency == .weekly)
        try await render("schedule", .dark, compact: true)
        await model.configureSchedule(.off)
        model.navigate(.filters)
        await model.scan()
        model.applyFilter(.init(format: "public.png", source: source))
        try await render("filters", .dark, compact: true)
        let invoice = NSBitmapImageRep(cgImage: PhotoContentFixtures.page()!).representation(using: .png, properties: [:])!
        let form = PhotoAsset(id: soft.id, sources: [source], revision: "form", name: "Order.png",
                              byteCount: Int64(invoice.count), details: .init(width: 1200, height: 800, path: "/Demo/Order.png"))!
        model.replaceSources([FakePhotoSource(id: source, assets: [form], originals: [form.id: invoice], access: .authorized)],
                             folders: [source: URL(fileURLWithPath: "/Demo")])
        model.navigate(.content)
        await model.scan()
        model.searchContent("don hang")
        model.selectContent(.qr)
        precondition(model.browseItems == [form])
        try await render("content", .light)
        model.removeLabel(.documents, from: form.id)
        precondition(model.labels(for: form.id) == [.receipts, .qr])
        model.navigate(.history)
        await model.loadHistory()
        precondition(!model.history.isEmpty)
        try await render("history", .dark)
        let poster = try artwork(2)
        let clips = (0..<2).map { i in
            PhotoAsset(id: catalog[i].id, sources: [source], revision: "clip", name: "Clip-\(i).mov",
                       media: .video, byteCount: Int64(poster.count))!
        }
        model.replaceSources([FakePhotoSource(id: source, assets: clips,
            originals: [clips[0].id: poster, clips[1].id: poster], access: .authorized)],
                             folders: [source: URL(fileURLWithPath: "/Demo")])
        model.navigate(.videos)
        await model.scan()
        model.showVideoDuplicates(true)
        precondition(model.videoGroups.count == 1 && model.browseItems.count == 2)
        try await render("videos", .light)
        window.close()
        precondition(controller.window == nil && model.sources.isEmpty && model.policy.selected.isEmpty)
    }

    static func softLandscape() throws -> Data {
        let ctx = CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for y in 0..<256 {
            for x in 0..<256 {
                let wave = sin(Double(x) / 32) * 8
                let band = 0.5 + 0.28 * cos((Double(y) + wave) / 9)
                ctx.setFillColor(red: band, green: band * 0.92, blue: band * 0.7, alpha: 1)
                ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
    }

    // A synthetic landscape makes cropping, contrast and duplicate membership visible in review captures.
    static func artwork(_ index: Int, shift: Int = 0) throws -> Data {
        let space = CGColorSpaceCreateDeviceRGB()
        let canvas = CGContext(data: nil, width: 640, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let hue = [0.54, 0.67, 0.02][index]
        func color(_ saturation: CGFloat, _ light: CGFloat) -> CGColor {
            NSColor(calibratedHue: hue, saturation: saturation, brightness: light, alpha: 1).cgColor
        }
        let sky = CGGradient(colorsSpace: space, colors: [color(0.78, 0.9), color(0.10, 1)] as CFArray, locations: nil)!
        canvas.drawLinearGradient(sky, start: CGPoint(x: 0, y: 400), end: CGPoint(x: 0, y: 80), options: .drawsAfterEndLocation)
        canvas.setFillColor(NSColor(calibratedRed: 1, green: 0.9, blue: 0.66, alpha: 1).cgColor)
        canvas.fillEllipse(in: CGRect(x: 400 - index * 95 - shift, y: 226, width: 88, height: 88))
        for layer in 0..<4 {
            canvas.setFillColor(color(0.55 + 0.09 * Double(layer), 0.82 - 0.18 * Double(layer)))
            canvas.move(to: .zero)
            for x in 0...640 {
                let t = Double(x) / 62 + Double(index + layer)
                let y = 195 - 46 * Double(layer) + 34 * sin(t) + 12 * cos(1.7 * t)
                canvas.addLine(to: CGPoint(x: Double(x), y: y))
            }
            canvas.addLine(to: CGPoint(x: 640, y: 0))
            canvas.fillPath()
        }
        return NSBitmapImageRep(cgImage: canvas.makeImage()!).representation(using: .png, properties: [:])!
    }
}

private struct PausedVolume: PhotoSource {
    let id = PhotoSourceID.folder(volume: "fixture", root: "paused")
    func authorization() async -> PhotoAuthorization { .authorized }
    func assets() async -> AsyncThrowingStream<PhotoAsset, Error> {
        .init(unfolding: { try await Task.sleep(for: .seconds(10)); return nil })
    }
    func metadata(for id: PhotoAsset.ID) async throws -> PhotoAsset { throw PhotoReadError.unavailable }
    func thumbnail(for id: PhotoAsset.ID, maxPixelSize: Int) async throws -> CGImage { throw PhotoReadError.unavailable }
    func original(for id: PhotoAsset.ID, chunkSize: Int) async -> AsyncThrowingStream<Data, Error> {
        .init { $0.finish(throwing: PhotoReadError.unavailable) }
    }
}
