import Foundation

/// How RedOS gets to an answer.
public enum WorkStyle: String, CaseIterable, Sendable {
    /// Answers from the assistant's knowledge, researches the web in the background, and says when a task inside
    /// an app is beyond its actions. Fastest.
    case answer
    /// Works on the Mac like a person would: searches in the browser on screen, reads the pages, and does tasks
    /// inside apps (Slack, Mail, a website) with the screen agent. Only greetings are answered directly.
    case useTheMac

    /// The screen agent's task for a question found on the web in the browser: `input` as the user said it,
    /// `query` the search the assistant suggested (empty: the agent writes its own).
    public static func browserTask(_ input: String, query: String) -> String {
        let search = query.isEmpty ? "" : " (search: \"\(query)\")"
        return """
            \(input)
            Find it on the web in the browser\(search): open the useful results, read them, then write done with \
            the answer and the site it came from.
            """
    }
}
