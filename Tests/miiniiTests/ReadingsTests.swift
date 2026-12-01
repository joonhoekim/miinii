import Testing
@testable import MiiniiUI

@Test(arguments: [
    (0, "0K"), (125, "1K"), (42_500, "340K"), (124_900, "999K"), (124_990, "1.0M"),
    (1_187_500, "9.5M"), (1_250_000, "10M"), (125_000_000, "1.0G"),
])
func ratesAreBitsInFewCharacters(bytes: Double, text: String) {
    #expect(shortRate(bytes) == text)
}

@Test func countersWrapAndReset() {
    #expect(counterDelta(10, 25) == 15)
    #expect(counterDelta((1 << 32) - 10, 5) == 15)
    #expect(counterDelta(1000, 5) == 0)
    #expect(counterDelta(1 << 40, 5) == 0)
}

private let full = Sample(cpu: 7.4, temperature: 46.6, memoryUsed: 1, memoryTotal: 2, diskFree: 3, diskTotal: 4)

@Test func cellsFollowTheItemsShown() {
    #expect(cells(full, showing: [.cpu, .temperature]).map(\.text) == ["7%", "47°"])
    #expect(cells(full, showing: [.memory, .disk, .network]).map(\.text) == ["50%", "25%", "–", "–"])
}

@Test func aSensorThatCannotBeReadIsLeftOut() {
    #expect(cells(Sample(cpu: 5), showing: [.cpu, .temperature]).map(\.mark) == [.cpu])
}

@Test func columnsByStyle() {
    let all = cells(full, showing: Set(Item.allCases))
    func marks(_ c: [Cell], _ s: Style) -> [[Mark]] { columns(c, s).map { $0.map(\.mark) } }
    #expect(marks(all, .row) == [[.cpu, .temperature], [.memory], [.disk], [.up, .down]])
    #expect(marks(all, .grid) == [[.cpu, .temperature], [.memory, .disk], [.up, .down]])
    #expect(marks(all, .captions) == [[.cpu], [.temperature], [.memory], [.disk], [.up, .down]])
    let three = cells(full, showing: [.cpu, .memory, .disk, .network])
    #expect(marks(three, .meters) == [[.cpu, .memory], [.disk], [.up, .down]])
}

@Test func theFrameFitsTheBar() {
    #expect(Drawing.height(bar: 38, style: .grid) == 28)
    #expect(Drawing.height(bar: 32, style: .grid) == 24)
    #expect(Drawing.height(bar: 22, style: .grid) == 22)
    #expect(Drawing.height(bar: 38, style: .row) == 22)
}
