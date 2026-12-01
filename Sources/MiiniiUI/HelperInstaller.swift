import CommonCrypto
import Foundation

/// Installs the helper that came with the app, after macOS asked for an administrator's password.
@MainActor
final class HelperInstaller {
    enum State { case missing, outdated, current }

    nonisolated static let directory = "/Library/PrivilegedHelperTools"
    nonisolated private static let label = "io.github.joonhoekim.miinii-fand"

    private(set) var busy = false
    private let helper: URL
    private let script: URL
    private let installed: String
    private let plist: String
    private let tool: URL

    init(bundle: URL = Bundle.main.bundleURL, installed: String = "\(directory)/\(label)",
         plist: String = "/Library/LaunchDaemons/\(label).plist", tool: URL = URL(fileURLWithPath: "/usr/bin/osascript")) {
        helper = bundle.appendingPathComponent("Contents/Helpers/miinii-fand")
        script = bundle.appendingPathComponent("Contents/Resources/fand-root.sh")
        self.installed = installed
        self.plist = plist
        self.tool = tool
    }

    /// nil where there is nothing to install from, as outside an app bundle.
    var state: State? {
        let files = FileManager.default
        guard files.fileExists(atPath: helper.path), files.fileExists(atPath: script.path) else { return nil }
        guard files.fileExists(atPath: installed), files.fileExists(atPath: plist) else { return .missing }
        return files.contentsEqual(atPath: helper.path, andPath: installed) ? .current : .outdated
    }

    /// What to say of the helper, if anything.
    func note(_ state: State?, running: Bool) -> String? {
        if busy { return "Changing the fan helper…" }
        switch state {
        case .outdated: return "The fan helper is another version"
        case .missing where !running: return "The fan helper is not installed"
        default: return running ? nil : "The fan helper is not running"
        }
    }

    func install(_ done: @escaping @MainActor (String?) -> Void) {
        guard let data = try? Data(contentsOf: helper) else { return done("The app does not contain the helper.") }
        run(["install", helper.path, Self.sha256(data)], "miinii wants to install its fan helper.", done)
    }

    func uninstall(_ done: @escaping @MainActor (String?) -> Void) {
        run(["uninstall"], "miinii wants to remove its fan helper.", done)
    }

    /// `done` gets why it failed; nothing where it worked or the password was not given.
    private func run(_ arguments: [String], _ prompt: String, _ done: @escaping @MainActor (String?) -> Void) {
        guard !busy else { return }
        // Read before the password is asked for, so a change meanwhile does not become root's.
        guard let text = try? String(contentsOf: script, encoding: .utf8) else {
            return done("The app does not contain the installer.")
        }
        let process = Process()
        let errors = Pipe()
        process.executableURL = tool
        process.arguments = [
            "-e", "on run argv",
            "-e", "do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges",
            "-e", "end run",
            Self.command(text, arguments), prompt,
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        process.terminationHandler = { process in
            let output = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let failure = process.terminationStatus == 0 ? nil : Self.failure(output)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.busy = false
                    done(failure)
                }
            }
        }
        do {
            try process.run()
            busy = true
        } catch {
            done(error.localizedDescription)
        }
    }

    nonisolated static func command(_ script: String, _ arguments: [String]) -> String {
        (["/bin/sh", "-c", script, "fand-root"] + arguments).map(quote).joined(separator: " ")
    }

    nonisolated static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// nil for a password that was not given: osascript ends its errors with a number.
    nonisolated static func failure(_ output: String) -> String? {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix("(-128)") { return nil }
        guard let start = text.range(of: "execution error: ") else { return text }
        return text[start.upperBound...].replacingOccurrences(of: #" \(-?\d+\)$"#, with: "", options: .regularExpression)
    }

    nonisolated static func sha256(_ data: Data) -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), &digest) }
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
