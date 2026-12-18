import Foundation

/// One line written by the streaming agent: a step to run, or text that is not a command.
public enum AgentLine: Sendable, Equatable {
    case step(AgentStep)
    case invalid(String)
}

/// The streaming agent's grammar, one command per line, so each line can run as soon as it is complete:
///
///     press #12              press "Save"          fill #4 "pizza"        type "ciao"
///     click 340 210 [right]  scroll down [5]       open app Safari        open url apple.com
///     key cmd+t              read                  point #12 "Qui"        point 340 210 "Qui"
///     done "Fatto."
///
/// `#N` is an element of the Accessibility listing; `click` and `point X Y` are screenshot pixels.
public enum AgentGrammar {
    /// The model's reply text for "nothing here": blank lines, code fences, comments.
    static func isFiller(_ line: String) -> Bool {
        line.isEmpty || line.hasPrefix("```") || line.hasPrefix("//")
    }

    /// Each verb reads the words after it; nil when they do not fit.
    private static let verbs: [String: @Sendable ([String]) -> AgentStep?] = [
        "press": { rest in
            rest.count == 1 ? target(rest[0]).map { .act(ActionRequest("ui.press", ["target": $0])) } : nil
        },
        "fill": fill,
        "type": { rest in rest.count == 1 ? .act(ActionRequest("text.type", ["text": rest[0]])) : nil },
        "click": click,
        "scroll": scroll,
        "open": open,
        "key": { rest in
            rest.count == 1 && KeyChord(rest[0]) != nil
                ? .act(ActionRequest("key.press", ["keys": rest[0].lowercased()])) : nil
        },
        "read": { rest in rest.isEmpty ? .act(ActionRequest("ui.read")) : nil },
        "point": point,
        "done": { rest in rest.count <= 1 ? .done(rest.first.flatMap { $0.isEmpty ? nil : $0 }) : nil },
    ]

    /// nil for filler; `.invalid` for text that is not a command.
    public static func parse(_ raw: String) -> AgentLine? {
        let line = stripListMarker(raw.trimmingCharacters(in: .whitespaces))
        guard !isFiller(line) else { return nil }
        guard let words = tokens(line), let verb = words.first?.lowercased(), let read = verbs[verb],
              let step = read(Array(words.dropFirst()))
        else { return .invalid(line) }
        return .step(step)
    }

    /// The line for a step, for the history the model reads back.
    public static func line(for step: AgentStep) -> String {
        switch step {
        case .done(let summary): summary.map { "done \(quoted($0))" } ?? "done"
        case .point(let pointer): "point \(pointer.target) " + quoted(pointer.label)
        case .act(let request): line(for: request)
        }
    }

    private static let writers: [String: @Sendable (ActionArguments) -> String] = [
        "ui.press": { "press \(target(in: $0))" },
        "ui.fill": { "fill \(target(in: $0)) \(quoted($0["text"] ?? ""))" },
        "text.type": { "type \(quoted($0["text"] ?? ""))" },
        "mouse.click": { "click \($0["x"] ?? "") \($0["y"] ?? "")" + ($0["button"] == "right" ? " right" : "") },
        "scroll": { arguments in
            (["scroll", arguments["direction"] ?? "down"] + [arguments["amount"]].compactMap(\.self))
                .joined(separator: " ")
        },
        "app.open": { "open app \(quoted($0["name"] ?? ""))" },
        "url.open": { "open url \($0["url"] ?? "")" },
        "key.press": { "key \($0["keys"] ?? "")" },
        "ui.read": { _ in "read" },
    ]

    public static func line(for request: ActionRequest) -> String {
        writers[request.actionID]?(request.arguments) ?? CommandEngine.describe(request)
    }

    private static func target(in arguments: ActionArguments) -> String {
        arguments["target"].map { $0.hasPrefix("#") ? $0 : quoted($0) } ?? ""
    }

    static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// "- press #3", "1. press #3", "2) press #3" → "press #3".
    private static func stripListMarker(_ line: String) -> String {
        if line.hasPrefix("- ") || line.hasPrefix("* ") { return String(line.dropFirst(2)) }
        guard let match = line.prefixMatch(of: #/\d{1,2}[.)] /#) else { return line }
        return String(line[match.range.upperBound...])
    }

    /// Words split on spaces; double quotes (straight or curly) keep spaces, `\"` and `\\` escape. nil when a
    /// quote is not closed.
    static func tokens(_ line: String) -> [String]? {
        var words: [String] = []
        var current = ""
        var inQuote = false
        var hasWord = false
        var escaping = false
        for character in line {
            if escaping {
                current.append(character)
                escaping = false
            } else if inQuote, character == "\\" {
                escaping = true
            } else if character == "\"" || character == "“" || character == "”" {
                inQuote.toggle()
                hasWord = true
            } else if character == " ", !inQuote {
                if hasWord { words.append(current) }
                current = ""
                hasWord = false
            } else {
                current.append(character)
                hasWord = true
            }
        }
        guard !inQuote else { return nil }
        if hasWord { words.append(current) }
        return words
    }

    /// "#12" stays a number; any other text is an element label.
    private static func target(_ word: String) -> String? {
        if word.hasPrefix("#") { return Int(word.dropFirst()).map { "#\($0)" } }
        return word.isEmpty ? nil : word
    }

    private static func fill(_ rest: [String]) -> AgentStep? {
        guard rest.count == 2, let target = target(rest[0]) else { return nil }
        return .act(ActionRequest("ui.fill", ["target": target, "text": rest[1]]))
    }

    private static func click(_ rest: [String]) -> AgentStep? {
        guard (2...3).contains(rest.count), let x = Int(rest[0]), let y = Int(rest[1]) else { return nil }
        var arguments = ["x": String(x), "y": String(y)]
        if rest.count == 3 {
            guard ["left", "right"].contains(rest[2].lowercased()) else { return nil }
            arguments["button"] = rest[2].lowercased()
        }
        return .act(ActionRequest("mouse.click", arguments))
    }

    private static func scroll(_ rest: [String]) -> AgentStep? {
        guard (1...2).contains(rest.count), ["up", "down", "left", "right"].contains(rest[0].lowercased())
        else { return nil }
        var arguments = ["direction": rest[0].lowercased()]
        if rest.count == 2 {
            guard let amount = Int(rest[1]), amount > 0 else { return nil }
            arguments["amount"] = String(amount)
        }
        return .act(ActionRequest("scroll", arguments))
    }

    private static func open(_ rest: [String]) -> AgentStep? {
        guard rest.count >= 2 else { return nil }
        let value = rest.dropFirst().joined(separator: " ")
        switch rest[0].lowercased() {
        case "app": return .act(ActionRequest("app.open", ["name": value]))
        case "url": return rest.count == 2 ? .act(ActionRequest("url.open", ["url": value])) : nil
        default: return nil
        }
    }
}

extension AgentGrammar {
    fileprivate static func point(_ rest: [String]) -> AgentStep? {
        if let first = rest.first, first.hasPrefix("#") {
            guard let number = Int(first.dropFirst()), rest.count <= 2 else { return nil }
            return .point(AgentPointer(target: "#\(number)", label: rest.count == 2 ? rest[1] : ""))
        }
        guard (2...3).contains(rest.count), let x = Int(rest[0]), let y = Int(rest[1]) else { return nil }
        return .point(AgentPointer(target: "\(x) \(y)", label: rest.count == 3 ? rest[2] : ""))
    }
}

/// What Guide mode shows: an element ("#12") or a point in screenshot pixels ("340 210"), with a short label.
public struct AgentPointer: Sendable, Equatable {
    public let target: String
    public let label: String

    public init(target: String, label: String) {
        self.target = target
        self.label = label
    }

    /// Screenshot pixels for "340 210".
    public var pixel: (x: Int, y: Int)? {
        let parts = target.split(separator: " ").compactMap { Int($0) }
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }
}

/// Splits streamed text into lines and parses each one as soon as its newline arrives.
public struct AgentLineParser: Sendable {
    private var buffer = ""

    public init() {}

    /// The lines completed by this piece of text.
    public mutating func feed(_ text: String) -> [AgentLine] {
        buffer += text
        var lines: [AgentLine] = []
        while let newline = buffer.firstIndex(where: \.isNewline) {
            let line = String(buffer[..<newline])
            buffer = String(buffer[buffer.index(after: newline)...])
            if let parsed = AgentGrammar.parse(line) { lines.append(parsed) }
        }
        return lines
    }

    /// The last line, which has no newline after it.
    public mutating func finish() -> [AgentLine] {
        defer { buffer = "" }
        return AgentGrammar.parse(buffer).map { [$0] } ?? []
    }
}
