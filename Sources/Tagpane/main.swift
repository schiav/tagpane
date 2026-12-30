import AppKit

// `--version` exits before any UI starts (used by Scripts/tests/test-package-app.sh).
if CommandLine.arguments.contains("--version") {
    print("Tagpane \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
