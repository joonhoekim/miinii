import Foundation
import IOKit

/// The AppleSMC service. Reading needs no privileges, writing needs root.
public final class SMC {
    public static let structSize = 80
    private var connection: io_connect_t = 0
    /// Sends one request struct and gives the reply's, or nil where it did not arrive.
    private let send: ([UInt8]) -> [UInt8]?
    /// The keys the CPU temperature is read from, the hottest of them shown.
    private var keys: [(key: UInt32, size: UInt32)] = []

    public convenience init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else { return nil }
        self.init(connection) { input in
            var output = [UInt8](repeating: 0, count: Self.structSize)
            var length = Self.structSize
            let result = IOConnectCallStructMethod(connection, 2, input, input.count, &output, &length)
            return result == kIOReturnSuccess ? output : nil
        }
    }

    public init(_ connection: io_connect_t = 0, send: @escaping ([UInt8]) -> [UInt8]?) {
        self.connection = connection
        self.send = send
        keys = findKeys()
    }

    deinit { if connection != 0 { IOServiceClose(connection) } }

    public func cpuTemperature() -> Double? {
        // Sensors of cores that are powered down read -4, 0 and the like.
        keys.compactMap { read($0.key, size: $0.size) }.filter { $0 > 10 && $0 < 130 }.max()
    }

    /// Whether the chip has the key: unless the SMC says there is none, as any other failure may pass.
    public func has(_ name: String) -> Bool { send(Self.request(Self.code(name), command: 9))?[40] != 0x84 }

    public func bytes(_ name: String) -> [UInt8]? {
        let key = Self.code(name)
        guard let info = call(key, command: 9) else { return nil }
        let size = Self.get(info, 28)
        guard size > 0, size <= 32, let reply = call(key, command: 5, size: size) else { return nil }
        return Array(reply[48..<48 + Int(size)])
    }

    public func float(_ name: String) -> Double? {
        guard let b = bytes(name), b.count == 4 else { return nil }
        return Double(Float(bitPattern: Self.get(b, 0)))
    }

    /// Whether the SMC took the write; the value itself is to be read back.
    public func write(_ name: String, _ value: [UInt8]) -> Bool {
        let key = Self.code(name)
        guard let info = call(key, command: 9), Int(Self.get(info, 28)) == value.count else { return false }
        return call(key, command: 6, size: UInt32(value.count), data: value) != nil
    }

    public func write(_ name: String, float value: Double) -> Bool {
        var b = [UInt8](repeating: 0, count: 4)
        Self.put(&b, 0, Float(value).bitPattern)
        return write(name, b)
    }

    /// TCMz is the hottest point of the CPU and stays valid while cores are powered down.
    /// Chips without it fall back to the per-core sensors.
    private func findKeys() -> [(key: UInt32, size: UInt32)] {
        let hottest = Self.code("TCMz")
        if let size = floatSize(hottest), let t = read(hottest, size: size), t > 10, t < 130 {
            return [(hottest, size)]
        }
        // The count is the one big-endian integer read here; floats are little-endian.
        guard let b = bytes("#KEY"), b.count == 4 else { return [] }
        let count = b.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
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

    private func call(_ key: UInt32, command: UInt8, size: UInt32 = 0, index: UInt32 = 0, data: [UInt8] = []) -> [UInt8]? {
        guard let output = send(Self.request(key, command: command, size: size, index: index, data: data)),
              output[40] == 0 else { return nil }
        return output
    }

    private static func request(
        _ key: UInt32, command: UInt8, size: UInt32 = 0, index: UInt32 = 0, data: [UInt8] = []
    ) -> [UInt8] {
        var input = [UInt8](repeating: 0, count: structSize)
        put(&input, 0, key)
        put(&input, 28, size)
        put(&input, 44, index)
        input[42] = command
        input.replaceSubrange(48..<48 + data.count, with: data)
        return input
    }

    private static func code(_ name: String) -> UInt32 { name.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private static func get(_ b: [UInt8], _ at: Int) -> UInt32 {
        (0..<4).reduce(0) { $0 | UInt32(b[at + $1]) << UInt32(8 * $1) }
    }

    private static func put(_ b: inout [UInt8], _ at: Int, _ v: UInt32) {
        for i in 0..<4 { b[at + i] = UInt8(truncatingIfNeeded: v >> UInt32(8 * i)) }
    }
}
