import AppKit
import Observation
import RedOSCore
import SwiftUI

/// What the overlay draws, in the overlay's own coordinates (top-left origin, the screen's points).
@MainActor
@Observable
final class CompanionModel {
    struct Mark: Identifiable, Equatable {
        let id = UUID()
        let ring: CGRect
        let label: String
        let purpose: AgentTarget.Purpose
    }

    var cursor: CGPoint = .zero
    var isCursorVisible = false
    var marks: [Mark] = []
    var screenSize: CGSize = .zero
}

/// The red companion cursor and the rings it leaves.
struct CompanionView: View {
    let model: CompanionModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(model.marks) { mark in
                markView(mark)
            }
            if model.isCursorVisible {
                Image(systemName: "cursorarrow")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(RedPalette.signal)
                    .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                    // The arrow's tip is its top-left corner.
                    .position(x: model.cursor.x + 9, y: model.cursor.y + 13)
                    .transition(.opacity)
            }
        }
        .frame(width: model.screenSize.width, height: model.screenSize.height, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func markView(_ mark: CompanionModel.Mark) -> some View {
        let color = mark.purpose == .dryRun ? RedPalette.warning : RedPalette.signal
        RoundedRectangle(cornerRadius: 8)
            .stroke(color, style: StrokeStyle(lineWidth: 3, dash: mark.purpose == .dryRun ? [6, 4] : []))
            .frame(width: mark.ring.width, height: mark.ring.height)
            .position(x: mark.ring.midX, y: mark.ring.midY)
            .transition(reduceMotion ? .opacity : .scale(scale: 1.3).combined(with: .opacity))
        if !mark.label.isEmpty {
            let size = CGSize(width: min(320, CGFloat(mark.label.count) * 7.5 + 20), height: 28)
            let origin = CompanionMotion.noteOrigin(
                for: mark.ring, size: size, in: CGRect(origin: .zero, size: model.screenSize)
            )
            Text(verbatim: mark.label)
                .font(.callout.weight(.medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 10)
                .frame(width: size.width, height: size.height)
                .background(color, in: .capsule)
                .position(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
                .transition(.opacity)
        }
    }
}

/// A transparent, click-through panel over the screen where the agent works: the companion flies to each target
/// before the action, and in Guide mode circles and annotates what to click. Reduce Motion: no flight, it just
/// appears there. RedOS's windows are left out of the screen capture, so the model never sees it.
@MainActor
final class CompanionCursor {
    private let model = CompanionModel()
    private var screen: NSScreen?
    private var fading: Task<Void, Never>?
    private lazy var panel: NSPanel = {
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.level = .notch
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setAccessibilityElement(false)
        let hosting = NSHostingView(rootView: CompanionView(model: model))
        hosting.setAccessibilityElement(false)
        panel.contentView = hosting
        return panel
    }()

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// Flies to the target and marks it; returns once the cursor has landed (the action may run then).
    func show(_ target: AgentTarget) async {
        fading?.cancel()
        guard let local = place(over: target.rect) else { return }
        let landing = CompanionMotion.landing(on: local)
        let start = model.isCursorVisible ? model.cursor : pointerPosition() ?? landing
        let duration = CompanionMotion.duration(from: start, to: landing, reduceMotion: reduceMotion)
        if !model.isCursorVisible {
            model.cursor = start
            model.isCursorVisible = true
        }
        withAnimation(duration > 0 ? .easeInOut(duration: duration) : nil) { model.cursor = landing }
        if duration > 0 { try? await Task.sleep(for: .seconds(duration)) }
        let ring = CompanionMotion.ring(around: local)
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) {
            switch target.purpose {
            case .act:
                // A short ring under the click; it goes away with the next target.
                model.marks = [CompanionModel.Mark(ring: ring, label: "", purpose: .act)]
            case .guide, .dryRun:
                model.marks.append(CompanionModel.Mark(ring: ring, label: target.label, purpose: target.purpose))
            }
        }
        if target.purpose == .act {
            // Out of the way before the action: the click and Accessibility must reach the app below.
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 120))
            model.isCursorVisible = false
        }
    }

    /// Clears the overlay, after `delay` (Guide leaves its marks up while the answer is read).
    func hide(after delay: Duration = .zero) {
        fading?.cancel()
        fading = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard let self, !Task.isCancelled else { return }
            model.marks = []
            model.isCursorVisible = false
            panel.orderOut(nil)
        }
    }

    /// Covers the screen that holds `rect` (global points, top-left origin) and returns `rect` in the overlay.
    private func place(over rect: CGRect) -> CGRect? {
        guard let primary = NSScreen.screens.first else { return nil }
        // Cocoa screens are bottom-left origin from the primary screen.
        let flipped = { (frame: CGRect) in
            CGRect(x: frame.minX, y: primary.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
        }
        let target = NSScreen.screens.first { flipped($0.frame).intersects(rect) } ?? NSScreen.main ?? primary
        let bounds = flipped(target.frame)
        if screen != target || !panel.isVisible {
            if screen != target { model.marks = [] }
            screen = target
            panel.setFrame(target.frame, display: false)
            model.screenSize = target.frame.size
            panel.orderFrontRegardless()
        }
        return rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
    }

    private func pointerPosition() -> CGPoint? {
        guard let screen, let location = CGEvent(source: nil)?.location else { return nil }
        let primary = NSScreen.screens.first?.frame.maxY ?? 0
        let origin = CGPoint(x: screen.frame.minX, y: primary - screen.frame.maxY)
        return CGPoint(x: location.x - origin.x, y: location.y - origin.y)
    }
}
