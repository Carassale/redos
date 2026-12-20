import AppKit
import RedOSCore

// MARK: - Voice and conversation

extension CommandPanelController {
    /// Push-to-talk pressed or wake word heard: listen and show the live transcript. `followUp` listens
    /// quietly after a spoken reply, cancelling RedOS's own voice, until the user talks or stays silent.
    func startListening(handsFree: Bool = false, followUp: Bool = false) {
        if takesOverBusyMicrophone(handsFree: handsFree, followUp: followUp) { return }
        guard listening == nil else { return }
        guard SystemPermissionChecker().status(of: .microphone) == .granted else {
            guard !followUp else { return }
            show()
            model.state = .message(ActionError.permissionMissing(.microphone).localizedDescription, isError: true)
            askForMissingPermission(.microphone)
            return
        }
        pendingConfirmation = shownConfirmation
        model.isFollowingUp = followUp
        if !followUp {
            speaker.stop()
            show()
            model.text = ""
            model.state = .listening
        }
        listener.onTranscript = { [weak self] text in self?.heard(text) }
        listener.onDownload = { [weak self] in
            guard let self, !model.isFollowingUp else { return }
            model.state = .message(String(localized: "Downloading the speech model…"), isError: false)
        }
        openMicrophone(followUp: followUp)
        if handsFree { NSSound(named: "Tink")?.play() }
        // Push-to-talk ends when the keys are released, or earlier when a partial is already a whole request.
        endpoint.start(
            transcript: { [listener] in listener.transcript },
            isSpeaking: { [speaker] in speaker.isSpeaking },
            endsOnPause: handsFree || followUp,
            pause: voice.pause,
            isComplete: { [weak self] text in await self?.startsEarly(on: text) ?? false },
            onPause: { [weak self] heard in
                guard let self else { return }
                if heard || !model.isFollowingUp { stopListening() } else { endFollowUp() }
            }
        )
    }

    /// Whether a partial transcript can start now: never over a pending yes/no, and only when the fast path or
    /// System One is sure (`CommandEngine.isCompleteRequest`). What follows is heard as a correction.
    private func startsEarly(on text: String) async -> Bool {
        guard pendingConfirmation == nil, model.state == .listening || model.isFollowingUp,
              !ClosingReply.matches(text)
        else { return false }
        return await engine.isCompleteRequest(text)
    }

    private var shownConfirmation: CommandPanelModel.State? {
        switch model.state {
        case .confirming, .confirmingPlan: model.state
        default: nil
        }
    }

    private func openMicrophone(followUp: Bool) {
        listening = Task { [weak self, listener, voice, model] in
            do {
                try await listener.start(locale: voice.locale, cancelsEcho: followUp)
                if !followUp, case .message = model.state { model.state = .listening }
            } catch {
                if followUp {
                    self?.endFollowUp()
                } else {
                    model.state = .message(error.localizedDescription, isError: true)
                }
            }
        }
    }

    /// Push-to-talk during a follow-up keeps the microphone already open; while RedOS works, the words are a
    /// correction.
    private func takesOverBusyMicrophone(handsFree: Bool, followUp: Bool) -> Bool {
        if model.isFollowingUp, !followUp {
            endFollowUp(keepsMicrophone: true)
            speaker.stop()
            model.state = .listening
            return true
        }
        if model.state == .working {
            listenForCorrection(chime: handsFree)
            return true
        }
        return false
    }

    /// Words during a follow-up interrupt RedOS and become the next request.
    private func heard(_ text: String) {
        if model.isFollowingUp, model.state != .listening {
            guard !text.isEmpty else { return }
            speaker.stop()
            model.state = .listening
        }
        model.text = text
    }

    /// Push-to-talk released or pause after the wake word: the transcript is submitted like a typed command.
    func stopListening() {
        if isCorrecting { return takeCorrection() }
        guard let listening else { return }
        endpoint.cancel()
        model.isFollowingUp = false
        self.listening = nil
        start { [self] in
            await listening.value
            guard model.state == .listening else { return }
            // Dictation ends sentences with a period: "apri Safari." must still match the app name.
            var text = await listener.stop()
            if text.hasSuffix(".") { text.removeLast() }
            model.text = text
            guard !text.isEmpty else {
                model.state = .message(String(localized: "I didn't hear anything."), isError: true)
                return
            }
            isVoiceCommand = true
            if let pending = pendingConfirmation, let confirmed = ConfirmationReply.parse(text) {
                pendingConfirmation = nil
                model.state = pending
                if confirmed {
                    submit()
                } else {
                    cancel()
                }
                return
            }
            if ClosingReply.matches(text) {
                close(pending: pendingConfirmation)
                return
            }
            pendingConfirmation = nil
            model.state = .working
            await resolve(text)
        }
    }

    /// "Grazie", "basta così": the conversation is over (a pending confirmation is cancelled).
    private func close(pending: CommandPanelModel.State?) {
        pendingConfirmation = nil
        model.text = ""
        if let pending {
            model.state = pending
            cancel()
        } else {
            model.state = .idle
            hide()
        }
    }

    /// After a spoken reply the microphone stays open, so the user can go on without the wake word.
    func followUpIfUseful() {
        guard isVoiceCommand, voice.keepsListening, !isQuiet, isShown else { return }
        switch model.state {
        case .answer, .message, .confirming, .confirmingPlan: startListening(followUp: true)
        case .idle, .listening, .working: break
        }
    }

    /// Silence after a reply, a typed command or Esc: close the microphone and keep what is on screen.
    func endFollowUp(keepsMicrophone: Bool = false) {
        guard model.isFollowingUp else { return }
        model.isFollowingUp = false
        endpoint.cancel()
        guard !keepsMicrophone else { return }
        pendingConfirmation = nil
        let stopping = listening
        listening?.cancel()
        listening = nil
        Task { [listener] in
            await stopping?.value
            await listener.cancel()
        }
    }

    /// The request and what came of it, so the next one can refer to it ("e domani?", "chiudila").
    func rememberTurn(silentBefore: Int) async {
        guard let request = currentRequest, let conversation = engine.conversation else { return }
        let reply: String
        switch model.state {
        case .answer(let answer):
            reply = answer.diagram.map { diagram in
                let drawn = "Drew the diagram \"\(diagram.title)\""
                return [diagram.explanation, drawn].compactMap(\.self).joined(separator: "\n")
            } ?? answer.text
        case .message(let text, _): reply = text
        case .idle where completedSilently > silentBefore: reply = "Done: \(actionSummary ?? "")"
        case .idle, .listening, .working, .confirming, .confirmingPlan: return
        }
        currentRequest = nil
        await conversation.record(request, reply: reply)
    }
}
