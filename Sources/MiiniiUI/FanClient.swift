import FanControl
import Foundation
import SMCKit

extension Level {
    var title: String {
        switch self {
        case .raised: "Raised"
        case .strong: "Strong"
        case .full: "Full"
        }
    }
}

extension HeatPolicy {
    var title: String {
        switch self {
        case .boost: "When Hot: Full Speed"
        case .release: "When Hot: Give Back to macOS"
        }
    }
}

/// Asks the helper for a fan level and keeps asking while it is wanted. Not kept across launches.
@MainActor
final class FanClient {
    private(set) var level: Level?
    private(set) var available = false
    private let fans: SMCFans?
    private let defaults: UserDefaults
    private let ask: (String) -> [String]?
    private var timer: Timer?
    private var note: String?

    init(fans: SMCFans? = SMC().map(SMCFans.init), defaults: UserDefaults = .standard,
         ask: @escaping (String) -> [String]? = { Wire.ask($0) }) {
        self.fans = fans
        self.defaults = defaults
        self.ask = ask
    }

    /// Kept across launches, unlike the level.
    var policy: HeatPolicy {
        get { defaults.string(forKey: "fanHeat").flatMap(HeatPolicy.init) ?? .boost }
        set {
            defaults.set(newValue.rawValue, forKey: "fanHeat")
            if let level { take(request(level)) }
        }
    }

    private func request(_ level: Level) -> [String]? { ask("set \(level.rawValue) \(policy.rawValue)") }

    func speeds() -> String? {
        guard let fans, fans.fans > 0 else { return nil }
        let all = (0..<fans.fans).compactMap(fans.actual)
        guard let fastest = all.max() else { return nil }
        return fastest < 1 ? "off" : String(format: "%.0f rpm", fastest)
    }

    /// What to say above the choices, if anything.
    func refresh() -> String? {
        let reply = ask("status")
        available = reply != nil
        guard let reply else { return nil }
        if level != nil { take(reply) }
        if reply.first == "taking" { return "Taking over the fans…" }
        if reply.last == "boosted" { return "Hot: full speed" }
        return note
    }

    func choose(_ new: Level?) {
        guard new != nil || level != nil else { return }
        note = nil
        level = new
        timer?.invalidate()
        timer = nil
        guard let new else { _ = ask("auto"); return }
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.renew() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        take(request(new))
    }

    func renew() { take(ask("renew")) }

    private func take(_ reply: [String]?) {
        guard let level else { return }
        guard let reply else { return drop("The fan helper does not answer") }
        if reply.first == "invalid" { return drop("The fan helper is another version") }
        guard reply.first == "auto" else { return }
        switch reply.dropFirst().first.flatMap(Reason.init) {
        // Woken up, or held up for longer than the lease: what was asked for still holds.
        case .sleep, .lease: _ = request(level)
        case .hot: drop("Given back to macOS: too hot")
        case .busy: drop("Another program controls the fans")
        case .failed, nil: drop("The fans could not be controlled")
        }
    }

    private func drop(_ why: String) {
        timer?.invalidate()
        timer = nil
        level = nil
        note = why
    }
}
