import Foundation
@testable import FanControl
@testable import SMCKit

/// The SMC's side of the request struct: keys with a type and a value, and what may go wrong.
final class FakeSMC: @unchecked Sendable {
    var keys: [(name: String, type: String, value: [UInt8])] = []
    var unreadable: Set<String> = []
    /// Writes it says it took, and did not.
    var ignored: Set<String> = []
    /// Answers writes of a key instead of storing: the status to give.
    var refuse: (String, [UInt8]) -> UInt8 = { _, _ in 0 }
    var gone = false
    var writes: [String] = []

    static func float(_ v: Float) -> [UInt8] { withUnsafeBytes(of: v.bitPattern.littleEndian, Array.init) }

    func set(_ name: String, _ type: String, _ value: [UInt8]) {
        keys.removeAll { $0.name == name }
        keys.append((name, type, value))
    }
    func value(_ name: String) -> [UInt8]? { keys.first { $0.name == name }?.value }

    func smc() -> SMC { SMC { self.answer($0) } }

    private func answer(_ input: [UInt8]) -> [UInt8]? {
        if gone { return nil }
        var output = [UInt8](repeating: 0, count: SMC.structSize)
        func word(_ at: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(input[at + $1]) << UInt32(8 * $1) } }
        func put(_ at: Int, _ v: UInt32) { for i in 0..<4 { output[at + i] = UInt8(truncatingIfNeeded: v >> UInt32(8 * i)) } }
        func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
        if input[42] == 8 {
            guard Int(word(44)) < keys.count else { output[40] = 0x84; return output }
            put(0, code(keys[Int(word(44))].name))
            return output
        }
        let found = word(0) == code("#KEY")
            ? ("#KEY", "ui32", withUnsafeBytes(of: UInt32(keys.count).bigEndian, Array.init))
            : keys.first { code($0.name) == word(0) }
        guard let (name, type, value) = found else { output[40] = 0x84; return output }
        switch input[42] {
        case 9:
            put(28, UInt32(value.count))
            put(32, code(type))
        case 5:
            if unreadable.contains(name) { output[40] = 0x82; return output }
            output.replaceSubrange(48..<48 + value.count, with: value)
        case 6:
            let data = Array(input[48..<48 + value.count])
            writes.append(name)
            output[40] = refuse(name, data)
            if output[40] == 0, !ignored.contains(name) { set(name, type, data) }
        default: output[40] = 0x83
        }
        return output
    }

    /// A machine with two fans that macOS holds, with `Ftst` or without.
    static func machine(ftst: Bool = true, mode: String = "Md") -> FakeSMC {
        let smc = FakeSMC()
        smc.set("TCMz", "flt ", float(50))
        smc.set("FNum", "ui8 ", [2])
        for fan in 0..<2 {
            smc.set("F\(fan)\(mode)", "ui8 ", [3])
            smc.set("F\(fan)Mn", "flt ", float(2000))
            smc.set("F\(fan)Mx", "flt ", float(8000))
            smc.set("F\(fan)Tg", "flt ", float(0))
            smc.set("F\(fan)Ac", "flt ", float(0))
        }
        if ftst {
            smc.set("Ftst", "ui8 ", [0])
            smc.refuse = { [unowned smc] name, data in
                name.hasSuffix(mode) && data == [1] && smc.value("Ftst") != [1] ? 0x82 : 0
            }
        }
        return smc
    }
}

final class MemoryMarker: Marker {
    var isSet = false
    func set() -> Bool { isSet = true; return true }
    func clear() { isSet = false }
}
