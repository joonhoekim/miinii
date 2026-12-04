import AppKit
import MiiniiUI

let arguments = CommandLine.arguments
func value(_ flag: String) -> String? {
    arguments.firstIndex(of: flag).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
}

if arguments.contains("--print") {
    print(Preview.read())
} else if let path = value("--render") {
    guard let (size, data) = Preview.png(style: value("--style"), bar: value("--bar").flatMap(Double.init),
                                               awake: arguments.contains("--awake")) else { exit(1) }
    try data.write(to: URL(fileURLWithPath: path))
    print("\(Int(size.width)) x \(Int(size.height)) pt")
} else {
    let app = NSApplication.shared
    let delegate = App()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    // As quitting from the menu does, so that the fans are given back.
    signal(SIGTERM, SIG_IGN)
    let terminate = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    terminate.setEventHandler { NSApplication.shared.terminate(nil) }
    terminate.activate()
    app.run()
}
