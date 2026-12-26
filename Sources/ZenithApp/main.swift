import AppKit
import Synchronization
import ZenithFoundation
import ZenithUI

// 1. CLI arguments handling for fast verification and CI automation
let arguments = CommandLine.arguments

if arguments.contains("--version") {
    print("Zenith \(ZenithVersion.current)")
    exit(0)
}

if arguments.contains("--smoke-test") {
    print("ZenithApp: Smoke test passed successfully.")
    exit(0)
}

if let flag = arguments.firstIndex(of: "--render-screenshots"), flag + 1 < arguments.count {
    let directory = URL(fileURLWithPath: arguments[flag + 1])
    exit(MainActor.assumeIsolated { ScreenshotRenderer.run(outputDirectory: directory) })
}

if arguments.contains("--check-screen-capture") {
    // Captures the main display with ScreenCaptureKit and checks its pixel size. Needs the Screen Recording permission of whatever started it.
    final class ExitCode: Sendable { let value = Mutex<Int32>(0) }
    let result = ExitCode()
    let finished = DispatchSemaphore(value: 0)
    Task.detached {
        let status = await ScreenCaptureDiagnostic.run()
        result.value.withLock { $0 = status }
        finished.signal()
    }
    finished.wait()
    exit(result.value.withLock { $0 })
}

if arguments.contains("--help") {
    print("""
    Zenith \(ZenithVersion.current) - Precision Mac Workspace
    Usage:
      swift run Zenith [options]

    Options:
      --smoke-test    Verify executable launch and exit immediately
      --version       Print application version
      --render-screenshots DIR
                      Write PNGs of the main views, drawn with made-up data, into DIR (used for the website)
      --check-screen-capture
                      Capture the main display and check it has the native pixel size (needs Screen Recording permission)
      --help          Show this help message
    """)
    exit(0)
}


// 2. Initialize NSApplication singleton
let app = NSApplication.shared

// 3. Set activation policy to .accessory BEFORE running event loop
// Suppresses Dock icon and Cmd-Tab application switcher
app.setActivationPolicy(.zenith)

// 4. Instantiate and assign application delegate
let delegate = AppDelegate()
app.delegate = delegate

// 5. Start main AppKit event loop
app.run()
