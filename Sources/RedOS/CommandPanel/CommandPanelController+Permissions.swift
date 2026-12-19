import RedOSCore

// MARK: - Permissions, asked when a request needs them

extension CommandPanelController {
    /// Permissions already asked in this session: macOS shows its own prompt once; after that the message says
    /// where to allow it.
    private static var asked: Set<Permission> = []

    /// A request stopped on a missing permission: say why RedOS needs it and, the first time, show the system's
    /// own request (Accessibility and Screen Recording open System Settings; the microphone asks in place).
    func askForMissingPermission(_ permission: Permission) {
        guard !Self.asked.contains(permission) else { return }
        Self.asked.insert(permission)
        Task { _ = await SystemPermissionChecker().request(permission) }
    }
}
