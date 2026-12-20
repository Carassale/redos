import Foundation

/// The words a speech model should know how to spell: the user's own terms first, then the apps on this Mac.
public enum SpeechVocabulary {
    /// At most this many terms: a long list slows Whisper down and stops helping.
    public static let limit = 60

    public static func terms(custom: String, apps: [String] = installedApps()) -> [String] {
        let own = custom.split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var seen = Set<String>()
        return (own + apps).filter { term in
            !term.isEmpty && seen.insert(term.lowercased()).inserted
        }.prefix(limit).map(\.self)
    }

    /// Names of the apps in /Applications and the system's, without ".app".
    public static func installedApps() -> [String] {
        let folders = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
        return folders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
                .filter { $0.hasSuffix(".app") }
                .map { String($0.dropLast(4)) }
        }.sorted()
    }
}
