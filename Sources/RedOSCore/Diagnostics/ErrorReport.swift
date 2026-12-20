import Foundation

/// One line for `timing.log` with everything an error carries: domain and code, its message, the URL that failed
/// and the errors underneath (Sparkle wraps the network error in its own). No user text is in these errors.
public enum ErrorReport {
    public static func describe(_ error: any Error, depth: Int = 3) -> String {
        let nsError = error as NSError
        var parts = ["\(nsError.domain) \(nsError.code): \(nsError.localizedDescription)"]
        if let url = nsError.userInfo[NSURLErrorFailingURLStringErrorKey] as? String
            ?? (nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.absoluteString {
            parts.append("url \(url)")
        }
        if let reason = nsError.localizedFailureReason { parts.append("reason \(reason)") }
        if depth > 1, let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? any Error {
            parts.append("caused by [" + describe(underlying, depth: depth - 1) + "]")
        }
        return parts.joined(separator: " · ")
    }
}
