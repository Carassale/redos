import Foundation
import Testing
@testable import RedOSCore

/// The line written to timing.log when an update check fails: the error Sparkle shows hides the network one.
@Suite struct ErrorReportTests {
    @Test func theUnderlyingNetworkErrorAndItsURLAreKept() {
        let network = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet, userInfo: [
            NSLocalizedDescriptionKey: "The Internet connection appears to be offline.",
            NSURLErrorFailingURLStringErrorKey: "https://example.com/appcast.xml",
        ])
        let sparkle = NSError(domain: "SUSparkleErrorDomain", code: 1002, userInfo: [
            NSLocalizedDescriptionKey: "An error occurred in retrieving update information.",
            NSUnderlyingErrorKey: network,
        ])
        let line = ErrorReport.describe(sparkle)
        #expect(line.hasPrefix("SUSparkleErrorDomain 1002: An error occurred in retrieving update information."))
        #expect(line.contains("caused by [NSURLErrorDomain -1009: The Internet connection appears to be offline."))
        #expect(line.contains("url https://example.com/appcast.xml"))
    }

    @Test func theChainStopsAtTheDepthLimit() {
        var error = NSError(domain: "leaf", code: 0)
        for level in 1...5 {
            error = NSError(domain: "level\(level)", code: level, userInfo: [NSUnderlyingErrorKey: error])
        }
        let line = ErrorReport.describe(error, depth: 2)
        #expect(line.contains("level5 5"))
        #expect(line.contains("level4 4"))
        #expect(!line.contains("level3"))
    }
}
