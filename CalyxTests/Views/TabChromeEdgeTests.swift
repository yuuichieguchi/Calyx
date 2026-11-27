import Testing
@testable import Calyx

@Suite("TabChromeModifier showsEdge Tests")
struct TabChromeEdgeTests {

    struct Case: Sendable, CustomTestStringConvertible {
        let isActive: Bool
        let reduceTransparency: Bool
        let drawsEdge: Bool
        let expected: Bool

        var testDescription: String {
            "isActive=\(isActive) reduceTransparency=\(reduceTransparency) drawsEdge=\(drawsEdge) -> \(expected)"
        }
    }

    static let allCombinations: [Case] = [
        Case(isActive: false, reduceTransparency: false, drawsEdge: false, expected: false),
        Case(isActive: false, reduceTransparency: false, drawsEdge: true, expected: false),
        Case(isActive: false, reduceTransparency: true, drawsEdge: false, expected: false),
        Case(isActive: false, reduceTransparency: true, drawsEdge: true, expected: false),
        Case(isActive: true, reduceTransparency: false, drawsEdge: false, expected: false),
        Case(isActive: true, reduceTransparency: false, drawsEdge: true, expected: true),
        Case(isActive: true, reduceTransparency: true, drawsEdge: false, expected: false),
        Case(isActive: true, reduceTransparency: true, drawsEdge: true, expected: false),
    ]

    @Test("showsEdge matches the truth table for every combination", arguments: allCombinations)
    func showsEdge_truthTable(_ c: Case) {
        #expect(
            TabChromeModifier.showsEdge(
                isActive: c.isActive,
                reduceTransparency: c.reduceTransparency,
                drawsEdge: c.drawsEdge
            ) == c.expected
        )
    }

    @Test("showsEdge is false for the sidebar host", arguments: [false, true], [false, true])
    func showsEdge_sidebarNeverDraws(isActive: Bool, reduceTransparency: Bool) {
        #expect(
            TabChromeModifier.showsEdge(
                isActive: isActive,
                reduceTransparency: reduceTransparency,
                drawsEdge: false
            ) == false
        )
    }

    @Test("showsEdge is false under Reduce Transparency", arguments: [false, true], [false, true])
    func showsEdge_reduceTransparencyNeverDraws(isActive: Bool, drawsEdge: Bool) {
        #expect(
            TabChromeModifier.showsEdge(
                isActive: isActive,
                reduceTransparency: true,
                drawsEdge: drawsEdge
            ) == false
        )
    }

    @Test("showsEdge is true for the active titlebar tab with transparency on")
    func showsEdge_activeTitlebarTab() {
        #expect(TabChromeModifier.showsEdge(isActive: true, reduceTransparency: false, drawsEdge: true))
    }
}
