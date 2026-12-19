import Foundation

/// The lines a screen task writes in `timing.log`: per action, where the time went between looking at the
/// screen, the model writing the line, running it and the app reacting. Action ids and durations only, never
/// the user's text or what is on screen.
public enum AgentTiming {
    /// One action: `observe` is the look at the screen of its turn, `inference` the time from asking the model
    /// to this line being complete, `dispatch` the time to run it.
    public static func step(
        _ position: (turn: Int, step: Int), action: String, observe: Duration, inference: Duration,
        dispatch: Duration
    ) -> String {
        "agent turn \(position.turn) step \(position.step) \(action) · observe \(seconds(observe))"
            + " · inference \(seconds(inference)) · dispatch \(seconds(dispatch))"
    }

    /// One turn: how long the model took to write its first line and all of them.
    public static func turn(
        _ turn: Int, observe: Duration, firstLine: Duration?, lines: Int, inference: Duration
    ) -> String {
        "agent turn \(turn) · observe \(seconds(observe)) · first line "
            + (firstLine.map(seconds) ?? "-") + " · \(lines) lines in \(seconds(inference))"
    }

    /// The app's response after a turn: the wait until the screen was still (or the fixed pause).
    public static func response(turn: Int, after action: String?, settle: Duration) -> String {
        "agent turn \(turn) · app response \(seconds(settle))" + (action.map { " after \($0)" } ?? "")
    }

    public static func seconds(_ duration: Duration) -> String {
        let value = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        return String(format: "%.3f", value)
    }

    /// p50 and p95 of the `name` durations in timing.log lines (for reading a log back).
    public static func durations(_ name: String, in lines: [String]) -> [Double] {
        lines.compactMap { line in
            guard line.contains("agent turn"), let range = line.range(of: " \(name) ") else { return nil }
            return line[range.upperBound...].split(separator: " ").first.flatMap { Double($0) }
        }
    }
}
