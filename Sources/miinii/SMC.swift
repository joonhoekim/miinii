import Foundation
import IOKit

/// Reads temperatures from the AppleSMC service. Needs no privileges.
final class SMC {
    private static let structSize = 80
    private var connection: io_connect_t = 0
    /// The keys the CPU temperature is read from, the hottest of them shown.
    private var keys: [(key: UInt32, size: UInt32)] = []

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else { return nil }
        keys = findKeys()
    }

    deinit { if connection != 0 { IOServiceClose(connection) } }

    func cpuTemperature() -> Double? {
        // Sensors of cores that are powered down read -4, 0 and the like.
        keys.compactMap { read($0.key, size: $0.size) }.filter { $0 > 10 && $0 < 130 }.max()
    }

    /// TCMz is the hottest point of the CPU and stays valid while cores are powered down.
    /// Chips without it fall back to the per-core sensors.
    private func findKeys() -> [(key: UInt32, size: UInt32)] {
        let hottest = Self.code("TCMz")
        if let size = floatSize(hottest), let t = read(hottest, size: size), t > 10, t < 130 {
            return [(hottest, size)]
        }
        // The count is the one big-endian integer read here; floats are little-endian.
        guard let info = call(Self.code("#KEY"), command: 9),
              let reply = call(Self.code("#KEY"), command: 5, size: Self.get(info, 28)) else { return [] }
        let count = reply[48..<52].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return (0..<count).compactMap { index in
            guard let reply = call(0, command: 8, index: index) else { return nil }
            let key = Self.get(reply, 0)
            guard key >> 16 == 0x5470 || key >> 16 == 0x5465 else { return nil }  // Tp, Te
            return floatSize(key).map { (key, $0) }
        }
    }

    private func floatSize(_ key: UInt32) -> UInt32? {
        guard let info = call(key, command: 9), Self.get(info, 32) == Self.code("flt ") else { return nil }
        return Self.get(info, 28)
    }

    private func read(_ key: UInt32, size: UInt32) -> Double? {
        call(key, command: 5, size: size).map { Double(Float(bitPattern: Self.get($0, 48))) }
    }

    private func call(_ key: UInt32, command: UInt8, size: UInt32 = 0, index: UInt32 = 0) -> [UInt8]? {
        var input = [UInt8](repeating: 0, count: Self.structSize)
        Self.put(&input, 0, key)
        Self.put(&input, 28, size)
        Self.put(&input, 44, index)
        input[42] = command
        var output = [UInt8](repeating: 0, count: Self.structSize)
        var length = Self.structSize
        let result = IOConnectCallStructMethod(connection, 2, input, Self.structSize, &output, &length)
        return result == kIOReturnSuccess && output[40] == 0 ? output : nil
    }

    private static func code(_ name: String) -> UInt32 { name.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private static func get(_ b: [UInt8], _ at: Int) -> UInt32 {
        (0..<4).reduce(0) { $0 | UInt32(b[at + $1]) << UInt32(8 * $1) }
    }

    private static func put(_ b: inout [UInt8], _ at: Int, _ v: UInt32) {
        for i in 0..<4 { b[at + i] = UInt8(truncatingIfNeeded: v >> UInt32(8 * i)) }
    }
}
