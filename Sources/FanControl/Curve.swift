/// Share of the fans' range by temperature. Below the first point the fans are macOS's.
public struct Curve: Equatable, Sendable {
    public enum Shape: String, CaseIterable, Sendable, Codable {
        /// Straight lines from point to point.
        case line
        /// Each point's share up to the next.
        case steps
    }

    public struct Point: Equatable, Sendable, Codable {
        public var temperature, percent: Int
        public init(_ temperature: Int, _ percent: Int) {
            self.temperature = temperature
            self.percent = percent
        }
    }

    public static let temperatures = 40...95
    public static let counts = 2...8

    public let shape: Shape
    public let points: [Point]

    /// Nil unless it rises all along and ends at full speed below what is too hot: any program of the
    /// user's can ask for a curve, and none may keep the fans slow when it is hot.
    public init?(_ shape: Shape, _ points: [Point]) {
        guard Self.counts.contains(points.count), points.last?.percent == 100,
              points.allSatisfy({ Self.temperatures.contains($0.temperature) && (0...100).contains($0.percent) }),
              zip(points, points.dropFirst()).allSatisfy({ $0.temperature < $1.temperature && $0.percent <= $1.percent })
        else { return nil }
        self.shape = shape
        self.points = points
    }

    public var start: Double { Double(points[0].temperature) }

    public func percent(at temperature: Double) -> Double {
        guard let i = points.lastIndex(where: { Double($0.temperature) <= temperature }) else { return 0 }
        let from = points[i]
        guard shape == .line, i + 1 < points.count else { return Double(from.percent) }
        let to = points[i + 1]
        let share = (temperature - Double(from.temperature)) / Double(to.temperature - from.temperature)
        return Double(from.percent) + Double(to.percent - from.percent) * share
    }

    /// "line 65:0,90:100"
    public var text: String {
        shape.rawValue + " " + points.map { "\($0.temperature):\($0.percent)" }.joined(separator: ",")
    }

    public init?(shape: some StringProtocol, points: some StringProtocol) {
        guard let shape = Shape(rawValue: String(shape)) else { return nil }
        var all: [Point] = []
        for pair in points.split(separator: ",", omittingEmptySubsequences: false) {
            let n = pair.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
            guard n.count == 2, let t = n[0], let p = n[1] else { return nil }
            all.append(Point(t, p))
        }
        self.init(shape, all)
    }
}

/// What a curve asks for over time: hot spots jump about and the fans should not.
struct Follower {
    static let rise = 5.0
    static let fall = 20.0
    /// Degrees it has to cool before the fans slow down, and how fast they do, in percent a second.
    static let slack = 4.0
    static let slowing = 2.0

    private(set) var smooth: Double?
    private(set) var percent = 0.0
    private var last = 0.0

    /// What the fans do already: from there they slow down, rather than drop.
    mutating func start(from now: Double) { percent = max(percent, min(now, 100)) }

    mutating func feed(_ temperature: Double, _ curve: Curve, at now: Double) {
        let dt = min(max(now - last, 0), 5)
        last = now
        guard let old = smooth else {
            smooth = temperature
            percent = max(percent, curve.percent(at: temperature))
            return
        }
        let t = old + (temperature - old) * min(1, dt / (temperature > old ? Self.rise : Self.fall))
        smooth = t
        let up = curve.percent(at: t), down = curve.percent(at: t + Self.slack)
        percent = max(up, min(percent, max(down, percent - Self.slowing * dt)))
    }
}
