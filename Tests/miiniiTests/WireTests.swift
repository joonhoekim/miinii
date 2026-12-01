import Foundation
import Testing
@testable import FanControl

private func place() -> String { NSTemporaryDirectory() + "m\(UInt32.random(in: 0 ... .max))" }

/// Answers one connection, on a real socket.
private func serve(_ path: String, _ body: @escaping @Sendable (Int32) -> Void) -> Int32 {
    let listener = socket(AF_UNIX, SOCK_STREAM, 0)
    #expect(Wire.withAddress(path, { bind(listener, $0, $1) }) == 0 && listen(listener, 1) == 0)
    Thread.detachNewThread {
        let fd = accept(listener, nil, nil)
        body(fd)
        close(fd)
    }
    return listener
}

@Test func asksAndIsAnswered() {
    let path = place()
    let listener = serve(path) { fd in Wire.send(fd, "holding 40 " + (Wire.receive(fd) ?? "")) }
    #expect(Wire.ask("renew", at: path) == ["holding", "40", "renew"])
    close(listener)
    unlink(path)
}

@Test func noHelperIsNoAnswer() { #expect(Wire.ask("status", at: place()) == nil) }

@Test func aHelperThatHangsUpIsNoAnswer() {
    let path = place()
    let listener = serve(path) { _ in }
    #expect(Wire.ask("status", at: path) == nil)
    close(listener)
    unlink(path)
}

@Test func aHelperThatDoesNotAnswerIsNotWaitedForLong() {
    let path = place()
    let listener = serve(path) { _ in Thread.sleep(forTimeInterval: 5) }
    let began = Date()
    #expect(Wire.ask("status", at: path) == nil && Date().timeIntervalSince(began) < 4)
    close(listener)
    unlink(path)
}

@Test func theMarkerIsAFile() {
    let path = place(), marker = FileMarker(path)
    #expect(!marker.isSet && marker.set() && marker.isSet && marker.set())
    #expect(FileMarker(path).isSet)
    marker.clear()
    #expect(!marker.isSet)
}

@Test func theMarkerIsNotWrittenThroughALink() throws {
    let path = place(), target = place()
    try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
    #expect(!FileMarker(path).set() && FileMarker(path).isSet && !FileManager.default.fileExists(atPath: target))
    unlink(path)
}

@Test func theMarkerThatCannotBeWrittenFails() { #expect(!FileMarker("/nonexistent/marker").set()) }

@Test func everyStateHasAReply() {
    let fake = FakeSMC.machine(), c = Controller(SMCFans(fake.smc()), MemoryMarker())
    for level in Level.allCases { #expect(Wire.parse("set \(level.rawValue) boost") == .set(level, .boost)) }
    for policy in HeatPolicy.allCases { #expect(Wire.parse("set 40 \(policy.rawValue)") == .set(.raised, policy)) }
    #expect(Wire.reply(c) == "auto")
    c.willSleep()
    c.set(.full, at: 0)
    #expect(Wire.reply(c) == "auto sleep")
}
