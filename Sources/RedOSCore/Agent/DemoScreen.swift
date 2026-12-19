import CoreGraphics
import Foundation

/// A pretend app window drawn by RedOS itself, for the agent demo: the agent reads it as it would read any app
/// (numbered elements, then text), plans in dry-run and points at its elements. No Accessibility or Screen
/// Recording is involved, and nothing runs.
public enum DemoScreen {
    public struct Element: Sendable, Equatable, Identifiable {
        public let index: Int
        public let role: String
        public let label: String
        /// Where it is drawn, in points from the top-left corner of the demo canvas.
        public let frame: CGRect

        public var id: Int { index }
    }

    public static let canvas = CGSize(width: 520, height: 300)
    public static let app = "Notes (demo)"

    public static let elements: [Element] = [
        Element(index: 1, role: "button", label: "New Note", frame: CGRect(x: 16, y: 14, width: 96, height: 26)),
        Element(index: 2, role: "button", label: "New Folder", frame: CGRect(x: 120, y: 14, width: 104, height: 26)),
        Element(index: 3, role: "button", label: "Share", frame: CGRect(x: 232, y: 14, width: 70, height: 26)),
        Element(index: 4, role: "field", label: "Search", frame: CGRect(x: 330, y: 14, width: 174, height: 26)),
        Element(index: 5, role: "row", label: "Shopping list", frame: CGRect(x: 16, y: 60, width: 170, height: 30)),
        Element(index: 6, role: "row", label: "Trip to Rome", frame: CGRect(x: 16, y: 94, width: 170, height: 30)),
        Element(index: 7, role: "row", label: "Meeting notes", frame: CGRect(x: 16, y: 128, width: 170, height: 30)),
        Element(index: 8, role: "button", label: "Delete", frame: CGRect(x: 16, y: 256, width: 80, height: 26)),
        Element(index: 9, role: "checkbox", label: "Pin note", frame: CGRect(x: 104, y: 256, width: 100, height: 26)),
    ]

    /// What the agent reads, in the same format as a real window.
    public static var text: String {
        let lines = elements.map { "[\($0.index)] \($0.role) \"\($0.label)\"" }
        return (["App: \(app), window \"All Notes\""] + lines + ["Text: Shopping list: milk, eggs, bread"])
            .joined(separator: "\n")
    }

    public static func element(_ target: String) -> Element? {
        guard target.hasPrefix("#"), let index = Int(target.dropFirst()) else { return nil }
        return elements.first { $0.index == index }
    }

    // MARK: - Matching (the Demo provider's "reasoning")

    /// The `[n] role "label"` lines of a screen listing.
    static func elements(in screen: String) -> [(index: Int, label: String)] {
        screen.split(separator: "\n").compactMap { line in
            guard let match = line.firstMatch(of: #/^\[(\d+)\] \w[\w ]* "([^"]*)"/#), let index = Int(match.1) else {
                return nil
            }
            return (index, String(match.2))
        }
    }

    /// The element sharing the most words with the task (Italian words count as their English labels);
    /// nil when none shares any.
    static func bestMatch(
        for task: String, in elements: [(index: Int, label: String)]
    ) -> (index: Int, label: String)? {
        let wanted = Set(words(task).map { synonyms[$0] ?? $0 })
        let scored = elements.map { element in (element, words(element.label).filter(wanted.contains).count) }
        // The first of equally good elements wins (the toolbar before the list).
        guard let top = scored.map(\.1).max(), top > 0 else { return nil }
        return scored.first { $0.1 == top }?.0
    }

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    private static let synonyms: [String: String] = [
        "nuova": "new", "nuovo": "new", "nota": "note", "cartella": "folder", "condividi": "share",
        "cerca": "search", "ricerca": "search", "spesa": "shopping", "lista": "list", "elenco": "list",
        "viaggio": "trip", "roma": "rome", "riunione": "meeting", "appunti": "notes", "elimina": "delete",
        "cancella": "delete", "fissa": "pin",
    ]
}

/// The demo window as a screen the agent can observe. `frames` turns a canvas frame into screen points (top-left
/// origin), so the companion cursor can point at the drawn element.
public struct DemoObserver: ScreenObserving {
    private let frames: @MainActor @Sendable (CGRect) -> CGRect?

    public init(frames: @escaping @MainActor @Sendable (CGRect) -> CGRect?) {
        self.frames = frames
    }

    @MainActor public func observe() throws -> String { DemoScreen.text }

    @MainActor public func frontmost() -> String? { DemoScreen.app }

    @MainActor public func settle() async {}

    @MainActor public func locate(_ target: String) -> CGRect? {
        DemoScreen.element(target).flatMap { frames($0.frame) }
    }
}
