import FanControl
import Foundation

/// A curve with a name. What is edited, so every change here keeps it one the helper takes.
struct Preset: Equatable, Codable {
    var name: String
    private(set) var shape: Curve.Shape
    private(set) var points: [Curve.Point]

    init(_ name: String, _ curve: Curve) {
        self.name = name
        shape = curve.shape
        points = curve.points
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let curve = try Curve(c.decode(Curve.Shape.self, forKey: .shape), c.decode([Curve.Point].self, forKey: .points)) else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "not a curve"))
        }
        self.init(try c.decode(String.self, forKey: .name), curve)
    }

    var curve: Curve { Curve(shape, points)! }

    mutating func setShape(_ new: Curve.Shape) { shape = new }

    /// Only as far as the neighbours allow. The last point stays at full speed.
    mutating func move(_ i: Int, to t: Int, _ p: Int) {
        guard points.indices.contains(i) else { return }
        let last = i == points.count - 1
        let low = i == 0 ? Curve.temperatures.lowerBound : points[i - 1].temperature + 1
        let high = last ? Curve.temperatures.upperBound : points[i + 1].temperature - 1
        let slow = i == 0 ? 0 : points[i - 1].percent
        points[i].temperature = min(max(t, low), high)
        points[i].percent = last ? 100 : min(max(p, slow), points[i + 1].percent)
    }

    /// The new point's place, or nil where there is no room for one.
    mutating func add(_ t: Int, _ p: Int) -> Int? {
        guard points.count < Curve.counts.upperBound, Curve.temperatures.contains(t), t < points[points.count - 1].temperature,
              !points.contains(where: { $0.temperature == t }) else { return nil }
        let i = points.firstIndex { $0.temperature > t }!
        points.insert(Curve.Point(t, points[i].percent), at: i)
        move(i, to: t, p)
        return i
    }

    /// Not the last one, which is the one at full speed.
    mutating func remove(_ i: Int) -> Bool {
        guard points.count > Curve.counts.lowerBound, i >= 0, i < points.count - 1 else { return false }
        points.remove(at: i)
        return true
    }

    static let defaults = [
        Preset("Gentle", Curve(.line, [.init(65, 0), .init(80, 20), .init(90, 100)])!),
        Preset("Linear", Curve(.line, [.init(65, 0), .init(90, 100)])!),
        Preset("Steps", Curve(.steps, [.init(80, 70), .init(90, 100)])!),
    ]
}

/// The presets, kept across launches. Names tell them apart.
@MainActor
final class Presets {
    private static let key = "fanCurves"
    private let defaults: UserDefaults
    private(set) var all: [Preset]

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        let saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Preset].self, from: $0) }
        all = saved.flatMap { $0.isEmpty ? nil : $0 } ?? Preset.defaults
    }

    subscript(name: String) -> Preset? { all.first { $0.name == name } }

    func replace(_ name: String, _ preset: Preset) {
        guard let i = all.firstIndex(where: { $0.name == name }) else { return }
        all[i] = preset
        save()
    }

    /// The copy's name.
    func duplicate(_ name: String) -> String? {
        guard let i = all.firstIndex(where: { $0.name == name }) else { return nil }
        var copy = all[i]
        copy.name = free(name)
        all.insert(copy, at: i + 1)
        save()
        return copy.name
    }

    func rename(_ old: String, _ new: String) -> Bool {
        let new = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty, new.count <= 40, self[new] == nil, let i = all.firstIndex(where: { $0.name == old }) else { return false }
        all[i].name = new
        save()
        return true
    }

    func remove(_ name: String) -> Bool {
        guard all.count > 1, let i = all.firstIndex(where: { $0.name == name }) else { return false }
        all.remove(at: i)
        save()
        return true
    }

    /// The original presets that are gone or were changed, as they were. Others are left alone.
    func restore() {
        for preset in Preset.defaults {
            if self[preset.name] != nil { replace(preset.name, preset) } else { all.append(preset) }
        }
        save()
    }

    private func free(_ name: String) -> String {
        var n = 2
        while self["\(name) \(n)"] != nil { n += 1 }
        return "\(name) \(n)"
    }

    private func save() { defaults.set(try? JSONEncoder().encode(all), forKey: Self.key) }
}
