import AVFoundation
import CoreGraphics
import CoreServices
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct PhotoFolderEnvironment: Sendable {
    var volume: @Sendable (URL) throws -> String = { url in
        let values = try url.resourceValues(forKeys: [.volumeUUIDStringKey])
        guard let uuid = values.volumeUUIDString, !uuid.isEmpty else { throw PhotoReadError.disconnected }
        return uuid
    }
    /// False for the disk with the home folder and for internal ones that cannot be taken out.
    var external: @Sendable (URL) -> Bool = { url in
        var folder = stat(), home = stat()
        if lstat(url.path, &folder) == 0, stat(NSHomeDirectory(), &home) == 0, folder.st_dev == home.st_dev { return false }
        let values = try? url.resourceValues(forKeys: [.volumeIsInternalKey, .volumeIsRemovableKey, .volumeIsEjectableKey])
        return values?.volumeIsInternal != true || values?.volumeIsRemovable == true || values?.volumeIsEjectable == true
    }
    var placeholder: @Sendable (URL) throws -> Bool = { url in
        let values = try url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        return values.isUbiquitousItem == true && values.ubiquitousItemDownloadingStatus != .current
    }
    var screenshot: @Sendable (URL, FileHandle) -> Bool = { url, file in
        // Spotlight metadata can still be present on the file when the volume is not indexed.
        let name = "com.apple.metadata:kMDItemIsScreenCapture"
        let size = fgetxattr(file.fileDescriptor, name, nil, 0, 0, 0)
        if size > 0 && size <= 1024 {
            var data = Data(count: size)
            let read = data.withUnsafeMutableBytes { fgetxattr(file.fileDescriptor, name, $0.baseAddress, size, 0, 0) }
            if read == size, let value = try? PropertyListSerialization.propertyList(from: data, format: nil) as? NSNumber {
                return value.boolValue
            }
        }
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return false }
        return (MDItemCopyAttribute(item, "kMDItemIsScreenCapture" as CFString) as? NSNumber)?.boolValue == true
    }
    var opened: @Sendable (URL) -> Void = { _ in }
}

enum PhotoFormat {
    static func supports(_ ext: String) -> Bool {
        ["jpg", "jpeg", "jpe", "png", "heic", "heif", "tif", "tiff", "webp"].contains(ext.lowercased()) || isRaw(ext)
    }

    static func isRaw(_ ext: String) -> Bool {
        let known = ["dng", "cr2", "cr3", "crw", "nef", "nrw", "nefx", "arw", "sr2", "srf", "raf", "rw2", "orf", "pef", "rwl", "3fr", "fff", "iiq", "erf", "mos", "mrw", "srw", "raw"]
        return known.contains(ext.lowercased()) || UTType(filenameExtension: ext.lowercased())?.conforms(to: .rawImage) == true
    }

    static func accepts(_ type: UTType) -> Bool {
        [.jpeg, .png, .heic, .heif, .tiff, .webP, .rawImage].contains { type.conforms(to: $0) }
    }

    /// What a file that belongs to `photo` is called without its own extension. Most apps drop the photo's
    /// (`IMG_1.xmp`), darktable and digiKam keep it (`IMG_1.JPG.xmp`). Lowercased paths, for comparing.
    static func companionStems(of photo: URL) -> [String] {
        [photo.deletingPathExtension().path.lowercased(), photo.path.lowercased()]
    }
}

/// Pull-based, depth-first scan. URLs never become public asset IDs or diagnostics.
actor FolderPhotoSource: PhotoSource {
    nonisolated let id: PhotoSourceID
    private let root: URL
    private let volume: String
    private let device: dev_t
    private let inode: ino_t
    private let isExternal: Bool
    private let whitelist: CleanerWhitelistService
    private let excluding: [URL]
    private let environment: PhotoFolderEnvironment
    private var pending: [URL] = []
    private var issues = PhotoScanSummary()
    private var files: [PhotoAsset.ID: (URL, PhotoAsset)] = [:]
    private var stills: Set<String> = []
    private var sidecars: Set<String> = []

    init(root: URL, whitelist: CleanerWhitelistService = .shared, excluding: [URL] = [],
         environment: PhotoFolderEnvironment = .init()) throws {
        guard root.isFileURL, !Self.forbidden(root) else { throw PhotoReadError.permissionDenied }
        do { try Self.checkDirectories(root) }
        catch { throw PhotoReadError.sanitized(error) }
        guard !whitelist.isWhitelisted(path: root.path) else { throw PhotoReadError.permissionDenied }
        let info = try Self.inspect(root)
        guard let volume = try? environment.volume(root), !volume.isEmpty else { throw PhotoReadError.disconnected }
        self.id = .folder(volume: volume, root: String(info.st_ino))
        self.root = root
        self.volume = volume
        device = info.st_dev
        inode = info.st_ino
        isExternal = environment.external(root)
        self.whitelist = whitelist
        self.excluding = excluding
        self.environment = environment
    }

    // lstat only rejects a link in the last component. Check each ancestor before metadata lookup.
    private static func checkDirectories(_ directory: URL) throws {
        var path = URL(fileURLWithPath: "/", isDirectory: true)
        for part in directory.pathComponents.dropFirst() {
            path.appendPathComponent(part, isDirectory: true)
            let info = try inspect(path)
            guard info.st_mode & S_IFMT == S_IFDIR, info.st_flags & UInt32(SF_DATALESS) == 0,
                  try path.resourceValues(forKeys: [.isPackageKey]).isPackage != true else {
                throw PhotoReadError.permissionDenied
            }
        }
    }

    private static func forbidden(_ url: URL) -> Bool {
        let parts = url.pathComponents.dropFirst().map { $0.lowercased() }
        guard let first = parts.first, !["system", "library", "bin", "sbin", "usr", "dev", "etc"].contains(first)
        else { return true }
        return parts.contains { $0.hasPrefix(".") || $0.hasSuffix(".photoslibrary") || $0.hasSuffix(".app") }
    }

    private static func inspect(_ url: URL) throws -> stat {
        var value = stat()
        guard lstat(url.path, &value) == 0 else {
            throw errno == EACCES || errno == EPERM ? PhotoReadError.permissionDenied : PhotoReadError.unavailable
        }
        guard value.st_mode & S_IFMT != S_IFLNK else { throw PhotoReadError.permissionDenied }
        return value
    }

    nonisolated private func checkVolume() throws {
        do { try Self.checkDirectories(root.deletingLastPathComponent()) }
        catch { throw PhotoReadError.sanitized(error) }
        guard let current = try? Self.inspect(root), current.st_dev == device, current.st_ino == inode,
              (try? environment.volume(root)) == volume else { throw PhotoReadError.disconnected }
    }

    nonisolated private func validate(_ url: URL) throws -> stat {
        try Task.checkCancellation()
        guard !Self.forbidden(url) else { throw PhotoReadError.permissionDenied }
        try Self.checkDirectories(url.deletingLastPathComponent())
        let info = try Self.inspect(url)
        guard !whitelist.isWhitelisted(path: url.path),
              !excluding.contains(where: { url.path == $0.path || url.path.hasPrefix($0.path + "/") })
        else { throw PhotoReadError.permissionDenied }
        guard info.st_dev == device else { throw PhotoReadError.permissionDenied }
        guard info.st_flags & UInt32(SF_DATALESS) == 0, try !environment.placeholder(url)
        else { throw PhotoReadError.notLocal }
        let values = try url.resourceValues(forKeys: [.isHiddenKey, .isPackageKey, .isAliasFileKey])
        guard values.isHidden != true, values.isPackage != true, values.isAliasFile != true else {
            throw PhotoReadError.permissionDenied
        }
        return info
    }

    func authorization() -> PhotoAuthorization {
        // Not `.denied`: that takes the folder out of the scheduled scan for good, and the list can be corrected.
        guard whitelist.problem == nil else { return .restricted }
        do {
            try checkVolume()
            _ = try validate(root)
            return Darwin.access(root.path, R_OK | X_OK) == 0 ? .authorized : .denied
        } catch PhotoReadError.permissionDenied { return .denied }
        catch { return .restricted }
    }
    func scanIssues() async -> PhotoScanSummary { issues }

    func assets() -> AsyncThrowingStream<PhotoAsset, Error> { listing(videos: false) }
    func videoAssets() async -> AsyncThrowingStream<PhotoAsset, Error> { listing(videos: true) }

    private func listing(videos: Bool) -> AsyncThrowingStream<PhotoAsset, Error> {
        stills.removeAll()
        pending = [root]
        files.removeAll()
        sidecars.removeAll()
        issues = .init()
        return .init(unfolding: { try await self.next(videos: videos) })
    }

    private func next(videos: Bool) async throws -> PhotoAsset? {
        try checkVolume()
        while let url = pending.popLast() {
            do {
                let info = try validate(url)
                if info.st_mode & S_IFMT == S_IFDIR {
                    try list(url, info: info, videos: videos)
                    continue
                }
                guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { issues.skipped += 1; continue }
                let stem = url.deletingPathExtension().path.lowercased()
                let ext = url.pathExtension.lowercased()
                var details: PhotoAsset.Details
                var protections = Set<PhotoProtection>()
                if videos {
                    guard ["mov", "mp4", "m4v"].contains(ext), ext != "mov" || !stills.contains(stem)
                    else { issues.skipped += 1; continue }
                    let clip = try movie(url, info: info)
                    guard let track = try await clip.loadTracks(withMediaType: .video).first else {
                        throw PhotoReadError.invalidData
                    }
                    let metadata = try await clip.load(.metadata)
                    guard !metadata.contains(where: { $0.identifier == .quickTimeMetadataContentIdentifier }) else {
                        issues.skipped += 1
                        continue
                    }
                    let size = try await track.load(.naturalSize)
                    let current = try validate(url)
                    guard current.st_ino == info.st_ino, current.st_nlink == 1,
                          Self.revision(current) == Self.revision(info),
                          size.width > 0, size.width <= 1_000_000, size.height > 0, size.height <= 1_000_000
                    else { throw PhotoReadError.unavailable }
                    details = .init(width: Int(size.width), height: Int(size.height), path: url.path,
                                    format: UTType(filenameExtension: ext)?.identifier)
                } else {
                    guard PhotoFormat.supports(ext) else { issues.skipped += 1; continue }
                    guard info.st_size > 0 else { throw PhotoReadError.invalidData }
                    let image = try image(url, info: info, size: 64, listing: true)
                    details = image.2
                    if image.0.conforms(to: .rawImage) || PhotoFormat.isRaw(ext) { protections.insert(.raw) }
                }
                if !protections.contains(.raw), PhotoFormat.companionStems(of: url).contains(where: sidecars.contains) {
                    protections.insert(.sidecar)
                }
                details.isExternal = isExternal
                let key = PhotoAsset.ID.file(volume: volume, resource: String(info.st_ino))
                guard let item = PhotoAsset(id: key, sources: [id], revision: Self.revision(info),
                                            name: url.lastPathComponent, media: videos ? .video : .photo,
                                            createdAt: Date(timeIntervalSince1970: Double(info.st_birthtimespec.tv_sec)),
                                            byteCount: info.st_size, protections: protections, details: details) else {
                    throw PhotoReadError.invalidData
                }
                files[key] = (url, item)
                return item
            } catch is CancellationError { throw CancellationError() }
            catch {
                if url.path == root.path { throw PhotoReadError.sanitized(error) }
                switch PhotoReadError.sanitized(error) {
                case .permissionDenied: issues.skipped += 1
                case .notLocal: issues.unverified += 1
                case .disconnected: throw PhotoReadError.disconnected
                default: issues.errors += 1
                }
            }
        }
        try checkVolume()
        return nil
    }

    private func list(_ directory: URL, info: stat, videos: Bool) throws {
        environment.opened(directory)
        let fd = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw PhotoReadError.unavailable }
        var actual = stat()
        guard fstat(fd, &actual) == 0, actual.st_dev == device, actual.st_ino == info.st_ino,
              let stream = fdopendir(fd) else {
            close(fd)
            throw PhotoReadError.unavailable
        }
        defer { closedir(stream) }
        while true {
            try Task.checkCancellation()
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { throw PhotoReadError.unavailable }
                return
            }
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(bytes: $0.prefix(length), encoding: .utf8) }
            guard let name, name != ".", name != ".." else { continue }
            let child = directory.appendingPathComponent(name, isDirectory: entry.pointee.d_type == DT_DIR)
            let ext = child.pathExtension.lowercased()
            if videos && PhotoFormat.supports(ext) {
                stills.insert(child.deletingPathExtension().path.lowercased())
            }
            if ["xmp", "aae"].contains(ext) || (!videos && (ext == "mov" || PhotoFormat.isRaw(ext))) {
                sidecars.insert(child.deletingPathExtension().path.lowercased())
            }
            pending.append(child)
        }
    }

    static func revision(_ info: stat) -> String {
        let m = info.st_mtimespec, c = info.st_ctimespec
        return "\(info.st_size):\(m.tv_sec):\(m.tv_nsec):\(c.tv_sec):\(c.tv_nsec)"
    }

    private func checked(_ key: PhotoAsset.ID) throws -> (URL, stat, PhotoAsset) {
        try checkVolume()
        guard let (url, item) = files[key] else { throw PhotoReadError.unavailable }
        let info = try validate(url)
        guard key == .file(volume: volume, resource: String(info.st_ino)), info.st_nlink == 1,
              Self.revision(info) == item.revision else { throw PhotoReadError.unavailable }
        return (url, info, item)
    }

    func metadata(for key: PhotoAsset.ID) throws -> PhotoAsset {
        do { return try checked(key).2 }
        catch { throw PhotoReadError.sanitized(error) }
    }

    private func movie(_ url: URL, info: stat) throws -> AVURLAsset {
        let file = try openLocal(url, info: info)
        defer { try? file.close() }
        guard let header = try file.read(upToCount: 8), header.count == 8,
              ["ftyp","moov","mdat","wide","free"].contains(String(decoding: header.suffix(4), as: UTF8.self))
        else { throw PhotoReadError.invalidData }
        return AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue,
            AVURLAssetShouldSupportAliasDataReferencesKey: false
        ])
    }

    func thumbnail(for key: PhotoAsset.ID, maxPixelSize: Int) async throws -> CGImage {
        do {
            let (url, info, item) = try checked(key)
            if item.media == .video {
                guard maxPixelSize > 0 else { throw PhotoReadError.invalidData }
                let generator = AVAssetImageGenerator(asset: try movie(url, info: info))
                generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
                generator.appliesPreferredTrackTransform = true
                let frame = try await generator.image(at: .zero)
                _ = try checked(key)
                return frame.image
            }
            return try image(url, info: info, size: maxPixelSize).1
        } catch { throw PhotoReadError.sanitized(error) }
    }

    nonisolated private func openLocal(_ url: URL, info: stat) throws -> FileHandle {
        guard !whitelist.protectsRemoval(of: url.path) else { throw PhotoReadError.permissionDenied }
        environment.opened(url)
        let fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { throw PhotoReadError.unavailable }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var actual = stat()
        guard fstat(fd, &actual) == 0, actual.st_dev == device, actual.st_ino == info.st_ino,
              actual.st_nlink == 1, actual.st_mode & S_IFMT == S_IFREG,
              Self.revision(actual) == Self.revision(info) else { throw PhotoReadError.unavailable }
        return file
    }

    private static let captureFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ssXXXXX"
        return formatter
    }()

    private func image(_ url: URL, info: stat, size: Int, listing: Bool = false) throws -> (UTType, CGImage, PhotoAsset.Details) {
        guard size > 0 else { throw PhotoReadError.invalidData }
        // ImageIO reads the checked descriptor. It never reopens an unchecked path.
        let file = try openLocal(url, info: info)
        var callbacks = CGDataProviderDirectCallbacks(version: 0, getBytePointer: nil, releaseBytePointer: nil,
            getBytesAtPosition: { handle, buffer, offset, count in
                guard let handle else { return 0 }
                let file = Unmanaged<FileHandle>.fromOpaque(handle).takeUnretainedValue()
                return max(0, pread(file.fileDescriptor, buffer, count, offset))
            }, releaseInfo: { handle in
                if let handle { Unmanaged<FileHandle>.fromOpaque(handle).release() }
            })
        let reference = Unmanaged.passRetained(file)
        guard let provider = CGDataProvider(directInfo: reference.toOpaque(), size: info.st_size, callbacks: &callbacks)
        else { reference.release(); throw PhotoReadError.invalidData }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceShouldCacheImmediately: true]
        guard let source = CGImageSourceCreateWithDataProvider(provider, nil),
              let identifier = CGImageSourceGetType(source), let format = UTType(identifier as String),
              PhotoFormat.accepts(format), CGImageSourceGetCount(source) > 0,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw PhotoReadError.invalidData }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        var width = properties?[kCGImagePropertyPixelWidth] as? Int
        var height = properties?[kCGImagePropertyPixelHeight] as? Int
        if (5...8).contains(properties?[kCGImagePropertyOrientation] as? Int ?? 1) { swap(&width, &height) }
        let exif = properties?[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let offset = exif?[kCGImagePropertyExifOffsetTimeOriginal] as? String ?? "Z"
        let captured = (exif?[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap {
            Self.captureFormatter.date(from: $0 + offset)
        }
        let screenshot = listing && environment.screenshot(url, file)
        return (format, image, .init(width: width, height: height, path: url.path,
                                    format: format.identifier, captureDate: captured, isScreenshot: screenshot))
    }

    func original(for key: PhotoAsset.ID, chunkSize: Int) -> AsyncThrowingStream<Data, Error> {
        do {
            guard chunkSize > 0 else { throw PhotoReadError.invalidData }
            let (url, info, _) = try checked(key)
            let handle = try openLocal(url, info: info)
            return .init(unfolding: {
                _ = try await self.metadata(for: key)
                do { return try handle.read(upToCount: chunkSize) }
                catch { throw PhotoReadError.unavailable }
            })
        } catch { return .init { $0.finish(throwing: PhotoReadError.sanitized(error)) } }
    }
}

extension FolderPhotoSource {
    /// Bind the scan's own URL, never an arbitrary path supplied by the UI.
    func bind(_ asset: PhotoAsset, target: Bool) throws -> PhotoFileBinding {
        let (url, _, stored) = try checked(asset.id)
        guard asset.sources.contains(id), stored.revision == asset.revision,
              stored.details.path == asset.details.path, stored.protections.isSubset(of: asset.protections),
              url.path.hasPrefix(root.path + "/") else { throw PhotoReadError.unavailable }
        return PhotoFileBinding(url: url, open: {
            try self.checkVolume()
            let info = try self.validate(url)
            guard asset.id == .file(volume: self.volume, resource: String(info.st_ino)),
                  info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, Self.revision(info) == asset.revision,
                  !self.whitelist.protectsRemoval(of: url.path) else { throw PhotoReadError.unavailable }
            if target {
                let parent = url.deletingLastPathComponent()
                guard !PhotoFormat.isRaw(url.pathExtension),
                      info.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND) == 0,
                      access(parent.path, W_OK) == 0,
                      try url.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly == false
                else { throw PhotoReadError.permissionDenied }
                // A new companion does not necessarily change the image's mtime.
                let stems = PhotoFormat.companionStems(of: url)
                for name in try FileManager.default.contentsOfDirectory(atPath: parent.path) {
                    let file = parent.appendingPathComponent(name)
                    guard stems.contains(file.deletingPathExtension().path.lowercased()) else { continue }
                    let ext = file.pathExtension.lowercased()
                    if ["mov", "xmp", "aae"].contains(ext) || PhotoFormat.isRaw(ext) {
                        throw PhotoReadError.permissionDenied
                    }
                }
            }
            return try self.openLocal(url, info: info)
        })
    }
}
