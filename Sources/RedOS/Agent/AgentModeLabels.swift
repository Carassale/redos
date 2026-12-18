import RedOSCore
import SwiftUI

/// How the agent modes read in Settings and in the panel.
extension AgentMode {
    var title: String {
        switch self {
        case .guide: String(localized: "Guide")
        case .dryRun: String(localized: "Dry run")
        case .background: String(localized: "Background")
        case .drive: String(localized: "Drive")
        }
    }

    var symbol: String {
        switch self {
        case .guide: "hand.point.up.left"
        case .dryRun: "eye"
        case .background: "square.on.square"
        case .drive: "cursorarrow.motionlines"
        }
    }

    var explanation: String {
        switch self {
        case .guide: String(localized: "Points at what to click and explains; never acts.")
        case .dryRun: String(localized: "Shows what it would do on the current screen; does nothing.")
        case .background:
            String(localized: "Acts through Accessibility and the keyboard; your pointer stays where it is.")
        case .drive: String(localized: "Uses the mouse and keyboard like you would.")
        }
    }
}

/// The mode picker shared by Settings and the panel.
struct AgentModePicker: View {
    @Binding var mode: AgentMode

    var body: some View {
        Picker("Screen agent", selection: $mode) {
            ForEach(AgentMode.allCases) { mode in
                Label(mode.title, systemImage: mode.symbol).tag(mode)
            }
        }
    }
}
