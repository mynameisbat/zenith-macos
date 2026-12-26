import Foundation

/// Constants that more than one place needs. `Config/Info.plist` repeats the bundle identifier and the minimum macOS,
/// because the bundle is assembled by a script.
package enum AppConfiguration {
    package static let bundleIdentifier = "com.zenith.workspace"
    /// The oldest macOS Zenith runs on.
    package static let minimumSystemVersion = "27.0"

    /// The GitHub repository releases come from, as the path part of its URLs.
    package static let repositoryPath = "/mynameisbat/zenith-macos"
    package static let repositoryURL = URL(string: "https://github.com\(repositoryPath)")!
    package static let latestReleaseEndpoint = URL(string: "https://api.github.com/repos\(repositoryPath)/releases/latest")!

    /// The only address the local proxy listens on.
    package static let loopbackAddress = "127.0.0.1"
    package static let defaultProxyPort: UInt16 = 8080

    /// Zenith's folder inside `~/Library/Application Support`.
    package static let applicationSupportFolderName = "Zenith"
}
