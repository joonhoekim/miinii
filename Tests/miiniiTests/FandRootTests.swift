import Foundation
import Testing
@testable import MiiniiUI

/// scripts/fand-root.sh with the paths in a directory of its own and what needs root replaced.
private struct Rig {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("miinii-root-\(UUID().uuidString)").path
    let text: String
    var tools: String { root + "/tools" }
    var dir: String { root + "/helpers" }
    var bin: String { dir + "/io.github.joonhoekim.miinii-fand" }
    var plist: String { root + "/daemons/io.github.joonhoekim.miinii-fand.plist" }
    var held: String { root + "/db/miinii-fand.held" }
    var helper: String { root + "/it's a helper" }
    var log: String { root + "/log" }
    var loaded: Bool { exists(root + "/loaded") }

    init() throws {
        let files = FileManager.default
        for d in ["tools", "helpers", "daemons", "db", "run", "var"] {
            try files.createDirectory(atPath: root + "/" + d, withIntermediateDirectories: true)
        }
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../scripts/fand-root.sh")
        var script = try String(contentsOf: source, encoding: .utf8)
        for (from, to) in [
            ("PATH=/usr/bin:/bin:/usr/sbin:/sbin", "PATH='\(root)/tools':/usr/bin:/bin:/usr/sbin:/sbin"),
            ("/Library/PrivilegedHelperTools", root + "/helpers"), ("/Library/LaunchDaemons", root + "/daemons"),
            ("/var/db/", root + "/db/"), ("/var/run/", root + "/run/"), ("/var/log/", root + "/var/"),
        ] {
            // Never with a path of the machine's left in it.
            guard script.contains(from) else { throw CocoaError(.fileReadCorruptFile) }
            script = script.replacingOccurrences(of: from, with: to)
        }
        text = script
        try "a helper".write(toFile: helper, atomically: true, encoding: .utf8)
        try tool("id", "echo 0")
        try tool("stat", "case $2 in %u) echo 0;; *) echo 755;; esac")
        try tool("chown", ":")
        try tool("launchctl", """
            echo "$1" >> '\(root)/log'
            case $1 in
            print) [ -e '\(root)/loaded' ];;
            bootout) rm -f '\(root)/loaded';;
            bootstrap) touch '\(root)/loaded';;
            esac
            """)
    }

    func tool(_ name: String, _ body: String) throws {
        try "#!/bin/sh\n\(body)\n".write(toFile: tools + "/" + name, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tools + "/" + name)
    }

    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
    func read(_ path: String) -> String? { try? String(contentsOfFile: path, encoding: .utf8) }
    var hash: String { HelperInstaller.sha256(Data("a helper".utf8)) }

    @discardableResult
    func run(_ arguments: String...) throws -> (status: Int32, error: String) {
        let process = Process(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", text, "fand-root"] + arguments
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
    func install() throws -> (status: Int32, error: String) { try run("install", helper, hash) }
    var leftovers: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasPrefix(".miinii") } }
}

@Test func installsAndRemoves() throws {
    let rig = try Rig()
    #expect(try rig.install().status == 0 && rig.loaded && rig.read(rig.bin) == "a helper" && rig.leftovers.isEmpty)
    let plist = try #require(NSDictionary(contentsOfFile: rig.plist))
    #expect(plist["ProgramArguments"] as? [String] == [rig.bin] && plist["RunAtLoad"] as? Bool == true)
    // What starts a helper that was killed, so that it gives the fans back.
    #expect((plist["KeepAlive"] as? [String: Bool]) == ["SuccessfulExit": false])
    let mode = try FileManager.default.attributesOfItem(atPath: rig.bin)[.posixPermissions] as? Int
    #expect(mode == 0o755)
    #expect(try rig.run("uninstall").status == 0 && !rig.loaded && !rig.exists(rig.bin) && !rig.exists(rig.plist))
    #expect(try rig.run("uninstall").status == 0)
}

@Test func replacesARunningHelperOnlyOnceAllIsReady() throws {
    let rig = try Rig()
    _ = try rig.install()
    try "another".write(toFile: rig.helper, atomically: true, encoding: .utf8)
    #expect(try rig.install().status != 0)  // not the helper that was hashed
    #expect(rig.loaded && rig.read(rig.bin) == "a helper" && rig.leftovers.isEmpty)
    #expect(rig.read(rig.log)?.contains("bootout") == false)
    #expect(try rig.run("install", rig.helper, HelperInstaller.sha256(Data("another".utf8))).status == 0)
    #expect(rig.loaded && rig.read(rig.bin) == "another")
}

@Test func refusesWhatItShould() throws {
    for (name, body) in [("id", "echo 501"), ("stat", "case $2 in %u) echo 501;; *) echo 755;; esac"),
                         ("stat", "case $2 in %u) echo 0;; *) echo 775;; esac"), ("stat", "case $2 in %u) echo 0;; *) echo 757;; esac")] {
        let rig = try Rig()
        try rig.tool(name, body)
        #expect(try rig.install().status != 0 && !rig.exists(rig.bin) && !rig.loaded, "\(body)")
    }
    let rig = try Rig()
    #expect(try rig.run().status != 0 && rig.run("install").status != 0 && rig.run("install", rig.helper).status != 0)
    #expect(try rig.run("install", "/nonexistent", rig.hash).status != 0 && rig.run("install", rig.dir, rig.hash).status != 0)
    #expect(try rig.run("install", rig.helper, "").status != 0 && !rig.exists(rig.bin) && rig.leftovers.isEmpty)
}

@Test func refusesADirectoryThatIsALink() throws {
    let rig = try Rig()
    try FileManager.default.moveItem(atPath: rig.dir, toPath: rig.root + "/elsewhere")
    try FileManager.default.createSymbolicLink(atPath: rig.dir, withDestinationPath: rig.root + "/elsewhere")
    #expect(try rig.install().status != 0 && !rig.loaded)
}

@Test func aSticky1755DirectoryIsFine() throws {
    let rig = try Rig()
    try rig.tool("stat", "case $2 in %u) echo 0;; *) echo 1755;; esac")
    #expect(try rig.install().status == 0)
}

@Test func fansThatWereNotGivenBackKeepTheHelper() throws {
    let rig = try Rig()
    _ = try rig.install()
    try "".write(toFile: rig.held, atomically: true, encoding: .utf8)
    let (status, error) = try rig.run("uninstall")
    #expect(status != 0 && error.contains("not given back") && rig.loaded && rig.exists(rig.bin) && rig.exists(rig.plist))
}

@Test func aBootstrapThatFailsAtFirstIsTriedAgain() throws {
    let rig = try Rig()
    try rig.tool("launchctl", """
        case $1 in
        print) exit 1;;
        bootstrap) n=$(cat '\(rig.root)/n' 2>/dev/null || echo 0); echo $((n + 1)) > '\(rig.root)/n'; [ "$n" -ge 1 ];;
        esac
        """)
    #expect(try rig.install().status == 0)
}

@Test func scriptsParse() throws {
    let scripts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../scripts")
    for file in try FileManager.default.contentsOfDirectory(at: scripts, includingPropertiesForKeys: nil) where file.pathExtension == "sh" {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-n", file.path]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "\(file.lastPathComponent)")
    }
}
