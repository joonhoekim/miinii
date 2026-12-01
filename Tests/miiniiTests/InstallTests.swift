import Foundation
import Testing

/// scripts/install.sh in a checkout of its own, with what it would touch of the machine replaced.
private struct Rig {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("miinii-install-\(UUID().uuidString)").path
    var apps: String { root + "/my apps" }
    var app: String { apps + "/miinii.app" }
    var installed: String { root + "/installed-fand" }
    var log: String { (try? String(contentsOfFile: root + "/log", encoding: .utf8)) ?? "" }
    let script: String

    init() throws {
        let files = FileManager.default
        for d in ["checkout/scripts", "tools"] { try files.createDirectory(atPath: root + "/" + d, withIntermediateDirectories: true) }
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../scripts/install.sh")
        var text = try String(contentsOf: source, encoding: .utf8)
        for (from, to) in [("/Library/PrivilegedHelperTools/io.github.joonhoekim.miinii-fand", root + "/installed-fand"),
                           ("/Library/LaunchDaemons/io.github.joonhoekim.miinii-fand.plist", root + "/plist")] {
            // Never with a path of the machine's left in it.
            guard text.contains(from) else { throw CocoaError(.fileReadCorruptFile) }
            text = text.replacingOccurrences(of: from, with: to)
        }
        script = root + "/checkout/scripts/install.sh"
        try text.write(toFile: script, atomically: true, encoding: .utf8)
        try "echo root".write(toFile: root + "/checkout/scripts/fand-root.sh", atomically: true, encoding: .utf8)
        try tool("uname", "case $1 in -s) echo Darwin;; *) echo arm64;; esac")
        try tool("id", "echo 501")
        try tool("xcrun", ":")
        try tool("open", "echo \"open $1\" >> '\(root)/log'")
        try tool("sudo", "shift 3; echo \"sudo $*\" >> '\(root)/log'")
        try tool("pgrep", ":")
        try build("new")
    }

    func tool(_ name: String, _ body: String) throws { try executable(root + "/tools/" + name, body) }
    private func executable(_ path: String, _ body: String) throws {
        try "#!/bin/sh -e\n\(body)\n".write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
    }
    /// What building leaves.
    func build(_ version: String) throws {
        try executable(root + "/checkout/scripts/build-app.sh", """
            mkdir -p dist/miinii.app/Contents/Helpers
            echo \(version) > dist/miinii.app/version
            echo fand-\(version) > dist/miinii.app/Contents/Helpers/miinii-fand
            """)
    }
    var version: String? { (try? String(contentsOfFile: app + "/version", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) }
    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    @discardableResult
    func run(_ arguments: String..., piped: Bool = false, environment: [String: String] = [:]) throws -> (status: Int32, output: String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = piped ? ["-s", "--"] + arguments : [script] + arguments
        if piped { process.standardInput = FileHandle(forReadingAtPath: script) }
        process.currentDirectoryURL = URL(fileURLWithPath: root)
        process.environment = ["PATH": root + "/tools:/usr/bin:/bin", "HOME": root, "APPS": apps].merging(environment) { $1 }
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

@Test func installingMovesTheAppAndOpensIt() throws {
    let rig = try Rig()
    #expect(try rig.run().status == 0 && rig.version == "new" && rig.log == "open \(rig.app)\n")
    #expect(!rig.exists(rig.root + "/checkout/dist/miinii.app") && !rig.exists(rig.apps + "/.miinii.app.new"))
    try rig.build("newer")
    #expect(try rig.run(environment: ["NO_OPEN": "1"]).status == 0 && rig.version == "newer" && rig.log == "open \(rig.app)\n")
}

@Test func aBuildThatFailsLeavesWhatIsThere() throws {
    let rig = try Rig()
    try rig.run()
    try "#!/bin/sh\nexit 1\n".write(toFile: rig.root + "/checkout/scripts/build-app.sh", atomically: false, encoding: .utf8)
    // Of an earlier build, which may be anything.
    try FileManager.default.createDirectory(atPath: rig.root + "/checkout/dist/miinii.app", withIntermediateDirectories: true)
    #expect(try rig.run().status != 0 && rig.version == "new")
}

@Test func theHelperIsInstalledOnlyIfAskedAndDifferent() throws {
    let rig = try Rig()
    #expect(try rig.run().status == 0 && !rig.log.contains("sudo"))
    try "fand-old\n".write(toFile: rig.installed, atomically: true, encoding: .utf8)
    #expect(try rig.run().output.contains("another version") && !rig.log.contains("sudo"))
    #expect(try rig.run("--helper").status == 0 && rig.log.contains("fand-root install \(rig.app)/Contents/Helpers/miinii-fand "))
    try "fand-new\n".write(toFile: rig.installed, atomically: true, encoding: .utf8)
    let before = rig.log.components(separatedBy: "sudo").count
    #expect(try rig.run("--helper").status == 0 && rig.log.components(separatedBy: "sudo").count == before)
}

@Test func uninstallingRemovesBoth() throws {
    let rig = try Rig()
    try rig.run()
    #expect(try rig.run("--uninstall").status == 0 && !rig.exists(rig.app) && !rig.log.contains("sudo"))
    try rig.run()
    try "".write(toFile: rig.installed, atomically: true, encoding: .utf8)
    #expect(try rig.run("--uninstall").status == 0 && !rig.exists(rig.app) && rig.log.contains("sudo fand-root uninstall"))
}

@Test func aHelperThatStaysKeepsTheApp() throws {
    let rig = try Rig()
    try rig.run()
    try "".write(toFile: rig.installed, atomically: true, encoding: .utf8)
    try rig.tool("sudo", "exit 1")
    #expect(try rig.run("--uninstall").status != 0 && rig.exists(rig.app))
}

@Test func onlyTheAppItselfIsStopped() throws {
    let rig = try Rig()
    func sleeper() throws -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sleep")
        p.arguments = ["60"]
        try p.run()
        return p
    }
    let app = try sleeper(), other = try sleeper()
    defer { other.terminate() }
    try rig.tool("pgrep", "for p in \(app.processIdentifier) \(other.processIdentifier); do if kill -0 $p 2>/dev/null; then echo $p; fi; done")
    try rig.tool("ps", "case $4 in \(app.processIdentifier)) echo /x/miinii.app/Contents/MacOS/miinii;; *) echo /usr/local/bin/miinii;; esac")
    #expect(try rig.run().status == 0 && other.isRunning && rig.version == "new")
    app.waitUntilExit()
    #expect(app.terminationReason == .uncaughtSignal)
}

@Test func anAppThatDoesNotQuitIsNotReplaced() throws {
    let rig = try Rig()
    try rig.run()
    try rig.build("newer")
    try rig.tool("pgrep", "echo 999999")
    try rig.tool("ps", "echo /x/miinii.app/Contents/MacOS/miinii")
    try rig.tool("sleep", ":")
    #expect(try rig.run().status != 0 && rig.version == "new")
}

@Test func refusesWhatItCannotDo() throws {
    for (name, body) in [("uname", "echo Linux"), ("id", "echo 0"), ("xcrun", "exit 1")] {
        let rig = try Rig()
        try rig.tool(name, body)
        #expect(try rig.run().status != 0 && !rig.exists(rig.app), "\(name)")
    }
    let rig = try Rig()
    #expect(try rig.run("--nonsense").status != 0 && !rig.exists(rig.app))
}

@Test func worksFromAPipeWithoutACheckout() throws {
    let rig = try Rig()
    try rig.tool("git", "for a; do last=$a; done; echo \"git $*\" >> '\(rig.root)/log'; cp -R '\(rig.root)/checkout' \"$last\"")
    #expect(try rig.run(piped: true).status == 0 && rig.version == "new" && rig.log.contains("https://github.com/joonhoekim/miinii "))
    #expect(try rig.run("--uninstall", piped: true).status == 0 && !rig.exists(rig.app))
}

@Test func halfADownloadDoesNothing() throws {
    let rig = try Rig()
    let text = try String(contentsOfFile: rig.script, encoding: .utf8)
    for share in [0.3, 0.5, 0.7, 0.9, 0.98] {
        try String(text.prefix(Int(Double(text.count) * share))).write(toFile: rig.script, atomically: true, encoding: .utf8)
        _ = try rig.run(piped: true)
        #expect(!rig.exists(rig.app) && rig.log.isEmpty)
    }
}
