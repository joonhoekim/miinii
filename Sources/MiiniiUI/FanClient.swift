import FanControl
import Foundation
import SMCKit

extension Level {
    var title: String {
        switch self {
        case .raised: "Raised"
        case .strong: "Strong"
        case .full: "Full"
        default: "Custom"
        }
    }
}

extension HeatPolicy {
    var title: String {
        switch self {
        case .boost: "When Hot: Full Speed"
        case .release: "When Hot: Give Back to macOS"
        case .keep: "When Hot: Keep the Speed"
        }
    }
}

/// Asks the helper for a fan level and keeps asking while it is wanted.
/// What was chosen last is kept across launches, until Automatic is chosen.
@MainActor
final class FanClient {
    private(set) var level: Level?
    /// The preset that is followed, by name. Not together with a level.
    private(set) var curve: String?
    let presets: Presets
    private(set) var available = false
    private let fans: SMCFans?
    private let defaults: UserDefaults
    private let ask: (String) -> [String]?
    private var timer: Timer?
    private var note: String?
    private static let retries = 40
    private var waiting: Timer?
    private var tries = 0

    init(fans: SMCFans? = SMC().map(SMCFans.init), defaults: UserDefaults = .standard,
         ask: @escaping (String) -> [String]? = { Wire.ask($0) }) {
        self.fans = fans
        self.defaults = defaults
        presets = Presets(defaults)
        self.ask = ask
    }

    var policy: HeatPolicy {
        get { defaults.string(forKey: "fanHeat").flatMap(HeatPolicy.init) ?? .boost }
        set {
            defaults.set(newValue.rawValue, forKey: "fanHeat")
            if let level { take(request(level)) }
        }
    }

    /// Whether the helper keeps the fans even when too hot, unless the policy is to give them back.
    var stays: Bool {
        get { defaults.bool(forKey: "fanStayWhenHot") }
        set {
            defaults.set(newValue, forKey: "fanStayWhenHot")
            if level != nil || curve != nil { take(request()) }
        }
    }

    private var stay: String { stays ? " stay" : "" }

    private func request(_ level: Level) -> [String]? { ask("set \(level.rawValue) \(policy.rawValue)\(stay)") }

    var temperature: Double? { fans?.temperature }

    private func request(_ preset: Preset) -> [String]? { ask("curve \(preset.curve.text)\(stay)") }

    /// What is wanted now, asked for anew.
    private func request() -> [String]? { level.map { request($0) } ?? curve.flatMap { presets[$0] }.flatMap { request($0) } }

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
        if level != nil || curve != nil { take(reply) }
        if reply.first == "taking" { return "Taking over the fans…" }
        if reply.last == "boosted" { return "Hot: full speed" }
        if curve != nil, reply.first == "watching" { return "Cool enough: left to macOS" }
        if curve != nil, reply.first == "holding", reply.count > 1 { return "Following the curve: \(reply[1])%" }
        return note
    }

    func choose(_ new: Level?) {
        saved = new.map { "fixed:\($0.rawValue)" }
        stopWaiting()
        guard new != nil || level != nil || curve != nil else { return }
        begin(level: new, curve: nil)
    }

    func follow(_ name: String) {
        guard presets[name] != nil else { return }
        saved = "curve:" + name
        stopWaiting()
        begin(level: nil, curve: name)
    }

    /// Edited while it may be in use.
    func curveChanged(_ name: String) {
        if curve == name, let preset = presets[name] { take(request(preset)) }
    }

    func curveRenamed(_ old: String, _ new: String) { if curve == old { curve = new }
        if pending?.name == old { pending?.name = new }
        if saved == "curve:" + old { saved = "curve:" + new }
    }

    private var saved: String? {
        get { defaults.string(forKey: "fanChoice") }
        set { defaults.set(newValue, forKey: "fanChoice") }
    }

    /// Gives the fans back and keeps the choice, for when the app quits or the helper is changed.
    func pause() {
        stopWaiting()
        if level != nil || curve != nil { begin(level: nil, curve: nil) }
    }

    /// Goes on with what was chosen last. The helper may start after the app, or still be giving back
    /// the fans of one that was killed.
    func resume() {
        stopWaiting()
        guard let saved, level == nil, curve == nil else { return }
        let parts = saved.split(separator: ":", maxSplits: 1).map(String.init)
        let level = parts.count == 2 && parts[0] == "fixed" ? Int(parts[1]).flatMap(Level.init) : nil
        let name = parts.count == 2 && parts[0] == "curve" && presets[parts[1]] != nil ? parts[1] : nil
        guard level != nil || name != nil else { self.saved = nil; return }
        tries = 0
        if !tryResume(level, name) {
            note = "Waiting for the fan helper"
            let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.retry() }
            }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            waiting = timer
            pending = (level, name)
        }
    }

    private var pending: (level: Level?, name: String?)?

    func retry() {
        guard let pending else { return }
        tries += 1
        if tryResume(pending.level, pending.name) { return stopWaiting(keepNote: true) }
        if tries >= Self.retries {
            stopWaiting()
            note = "The fan helper does not answer"
        }
    }

    private func tryResume(_ level: Level?, _ name: String?) -> Bool {
        guard let reply = ask("status"), reply.first != "releasing" else { return false }
        begin(level: level, curve: name)
        return true
    }

    private func stopWaiting(keepNote: Bool = false) {
        if pending != nil, !keepNote { note = nil }
        waiting?.invalidate()
        waiting = nil
        pending = nil
    }

    private func begin(level new: Level?, curve name: String?) {
        note = nil
        level = new
        curve = name
        timer?.invalidate()
        timer = nil
        guard new != nil || name != nil else { _ = ask("auto"); return }
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.renew() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        take(request())
    }

    func renew() { take(ask("renew")) }

    private func take(_ reply: [String]?) {
        guard level != nil || curve != nil else { return }
        guard let reply else { return drop("The fan helper does not answer") }
        if reply.first == "invalid" { return drop("The fan helper is another version") }
        guard reply.first == "auto" else { return }
        switch reply.dropFirst().first.flatMap(Reason.init) {
        // Woken up, or held up for longer than the lease: what was asked for still holds.
        case .sleep, .lease: _ = request()
        case .hot: drop("Given back to macOS: too hot")
        case .blind: drop("Given back to macOS: the temperature cannot be read")
        case .stalled: drop("Given back to macOS: the fans do not reach the speed set")
        case .busy: drop("Another program controls the fans")
        case .failed, nil: drop("The fans could not be controlled")
        }
    }

    private func drop(_ why: String) {
        timer?.invalidate()
        timer = nil
        level = nil
        curve = nil
        note = why
    }
}
