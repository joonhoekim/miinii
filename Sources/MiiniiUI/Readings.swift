import Foundation

enum Item: String, CaseIterable {
    case cpu, temperature, memory, disk, network

    var title: String {
        switch self {
        case .cpu: "CPU"
        case .temperature: "CPU temperature"
        case .memory: "Memory"
        case .disk: "SSD"
        case .network: "Network"
        }
    }
}

enum Mark { case cpu, temperature, memory, disk, up, down, awake }

/// One value. Equal cells draw the same, so nothing is redrawn.
struct Cell: Equatable {
    var mark: Mark
    var text: String
    /// What reserves room, so the frame does not change width as the value does.
    var widest: String
    /// How full a meter beside it is, 0 to 1; nil for what has no most.
    var level: Double?
}

/// How the cells are laid out.
enum Style: String, CaseIterable {
    /// All in one row, an icon before each.
    case row
    /// Two to a column, a small icon before each.
    case grid
    /// Two to a column, a thin meter before each in place of the icon.
    case meters
    /// Each under its name.
    case captions

    var title: String {
        switch self {
        case .row: "One Row"
        case .grid: "Two Rows, Icons"
        case .meters: "Two Rows, Meters"
        case .captions: "Two Rows, Captions"
        }
    }
}

/// Bits a second in at most four characters and an upper-case unit: "340K", "9.5M".
func shortRate(_ bytesPerSecond: Double) -> String {
    var value = max(0, bytesPerSecond) * 8 / 1000
    var unit = 0
    while value >= 999.5 && unit < 2 {
        value /= 1000
        unit += 1
    }
    let digits = unit > 0 && value < 9.95 ? 1 : 0
    return String(format: "%.\(digits)f", value) + ["K", "M", "G"][unit]
}

/// The same with its unit spelled out, for the menu.
func longRate(_ bytesPerSecond: Double) -> String {
    let short = shortRate(bytesPerSecond)
    return "\(short.dropLast()) \(short.suffix(1))bps"
}

func cells(_ s: Sample, showing items: Set<Item>) -> [Cell] {
    func percent(_ mark: Mark, _ v: Double?) -> Cell {
        // In twentieths: what a meter a few points high can show.
        Cell(mark: mark, text: v.map { String(format: "%.0f%%", $0) } ?? "–", widest: "99%",
             level: v.map { ($0 / 5).rounded() / 20 } ?? 0)
    }
    var out: [Cell] = []
    if items.contains(.cpu) { out.append(percent(.cpu, s.cpu)) }
    if items.contains(.temperature), let t = s.temperature {
        out.append(Cell(mark: .temperature, text: String(format: "%.0f°", t), widest: "99°",
                        level: min(1, max(0, (t / 5).rounded() / 20))))
    }
    if items.contains(.memory) { out.append(percent(.memory, s.memory)) }
    if items.contains(.disk) { out.append(percent(.disk, s.disk)) }
    if items.contains(.network) {
        for (mark, rate) in [(Mark.up, s.up), (.down, s.down)] {
            out.append(Cell(mark: mark, text: rate.map(shortRate) ?? "–", widest: "999M"))
        }
    }
    return out
}

/// The cells by column: in two rows they pair up in order, the rates always with each other.
func columns(_ cells: [Cell], _ style: Style) -> [[Cell]] {
    let rates = cells.filter { $0.mark == .up || $0.mark == .down }
    let values = cells.filter { $0.mark != .up && $0.mark != .down }
    var out: [[Cell]] = []
    switch style {
    case .captions: out = values.map { [$0] }
    case .row:
        for cell in values {
            if cell.mark == .temperature, out.last?.last?.mark == .cpu { out[out.count - 1].append(cell) }
            else { out.append([cell]) }
        }
    case .grid, .meters:
        for i in stride(from: 0, to: values.count, by: 2) { out.append(Array(values[i..<min(i + 2, values.count)])) }
    }
    return rates.isEmpty ? out : out + [rates]
}
