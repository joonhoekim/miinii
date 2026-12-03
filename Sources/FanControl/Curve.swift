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

    /// Of the hottest point of the chip, which macOS lets run hot under load before it turns the fans up.
    public static let temperatures = 40...110
    public static let counts = 2...8

    public let shape: Shape
    public let points: [Point]

    /// Nil unless it rises all along. One that ends below full speed is given back to macOS once it is too hot:
    /// any program of the user's can ask for a curve.
    public init?(_ shape: Shape, _ points: [Point]) {
        guard Self.counts.contains(points.count),
              points.allSatisfy({ Self.temperatures.contains($0.temperature) && (0...100).contains($0.percent) }),
              zip(points, points.dropFirst()).allSatisfy({ $0.temperature < $1.temperature && $0.percent <= $1.percent })
        else { return nil }
        self.shape = shape
        self.points = points
    }

    public var start: Double { Double(points[0].temperature) }

    /// Whether it ends at full speed, so that nothing is gained by giving the fans back for heat.
    public var full: Bool { points[points.count - 1].percent == 100 }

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

/// A hot spot's reading jumps about from one second to the next: what counts is where it stays.
struct Smoothed {
    static let rise = 5.0
    static let fall = 20.0

    private(set) var value: Double?
    private var last: Double

    init(_ value: Double? = nil, at now: Double = 0) {
        self.value = value
        last = now
    }

    mutating func feed(_ temperature: Double, at now: Double) -> Double {
        let dt = min(max(now - last, 0), 5)
        last = now
        guard let old = value else {
            value = temperature
            return temperature
        }
        let t = old + (temperature - old) * min(1, dt / (temperature > old ? Self.rise : Self.fall))
        value = t
        return t
    }
}

/// What a curve asks for over time: the fans should not jump about with the hot spot.
struct Follower {
    /// Degrees it has to cool before the fans slow down, and how fast they do, in percent a second.
    static let slack = 4.0
    static let slowing = 2.0

    private var temperature = Smoothed()
    var smooth: Double? { temperature.value }
    private(set) var percent = 0.0
    private var last = 0.0

    /// What the fans do already: from there they slow down, rather than drop.
    mutating func start(from now: Double) { percent = max(percent, min(now, 100)) }

    mutating func feed(_ reading: Double, _ curve: Curve, at now: Double) {
        let dt = min(max(now - last, 0), 5)
        last = now
        let first = temperature.value == nil
        let t = temperature.feed(reading, at: now)
        guard !first else {
            percent = max(percent, curve.percent(at: t))
            return
        }
        let up = curve.percent(at: t), down = curve.percent(at: t + Self.slack)
        percent = max(up, min(percent, max(down, percent - Self.slowing * dt)))
    }
}
