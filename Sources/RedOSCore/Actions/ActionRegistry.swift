public struct ActionRegistry: Sendable {
    private let actions: [String: any Action]

    public init(_ actions: [any Action]) {
        self.actions = Dictionary(actions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public var all: [any Action] {
        actions.values.sorted { $0.id < $1.id }
    }

    /// The actions requests are routed and planned to: all but the agent's own.
    public var routable: [any Action] {
        all.filter { !($0 is any AgentOnlyAction) }
    }

    public func action(for id: String) -> (any Action)? {
        actions[id]
    }

    /// Strict validation: requests may come from a model, so unknown or malformed arguments are rejected.
    public func validate(_ request: ActionRequest) throws(ActionError) -> any Action {
        guard let action = actions[request.actionID] else { throw .unknownAction(request.actionID) }

        let known = Set(action.parameters.map(\.name))
        if let unknown = request.arguments.keys.sorted().first(where: { !known.contains($0) }) {
            throw .invalidArgument(unknown, request.arguments[unknown] ?? "")
        }

        for parameter in action.parameters {
            guard let value = request.arguments[parameter.name], !value.isEmpty else {
                if parameter.isRequired { throw .missingArgument(parameter.name) }
                continue
            }
            guard Self.accepts(value, for: parameter.kind) else { throw .invalidArgument(parameter.name, value) }
        }
        return action
    }

    private static func accepts(_ value: String, for kind: ActionParameter.Kind) -> Bool {
        switch kind {
        case .string: true
        case .integer: Int(value) != nil
        case .oneOf(let options): options.contains(value)
        case .webAddress: WebAddress.url(from: value) != nil
        }
    }
}
