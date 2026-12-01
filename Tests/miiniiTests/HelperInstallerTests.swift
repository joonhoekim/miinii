import Foundation
import Testing
@testable import MiiniiUI

private func shell(_ command: String) throws -> String {
    let process = Process(), out = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", command]
    process.standardOutput = out
    try process.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

@Test func theScriptAndItsArgumentsArriveAsTheyAre() throws {
    let path = "/tmp/it's \"a\" $(touch x) `y` \\ 한글/miinii-fand"
    let command = HelperInstaller.command("# it's\nprintf '%s|' \"$@\"", ["install", path])
    #expect(try shell(command) == "install|\(path)|")
}

@Test func failuresAreReadable() {
    #expect(HelperInstaller.failure("0:72: execution error: User canceled. (-128)\n") == nil)
    #expect(HelperInstaller.failure("0:72: execution error: The fan helper changed. (1)\n") == "The fan helper changed.")
}

@Test func hashesAsShasumDoes() {
    #expect(HelperInstaller.sha256(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
}
