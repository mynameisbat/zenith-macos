import SwiftUI
import ZenithCore

/// Stand-ins so the Settings pictures look the same on every Mac. (The mocks are in ZenithTestSupport, which the app
/// does not link.)
struct ScreenshotPermissions: PermissionsServiceProtocol {
    func checkScreenRecordingPermission() -> Bool { true }
    func checkAccessibilityPermission() -> Bool { false }
    func requestScreenRecordingPermission() -> Bool { true }
    func requestAccessibilityPermission() -> Bool { false }
    func openScreenRecordingSettings() -> Bool { false }
    func openAccessibilitySettings() -> Bool { false }
    func calendarAccess() -> CalendarAccessState { .granted }
    func microphoneAccess() -> MicrophoneAccess { .notDetermined }
}

struct ScreenshotLoginItem: LaunchAtLoginServiceProtocol {
    var isEnabled: Bool { true }
    var status: LaunchAtLoginStatus { .enabled }
    func enable() throws {}
    func disable() throws {}
}

/// Never asks GitHub: the renderer only shows `sampleRelease`.
struct ScreenshotUpdateFeed: UpdateFeed {
    static let sampleRelease = UpdateRelease(
        version: AppVersion("9.9.0")!,
        tag: "v9.9.0",
        assetName: "Zenith-9.9.0.dmg",
        downloadURL: URL(string: "https://github.com/mynameisbat/zenith-macos/releases/download/v9.9.0/Zenith-9.9.0.dmg")!,
        assetSize: 4_000_000,
        sha256: nil
    )

    func latestRelease() async throws -> UpdateRelease? { Self.sampleRelease }
}

/// Installs nothing and reads nothing: the picture always shows the Install button.
struct ScreenshotUpdateInstaller: UpdateInstalling {
    struct NotAvailable: Error {}

    func install(_ release: UpdateRelease, progress: @escaping @Sendable (UpdateInstallProgress) -> Void) async throws -> URL {
        throw NotAvailable()
    }

    func downloadForManualInstall(_ release: UpdateRelease, progress: @escaping @Sendable (Double?) -> Void) async throws -> URL {
        throw NotAvailable()
    }

    func automaticInstallRefusal() -> UpdateInstallRefusal? { nil }
}

/// The desktop behind the clipboard strip in `--render-screenshots`: three soft colour blobs, so the translucent
/// stand-in has something to show through.
struct ClipboardPictureBackdrop: View {
    let isDark: Bool

    var body: some View {
        ZStack {
            (isDark ? Color(red: 0.04, green: 0.05, blue: 0.09) : Color(red: 0.93, green: 0.94, blue: 0.97))
            Circle().fill(isDark ? Color(red: 0.17, green: 0.23, blue: 0.56) : Color(red: 0.55, green: 0.65, blue: 1.0))
                .frame(width: 560, height: 480).blur(radius: 110).offset(x: -300, y: -120)
            Circle().fill(isDark ? Color(red: 0.42, green: 0.17, blue: 0.48) : Color(red: 1.0, green: 0.62, blue: 0.80))
                .frame(width: 500, height: 440).blur(radius: 110).offset(x: 330, y: -60).opacity(0.8)
            Circle().fill(isDark ? Color(red: 0.05, green: 0.37, blue: 0.43) : Color(red: 0.50, green: 0.88, blue: 0.85))
                .frame(width: 560, height: 380).blur(radius: 110).offset(x: 0, y: 190).opacity(0.8)
        }
    }
}
