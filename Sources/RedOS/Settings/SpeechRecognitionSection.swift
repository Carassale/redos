import RedOSVoice
import SwiftUI

/// Which model turns speech into text, the words it should know, and how long a pause ends a dictation.
struct SpeechRecognitionSection: View {
    @Binding var settings: AppSettings
    @State private var isInstalled = WhisperModel.isInstalled
    @State private var isPreparing = false
    @State private var error: String?

    var body: some View {
        Section {
            Picker("Engine", selection: $settings.speechEngine) {
                Text("Apple (built in)").tag(SpeechEngine.system)
                Text("Whisper (on this Mac)").tag(SpeechEngine.whisper)
            }
            if settings.speechEngine == .whisper { whisperStatus }
            TextField("Words to recognize", text: $settings.vocabulary, prompt: Text("Vidiemme, Jira, merge request"))
                .help("Names and terms separated by commas. The apps on this Mac are added on their own.")
            LabeledContent("Pause that sends") {
                HStack {
                    Slider(value: $settings.dictationPause, in: 1...3, step: 0.25)
                    Text(settings.dictationPause, format: .number.precision(.fractionLength(2))).monospacedDigit()
                    Text(verbatim: "s").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Speech recognition")
        } footer: {
            Text(Self.footer).font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var whisperStatus: some View {
        if isInstalled {
            Label("Whisper is ready", systemImage: "checkmark.circle").foregroundStyle(.secondary)
        } else {
            HStack {
                Button(isPreparing ? "Preparing Whisper…" : "Download and Prepare (about 630 MB)") { prepare() }
                    .disabled(isPreparing)
                if isPreparing { ProgressView().controlSize(.small) }
            }
            Text("The first time it takes a few minutes: the model is downloaded and optimized for this Mac.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        if let error { Text(verbatim: error).foregroundStyle(.red) }
    }

    private func prepare() {
        isPreparing = true
        error = nil
        Task {
            do {
                try await WhisperModel.install()
            } catch {
                self.error = error.localizedDescription
            }
            isInstalled = WhisperModel.isInstalled
            isPreparing = false
        }
    }

    private static let footer: LocalizedStringKey = """
        Both engines work on this Mac: audio never leaves it. Whisper understands accents, names and English \
        words in Italian sentences better; Apple's is a little faster.
        """
}
