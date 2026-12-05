import AppKit

if CommandLine.arguments.contains("--sound-check") {
    SoundCheck.run()
    exit(0)
}

// 이미 다른 Snowkyo가 떠 있으면 두 번째는 바로 끝낸다 (눈이 두 겹으로 내리지 않게)
if let bundleID = Bundle.main.bundleIdentifier {
    let me = ProcessInfo.processInfo.processIdentifier
    let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .filter { $0.processIdentifier != me }
    if !others.isEmpty { exit(0) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
