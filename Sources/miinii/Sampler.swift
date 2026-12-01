import Darwin
import Foundation
import SMCKit

struct Sample {
    var cpu: Double?
    var temperature: Double?
    var memoryUsed: UInt64 = 0
    var memoryTotal: UInt64 = 0
    var diskFree: UInt64 = 0
    var diskTotal: UInt64 = 0
    /// Bytes a second; nil until two samples have been taken.
    var down: Double?
    var up: Double?

    var memory: Double? { Self.percent(memoryUsed, memoryTotal) }
    var disk: Double? { Self.percent(diskTotal - min(diskFree, diskTotal), diskTotal) }

    private static func percent(_ part: UInt64, _ whole: UInt64) -> Double? {
        whole > 0 ? Double(part) / Double(whole) * 100 : nil
    }
}

struct Traffic { var received: UInt64; var sent: UInt64 }

/// Interface counters wrap at 32 bits on some systems.
func counterDelta(_ old: UInt64, _ new: UInt64) -> UInt64 {
    if new >= old { return new - old }
    let wrap: UInt64 = 1 << 32
    // Only a counter that was near the top has wrapped; else the interface was reset.
    return old < wrap && old > wrap / 2 ? wrap - old + new : 0
}

final class Sampler {
    private static let diskPeriod = Duration.seconds(60)

    /// Interface names by index: if_indextoname lists every interface on each call.
    private var names: [UInt16: String] = [:]
    private let host = mach_host_self()
    private let smc = SMC()
    private let clock = ContinuousClock()
    private var ticks: (busy: UInt32, total: UInt32)?
    private var traffic: (at: ContinuousClock.Instant, counters: [String: Traffic])?
    private var diskAt: ContinuousClock.Instant?
    private var disk: (free: UInt64, total: UInt64) = (0, 0)

    func sample() -> Sample {
        var s = Sample()
        s.cpu = cpu()
        s.temperature = smc?.cpuTemperature()
        s.memoryTotal = ProcessInfo.processInfo.physicalMemory
        s.memoryUsed = memoryUsed()
        (s.diskFree, s.diskTotal) = diskSpace()
        if let rates = networkRates() { (s.down, s.up) = rates }
        return s
    }

    private func cpu() -> Double? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = info.cpu_ticks
        let busy = user &+ system &+ nice
        let now = (busy: busy, total: busy &+ idle)
        defer { ticks = now }
        guard let last = ticks else { return nil }
        let total = now.total &- last.total
        return total > 0 ? min(100, Double(now.busy &- last.busy) / Double(total) * 100) : nil
    }

    /// App memory, wired and compressed, as Activity Monitor's "Memory Used".
    private func memoryUsed() -> UInt64 {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let app = UInt64(info.internal_page_count) - min(UInt64(info.purgeable_count), UInt64(info.internal_page_count))
        return (app + UInt64(info.wire_count) + UInt64(info.compressor_page_count)) * UInt64(getpagesize())
    }

    private func diskSpace() -> (UInt64, UInt64) {
        let now = clock.now
        if let at = diskAt, now - at < Self.diskPeriod { return disk }
        // As Finder and Stats count it: what macOS can purge on demand is free.
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        if let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
           let free = values.volumeAvailableCapacityForImportantUsage, let total = values.volumeTotalCapacity {
            disk = (UInt64(max(0, free)), UInt64(max(0, total)))
            diskAt = now
        }
        return disk
    }

    private func networkRates() -> (Double, Double)? {
        let now = clock.now
        let counters = counters()
        defer { traffic = (now, counters) }
        guard let last = traffic else { return nil }
        let seconds = (now - last.at) / .seconds(1)
        guard seconds > 0 else { return nil }
        var down: UInt64 = 0, up: UInt64 = 0
        for (name, new) in counters {
            guard let old = last.counters[name] else { continue }
            down += counterDelta(old.received, new.received)
            up += counterDelta(old.sent, new.sent)
        }
        return (Double(down) / seconds, Double(up) / seconds)
    }

    /// Physical interfaces only: what a VPN or a bridge carries passes through one of these too.
    private func counters() -> [String: Traffic] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0 else { return [:] }
        length += length / 4  // the list may grow between the two calls
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 else { return [:] }
        var found: [String: Traffic] = [:]
        buffer.withUnsafeBytes { raw in
            var at = 0
            while at + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: at, as: if_msghdr.self)
                if header.ifm_msglen == 0 { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, at + MemoryLayout<if_msghdr2>.size <= length {
                    let message = raw.loadUnaligned(fromByteOffset: at, as: if_msghdr2.self)
                    let name = name(of: message.ifm_index)
                    if name.hasPrefix("en") {
                        found[name] = Traffic(
                            received: message.ifm_data.ifi_ibytes, sent: message.ifm_data.ifi_obytes)
                    }
                }
                at += Int(header.ifm_msglen)
            }
        }
        return found
    }

    private func name(of index: UInt16) -> String {
        if let known = names[index] { return known }
        var buffer = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
        guard if_indextoname(UInt32(index), &buffer) != nil else { return "" }
        let name = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        names[index] = name
        return name
    }
}
