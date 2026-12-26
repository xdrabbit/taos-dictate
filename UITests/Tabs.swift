import XCTest

/// The app's tabs by number: a bar at the bottom on iPhone, at the top on iPad.
extension XCUIApplication {
    private static let tabNames = [["Speak", "Dictar"], ["Live", "En vivo"], ["Notebooks", "Cuadernos"],
                                   ["Decoder", "Descifrar"], ["Settings", "Ajustes"]]

    /// Found by label, and of the matches the one nearest the top or bottom edge.
    func tab(_ i: Int) -> XCUIElement {
        let match = NSPredicate(format: "label IN %@", Self.tabNames[i])
        _ = buttons.matching(match).firstMatch.waitForExistence(timeout: 10)
        let h = frame.height
        return buttons.matching(match).allElementsBoundByIndex.filter { $0.exists && $0.isHittable }
            .min { min($0.frame.minY, h - $0.frame.maxY) < min($1.frame.minY, h - $1.frame.maxY) }
            ?? buttons.matching(match).firstMatch
    }
}
