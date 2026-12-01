import SMCKit

public final class SMCFans: FanHardware {
    private let smc: SMC
    public let fans: Int
    public let hasSwitch: Bool
    private let modeSuffix: String

    public init(_ smc: SMC) {
        self.smc = smc
        fans = min(9, Int(smc.bytes("FNum")?.first ?? 0))
        // Newer chips spell it in lower case.
        modeSuffix = smc.bytes("F0md") != nil ? "md" : "Md"
        hasSwitch = smc.has("Ftst")
    }

    public func actual(_ fan: Int) -> Double? { smc.float("F\(fan)Ac") }
    public func mode(_ fan: Int) -> Int? { smc.bytes("F\(fan)\(modeSuffix)")?.first.map(Int.init) }
    public func setMode(_ fan: Int, _ mode: Int) -> Bool { smc.write("F\(fan)\(modeSuffix)", [UInt8(mode)]) }
    public func target(_ fan: Int) -> Double? { smc.float("F\(fan)Tg") }
    public func setTarget(_ fan: Int, _ rpm: Double) -> Bool {
        guard let range = range(fan) else { return false }
        return smc.write("F\(fan)Tg", float: min(max(rpm, range.lowerBound), range.upperBound))
    }

    public func range(_ fan: Int) -> ClosedRange<Double>? {
        guard let low = smc.float("F\(fan)Mn"), let high = smc.float("F\(fan)Mx"), low > 0, high > low else { return nil }
        return low...high
    }

    public var unlocked: Bool? { smc.bytes("Ftst")?.first.map { $0 != 0 } }
    public func setUnlocked(_ on: Bool) -> Bool { smc.write("Ftst", [on ? 1 : 0]) }
    public var temperature: Double? { smc.cpuTemperature() }
}
