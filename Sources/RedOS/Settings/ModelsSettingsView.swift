import RedOSCore
import SwiftUI

enum SettingsStatus: Equatable {
    case info(String)
    case error(String)
}

/// One choice up front, the assistant; fast decisions (Ollama or Jev) are optional and folded away. Model lists
/// load on their own.
struct ModelsSettingsView: View {
    let controller: AppController
    @Binding var settings: AppSettings
    @Binding var apiKey: String
    @State private var remote: [String] = []
    @State private var isLoadingRemote = false
    @State private var showsFastDecisions = false

    private var ollama: OllamaSetup { controller.ollama }

    var body: some View {
        Form {
            Section {
                Text(Self.intro).foregroundStyle(.secondary)
            }
            assistantSection
            Section {
                DisclosureGroup(isExpanded: $showsFastDecisions) {
                    Text(Self.fastDecisionsInfo).font(.callout).foregroundStyle(.secondary)
                } label: {
                    Text("Fast decisions (optional)")
                }
            }
            if showsFastDecisions {
                DecisionsSection(controller: controller, settings: $settings)
                localSection
                Section {
                    LabeledContent("Minimum probability to act") {
                        HStack {
                            Slider(value: $settings.threshold, in: 0.3...0.95, step: 0.05)
                            Text(settings.threshold, format: .number.precision(.fractionLength(2))).monospacedDigit()
                        }
                    }
                } footer: {
                    Text(Self.thresholdFooter).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .task { await ollama.refresh() }
        .task(id: [
            settings.systemTwoProvider.rawValue, "\(apiKey.isEmpty)", settings.copilotPath, settings.claudePath,
        ]) {
            await loadRemote()
        }
    }

    private var assistantSection: some View {
        Section {
            Picker("Provider", selection: $settings.systemTwoProvider) {
                ForEach(SystemTwoProvider.allCases) { Text($0.displayName).tag($0) }
            }
            if settings.systemTwoProvider.needsAPIKey {
                SecureField("API key", text: $apiKey)
            }
            if settings.systemTwoProvider == .copilot {
                LabeledContent("Copilot CLI") {
                    TextField("Copilot CLI", text: $settings.copilotPath).labelsHidden()
                }
            }
            if settings.systemTwoProvider == .claudeCode {
                LabeledContent("Claude Code") {
                    TextField("Claude Code", text: $settings.claudePath).labelsHidden()
                }
            }
            ProviderHelp(
                provider: settings.systemTwoProvider, copilotPath: $settings.copilotPath,
                claudePath: $settings.claudePath
            )
            modelPicker(
                "Model", selection: $settings.systemTwoModel,
                options: settings.systemTwoProvider == .ollama ? ollama.installed ?? [] : remote,
                recommended: settings.systemTwoProvider.defaultModel, isLoading: isLoadingRemote
            )
            AssistantTestRow { [settings, apiKey, controller] in
                await AssistantCheck.run(settings, apiKey: apiKey, registry: controller.registry)
            }
        } header: {
            Text("Assistant")
        } footer: {
            Text(Self.assistantFooter).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var localSection: some View {
        Section {
            OllamaStatusRows(ollama: ollama, wanted: settings.localModels)
            modelPicker(
                "Commands", selection: $settings.systemOneModel, options: ollama.installed ?? [],
                recommended: AppSettings.defaultSystemOneModel
            )
            modelPicker(
                "Parameters", selection: $settings.extractionModel, options: ollama.installed ?? [],
                recommended: AppSettings.defaultExtractionModel
            )
        } header: {
            Text("On this Mac (Ollama)")
        } footer: {
            Text(Self.localFooter).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private static let intro: LocalizedStringKey = """
        RedOS needs one choice: the assistant. What it knows by heart (“apri Safari”, “15% di 240”) needs no \
        model at all.
        """

    private static let assistantFooter: LocalizedStringKey = """
        Answers questions, plans multi-step tasks, works on the screen, draws diagrams and writes call notes. \
        Without fast decisions it also understands every other request, a second or two slower.
        """

    private static let fastDecisionsInfo: LocalizedStringKey = """
        A small model decides in about a second whether a free-form command can run right away \
        (“metti il volume al 30%”) or needs the assistant: on this Mac with Ollama (about 10 GB, offline) or in \
        the cloud with Jev. Without it, those requests go to the assistant.
        """

    private static let localFooter: LocalizedStringKey = """
        Commands: decides what a free-form command means (about 6 GB). \
        Parameters: reads names, numbers and text from it (about 4 GB), also when Jev decides.
        """

    private static let thresholdFooter: LocalizedStringKey = """
        Lower: acts on its own more often. Higher: asks the assistant more often. \
        With Accuracy priority at least 0.85.
        """

    /// A menu of the available models, or a text field when the list cannot be loaded.
    @ViewBuilder
    private func modelPicker(
        _ title: LocalizedStringKey, selection: Binding<String>, options: [String], recommended: String,
        isLoading: Bool = false
    ) -> some View {
        if options.isEmpty {
            LabeledContent(title) {
                HStack {
                    TextField(title, text: selection).labelsHidden()
                    if isLoading { ProgressView().controlSize(.small) }
                }
            }
        } else {
            let current = selection.wrappedValue
            let choices = current.isEmpty || options.contains(current) ? options : [current] + options
            Picker(title, selection: selection) {
                ForEach(choices, id: \.self) { model in
                    Text(model == recommended ? "\(model) (recommended)" : "\(model)").tag(model)
                }
            }
        }
    }

    private func loadRemote() async {
        remote = []
        let provider = settings.systemTwoProvider
        guard provider != .ollama else { return }
        if provider == .copilot, settings.copilotPath.isEmpty {
            if let url = await CopilotCLI.locate() { settings.copilotPath = url.path }
            return
        }
        if provider == .claudeCode, settings.claudePath.isEmpty {
            if let url = await ClaudeCodeCLI.locate() { settings.claudePath = url.path }
        }
        if provider.needsAPIKey, apiKey.isEmpty { return }
        isLoadingRemote = true
        defer { isLoadingRemote = false }
        remote = (try? await settings.systemTwo(apiKey: apiKey).client().listModels()) ?? []
    }
}

extension AppSettings {
    /// The Ollama models these settings use.
    var localModels: [String] {
        [systemOneModel, extractionModel] + (systemTwoProvider == .ollama ? [systemTwoModel] : [])
    }
}
