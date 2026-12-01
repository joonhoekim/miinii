import Darwin
import Foundation
import Testing
@testable import MiiniiUI

@Test func cpuTicks() {
    #expect(Ticks(busy: 30, total: 200).percent(since: Ticks(busy: 10, total: 100)) == 20)
    #expect(Ticks(busy: 10, total: 100).percent(since: Ticks(busy: 10, total: 100)) == nil)
    // Both counters wrapped.
    #expect(Ticks(busy: 4, total: 49).percent(since: Ticks(busy: .max - 5, total: .max - 50)) == 10)
}

@Test func purgeablePagesAreNotUsed() {
    #expect(usedPages(internal: 100, purgeable: 30, wired: 10, compressed: 5) == 85)
    #expect(usedPages(internal: 10, purgeable: 30, wired: 1, compressed: 0) == 1)
    #expect(usedPages(internal: .max, purgeable: 0, wired: .max, compressed: .max) == 3 * UInt64(UInt32.max))
}

@Test func percentages() {
    #expect(Sample(memoryUsed: 1, memoryTotal: 4, diskFree: 1, diskTotal: 4).memory == 25)
    #expect(Sample(diskFree: 1, diskTotal: 4).disk == 75 && Sample(diskFree: 9, diskTotal: 4).disk == 0)
    #expect(Sample().memory == nil && Sample().disk == nil)
}

@Test func anInterfaceThatHasJustComeUpCountsFromThere() {
    let moved = traffic(["en0": Traffic(received: 150, sent: 20), "en7": Traffic(received: 999_999, sent: 999_999)],
                        since: ["en0": Traffic(received: 100, sent: 5), "en1": Traffic(received: 5, sent: 5)])
    #expect(moved == Traffic(received: 50, sent: 15))
}

private func message(_ index: UInt16, _ received: UInt64, _ sent: UInt64, type: Int32 = RTM_IFINFO2, extra: Int = 0) -> [UInt8] {
    var m = if_msghdr2()
    m.ifm_msglen = UInt16(MemoryLayout<if_msghdr2>.size + extra)
    m.ifm_type = UInt8(type)
    m.ifm_index = index
    m.ifm_data.ifi_ibytes = received
    m.ifm_data.ifi_obytes = sent
    return withUnsafeBytes(of: m, Array.init) + [UInt8](repeating: 0xAA, count: extra)
}

private func parse(_ bytes: [UInt8]) -> [String: Traffic] {
    let names: [UInt16: String] = [1: "lo0", 2: "en0", 3: "utun4", 4: "en1"]
    return bytes.withUnsafeBytes { interfaceCounters($0) { names[$0] ?? "" } }
}

@Test func physicalInterfacesAreCounted() {
    // Unaligned ends, and a message of another type in between.
    let list = message(1, 9, 9) + message(2, 1 << 40, 7, extra: 3) + message(2, 5, 5, type: RTM_NEWADDR)
        + message(3, 9, 9) + message(4, 1, 2, extra: 1) + message(9, 9, 9)
    #expect(parse(list) == ["en0": Traffic(received: 1 << 40, sent: 7), "en1": Traffic(received: 1, sent: 2)])
}

@Test func aListThatIsCutOffIsReadAsFarAsItGoes() {
    let list = message(2, 1, 1) + message(4, 1, 1)
    for length in 0...list.count { #expect(parse(Array(list[..<length])).count <= 2) }
    #expect(parse(Array(list[..<(list.count - 1)])).keys.sorted() == ["en0"])
    #expect(parse([UInt8](repeating: 0, count: 400)).isEmpty)
    #expect(parse([UInt8](repeating: 0xFF, count: 400)).isEmpty)
}

@Test func thisMachineCanBeRead() throws {
    let sampler = Sampler()
    let first = sampler.sample()
    #expect(first.cpu == nil && first.down == nil && first.up == nil)
    Thread.sleep(forTimeInterval: 0.3)
    let s = sampler.sample()
    var size: UInt64 = 0, length = 8
    sysctlbyname("hw.memsize", &size, &length, nil, 0)
    #expect(s.memoryTotal == size && s.memoryUsed > 0 && s.memoryUsed <= size)
    #expect((0...100).contains(try #require(s.cpu)))
    #expect(s.diskTotal > 0 && s.diskFree <= s.diskTotal)
    #expect(try #require(s.down) >= 0 && #require(s.up) >= 0)
    if let t = s.temperature { #expect((10...130).contains(t)) }
}
