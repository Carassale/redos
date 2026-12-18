import AppKit
import CoreImage
import RedOSCore
import ScreenCaptureKit

/// A continuous, change-gated view of the display the user works on, while a screen task runs: the agent takes
/// the newest frame instead of capturing a screenshot per step, and waits for the screen to settle instead of a
/// fixed pause. RedOS's own windows (the island, the companion cursor) are left out of the capture.
/// Needs Screen Recording, which is never requested here.
@MainActor
final class ScreenStream {
    static let shared = ScreenStream()
    /// Frames per second at most; ScreenCaptureKit sends nothing while the screen is still.
    static let framesPerSecond: Int32 = 8

    private var stream: SCStream?
    private var output: FrameOutput?
    private var display: CGRect = .zero

    var isRunning: Bool { stream != nil }

    /// Starts on the display of the frontmost window; does nothing without Screen Recording.
    func start() async {
        guard stream == nil, CGPreflightScreenCaptureAccess() else { return }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard let target = Self.display(in: content) else { return }
            let own = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
            let filter = SCContentFilter(display: target, excludingApplications: own, exceptingWindows: [])
            let configuration = SCStreamConfiguration()
            // Points, not Retina pixels: the agent's images are 1280 px at most anyway.
            configuration.width = Int(target.frame.width)
            configuration.height = Int(target.frame.height)
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: Self.framesPerSecond)
            configuration.pixelFormat = kCVPixelFormatType_32BGRA
            configuration.showsCursor = false
            configuration.queueDepth = 3
            let output = FrameOutput()
            let stream = SCStream(filter: filter, configuration: configuration, delegate: nil)
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
            try await stream.startCapture()
            self.stream = stream
            self.output = output
            display = target.frame
            Timing.note("screen stream started \(Int(target.frame.width))x\(Int(target.frame.height))")
        } catch {
            Timing.note("screen stream failed: \(error.localizedDescription)")
        }
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        output = nil
        try? await stream.stopCapture()
    }

    /// The display under the frontmost window, or the main one.
    private static func display(in content: SCShareableContent) -> SCDisplay? {
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let window = content.windows.first { $0.owningApplication?.processID == pid && $0.windowLayer == 0 }
        if let window, let display = content.displays.first(where: { $0.frame.intersects(window.frame) }) {
            return display
        }
        return content.displays.first { $0.displayID == CGMainDisplayID() } ?? content.displays.first
    }

    /// The last significant change, for the settle wait.
    var lastChange: ContinuousClock.Instant? {
        output?.store.latest?.changedAt
    }

    /// The frontmost window cut out of the newest frame, at most `WindowCapture.maxSide`; nil without a frame or
    /// when the window is not on the streamed display. Waits briefly for the first frame of a new stream.
    func frontmostWindow() async -> Screenshot? {
        guard let output, let app = NSWorkspace.shared.frontmostApplication else { return nil }
        var frame = output.store.latest
        for _ in 0..<6 where frame == nil {
            try? await Task.sleep(for: .milliseconds(50))
            frame = output.store.latest
        }
        guard let frame, let window = Self.frontWindowFrame(of: app.processIdentifier),
              let image = Self.crop(frame.image, window: window, display: display)
        else { return nil }
        let scale = min(1, WindowCapture.maxSide / Double(max(image.width, image.height)))
        guard let scaled = Self.resize(image, scale: scale),
              let jpeg = NSBitmapImageRep(cgImage: scaled).representation(using: .jpeg, properties: [
                  .compressionFactor: 0.7,
              ])
        else { return nil }
        return Screenshot(
            jpeg: jpeg, width: scaled.width, height: scaled.height, frame: window, capturedAt: frame.capturedAt
        )
    }

    /// Front-to-back window list; layer 0 skips menus, panels and the menu bar.
    private static func frontWindowFrame(of pid: pid_t) -> CGRect? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        for info in windows {
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid, info[kCGWindowLayer as String] as? Int == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds), rect.width > 40, rect.height > 40
            else { continue }
            return rect
        }
        return nil
    }

    /// `window` and `display` are in global points, top-left origin; the frame is the display at 1 px per point.
    private static func crop(_ image: CGImage, window: CGRect, display: CGRect) -> CGImage? {
        let scale = Double(image.width) / display.width
        let local = window.intersection(display).offsetBy(dx: -display.minX, dy: -display.minY)
        guard !local.isNull, local.width > 40, local.height > 40 else { return nil }
        let pixels = CGRect(
            x: local.minX * scale, y: local.minY * scale, width: local.width * scale, height: local.height * scale
        ).integral
        return image.cropping(to: pixels)
    }

    private static func resize(_ image: CGImage, scale: Double) -> CGImage? {
        guard scale < 1 else { return image }
        let width = Int(Double(image.width) * scale), height = Int(Double(image.height) * scale)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}

/// The newest significant frame, written on the capture queue and read on the main actor.
final class FrameStore: @unchecked Sendable {
    struct Frame {
        let image: CGImage
        let capturedAt: Date
        let changedAt: ContinuousClock.Instant
    }

    private let lock = NSLock()
    private var frame: Frame?

    var latest: Frame? {
        lock.withLock { frame }
    }

    func update(_ frame: Frame) {
        lock.withLock { self.frame = frame }
    }
}

/// Receives frames on its own queue and keeps those that changed significantly.
final class FrameOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    let queue = DispatchQueue(label: "dev.redos.RedOS.screen-stream")
    let store = FrameStore()
    /// Touched only on `queue`.
    private var filter = FrameChangeFilter()
    private let context = CIContext(options: [.cacheIntermediates: false])

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, Self.isComplete(sampleBuffer),
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer)
        else { return }
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        let thumbnail = CVPixelBufferGetBaseAddress(pixels).map { base in
            FrameThumbnail(
                bgra: UnsafeRawBufferPointer(
                    start: base, count: CVPixelBufferGetBytesPerRow(pixels) * CVPixelBufferGetHeight(pixels)
                ),
                width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels),
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixels)
            )
        }
        CVPixelBufferUnlockBaseAddress(pixels, .readOnly)
        guard let thumbnail, filter.accept(thumbnail),
              let image = context.createCGImage(CIImage(cvPixelBuffer: pixels), from: CGRect(
                  x: 0, y: 0, width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels)
              ))
        else { return }
        store.update(FrameStore.Frame(image: image, capturedAt: .now, changedAt: .now))
    }

    /// Idle and blank frames carry no new image.
    private static func isComplete(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]],
            let raw = attachments.first?[.status] as? Int,
            let status = SCFrameStatus(rawValue: raw)
        else { return false }
        return status == .complete
    }
}
