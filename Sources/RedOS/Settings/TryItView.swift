import AppKit
import RedOSActions
import RedOSCore
import SwiftUI

/// First launch: what works right away, with no model, no API key and no permission. Instant answers and
/// fast-path commands (shown, not run), and the screen agent planning on a pretend window drawn here, in dry-run.
struct TryItView: View {
    let controller: AppController
    @Binding var pane: SettingsPane?
    @State private var input = ""
    @State private var outcome: TryItNow.Outcome?

    var body: some View {
        Form {
            Section {
                Text("RedOS already works: no model, no API key and no permission are needed for what is on this page.")
                    .foregroundStyle(.secondary)
                Button("Set Up the Rest…") { pane = .setup }
            }
            Section {
                HStack {
                    TextField("Try “15% di 240” or “apri Safari”", text: $input)
                        .onSubmit { Task { await evaluate() } }
                    Button("Try") { Task { await evaluate() } }.disabled(input.isEmpty)
                }
                ExampleChips(examples: TryItNow.examples) { example in
                    input = example
                    Task { await evaluate() }
                }
                if let outcome { OutcomeRow(outcome: outcome) }
            } header: {
                Text("Instant answers and commands")
            } footer: {
                Text("Commands are only shown here, never run.").font(.footnote).foregroundStyle(.secondary)
            }
            AgentDemoSection(controller: controller)
        }
        .formStyle(.grouped)
        .onAppear { UserDefaults.standard.set(true, forKey: SetupView.seenKey) }
    }

    private func evaluate() async {
        outcome = await TryItNow.evaluate(input, registry: controller.registry)
    }
}

private struct OutcomeRow: View {
    let outcome: TryItNow.Outcome

    var body: some View {
        switch outcome {
        case .answer(let text):
            Label { Text(verbatim: text).textSelection(.enabled) } icon: { Image(systemName: "equal.circle") }
        case .wouldRun(let action, let summary, let permissions, let asksFirst):
            VStack(alignment: .leading, spacing: 4) {
                Label { Text(verbatim: action).font(.body.monospaced()) } icon: { Image(systemName: "play.circle") }
                Text(verbatim: summary).foregroundStyle(.secondary)
                if asksFirst { Text("RedOS would ask you before running it.").foregroundStyle(.secondary) }
                ForEach(permissions) { permission in
                    Text("Needs \(permission.name) the first time: \(permission.why)").foregroundStyle(.secondary)
                }
            }
        case .needsAssistant:
            Label("This needs an assistant: pick one in Setup (Demo works offline).", systemImage: "sparkles")
                .foregroundStyle(.secondary)
        }
    }
}

private struct ExampleChips: View {
    let examples: [String]
    let onPick: (String) -> Void

    var body: some View {
        HStack {
            ForEach(examples, id: \.self) { example in
                Button(example) { onPick(example) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }
}

// MARK: - Agent demo

/// The screen agent with the Demo provider on a pretend Notes window: it reads the window, plans in dry-run and
/// points at the elements (here and with the companion cursor). Nothing runs; no Accessibility, no Screen Recording.
private struct AgentDemoSection: View {
    let controller: AppController
    @State private var task = "crea una nuova cartella"
    @State private var summary: String?
    @State private var pointed: Set<Int> = []
    @State private var isRunning = false
    @State private var canvas = CanvasAnchor()

    private static let examples = ["crea una nuova cartella", "apri la lista della spesa", "condividi"]
    private static let footer: LocalizedStringKey = """
        The Demo provider writes the agent's lines by hand. With a real assistant the agent works the same way \
        on your apps, in the mode you choose.
        """

    var body: some View {
        Section {
            DemoCanvas(pointed: pointed)
                .background(CanvasReader(anchor: canvas))
                .frame(width: DemoScreen.canvas.width, height: DemoScreen.canvas.height)
                .frame(maxWidth: .infinity)
            HStack {
                TextField("Ask the agent", text: $task).onSubmit { Task { await run() } }
                Button("Plan") { Task { await run() } }.disabled(task.isEmpty || isRunning)
                if isRunning { ProgressView().controlSize(.small) }
            }
            ExampleChips(examples: Self.examples) { example in
                task = example
                Task { await run() }
            }
            if let summary { Text(verbatim: summary).textSelection(.enabled) }
        } header: {
            Text("Screen agent demo (dry run)")
        } footer: {
            Text(Self.footer).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func run() async {
        isRunning = true
        defer { isRunning = false }
        pointed = []
        summary = nil
        let anchor = canvas
        let engine = CommandEngine(
            registry: controller.registry, agent: LineAgent(client: DemoClient()),
            observer: DemoObserver { anchor.screenRect(for: $0) }, audit: FileAuditLog()
        )
        let companion = controller.commandPanel.hud.companion
        let hooks = AgentHooks(confirm: nil) { target in
            if let index = target.label.firstMatch(of: #/#(\d+)/#).flatMap({ Int($0.1) }) { pointed.insert(index) }
            await companion.show(target)
        }
        switch await engine.runAgent(task, mode: .dryRun, hooks: hooks, onStep: nil) {
        case .success(let text): summary = text
        case .failure(let error): summary = error.localizedDescription
        }
        companion.hide(after: .seconds(4))
    }
}

/// The pretend window: a toolbar, a list of notes and two buttons, each element numbered as the agent reads it.
private struct DemoCanvas: View {
    let pointed: Set<Int>

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 10).fill(.background).stroke(.separator)
            ForEach(DemoScreen.elements) { element in
                DemoElementView(element: element, isPointed: pointed.contains(element.index))
                    .frame(width: element.frame.width, height: element.frame.height)
                    .offset(x: element.frame.minX, y: element.frame.minY)
            }
            Text(verbatim: "Shopping list: milk, eggs, bread")
                .font(.callout)
                .offset(x: 210, y: 66)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Demo window"))
    }
}

private struct DemoElementView: View {
    let element: DemoScreen.Element
    let isPointed: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(verbatim: "\(element.index)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            Text(verbatim: element.label).font(.callout).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(element.role == "row" ? Color.secondary.opacity(0.08) : Color.secondary.opacity(0.15))
        )
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(isPointed ? Color.red : .clear, lineWidth: 2))
    }
}

/// Converts canvas rects (top-left origin) to screen points (top-left origin), for the companion cursor.
@MainActor
final class CanvasAnchor {
    weak var view: NSView?

    func screenRect(for rect: CGRect) -> CGRect? {
        guard let view, let window = view.window, let screen = NSScreen.screens.first else { return nil }
        let onScreen = window.convertToScreen(view.convert(rect, to: nil))
        return CGRect(
            x: onScreen.minX, y: screen.frame.maxY - onScreen.maxY, width: onScreen.width, height: onScreen.height
        )
    }
}

private struct CanvasReader: NSViewRepresentable {
    let anchor: CanvasAnchor

    func makeNSView(context: Context) -> NSView {
        let view = FlippedView()
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        anchor.view = nsView
    }

    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }
}
