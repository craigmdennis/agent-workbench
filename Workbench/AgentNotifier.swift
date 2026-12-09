import Foundation
import UserNotifications

/// One notification for a tab (N1 or N2), as the user reads it.
struct AgentNotification: Equatable, Sendable {
    enum Kind: String, Sendable { case turnEnded, needsYou }

    let kind: Kind
    let tabID: UUID
    let title: String
    let subtitle: String
    let body: String

    /// A tab has at most one of each kind in Notification Center: a newer one replaces it.
    var identifier: String { Self.identifier(kind, tabID: tabID) }

    static func identifier(_ kind: Kind, tabID: UUID) -> String { "\(tabID.uuidString)-\(kind.rawValue)" }
}

/// Posts N1 and N2 through `UNUserNotificationCenter`, asks for permission
/// (N4), and brings a clicked notification's tab forward (N3). It is the
/// centre's delegate, so banners show while Workbench is active.
@MainActor
final class AgentNotifier: NSObject, UNUserNotificationCenterDelegate {
    private nonisolated static let tabKey = "tab"
    private let center = UNUserNotificationCenter.current()
    /// Whether the tab is the one the user looks at now: no banner for it.
    private let isInFocus: (UUID) -> Bool
    /// A click: the tab, or nil when the notification names none.
    private let open: (UUID?) -> Void
    private var askedForPermission = false

    init(isInFocus: @escaping (UUID) -> Bool, open: @escaping (UUID?) -> Void) {
        self.isInFocus = isInFocus
        self.open = open
        super.init()
        center.delegate = self
    }

    /// N4: macOS asks once, the first time an agent starts in a tab. A
    /// denial changes nothing else: the tab bar still shows the status.
    func requestPermission() {
        guard !askedForPermission else { return }
        askedForPermission = true
        center.requestAuthorization(options: [.alert]) { _, _ in }
    }

    /// Without permission the centre drops it, as the user chose.
    func post(_ notification: AgentNotification) {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.subtitle = notification.subtitle
        content.body = notification.body
        content.userInfo = [Self.tabKey: notification.tabID.uuidString]
        content.threadIdentifier = notification.tabID.uuidString
        center.add(UNNotificationRequest(identifier: notification.identifier, content: content, trigger: nil))
    }

    /// The tab is in front: its notifications have done their job.
    func removeDelivered(forTab tabID: UUID) {
        center.removeDeliveredNotifications(
            withIdentifiers: [AgentNotification.Kind.turnEnded, .needsYou].map {
                AgentNotification.identifier($0, tabID: tabID)
            }
        )
    }

    private nonisolated static func tabID(of notification: UNNotification) -> UUID? {
        (notification.request.content.userInfo[tabKey] as? String).flatMap(UUID.init(uuidString:))
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    )
        async -> UNNotificationPresentationOptions
    {
        let tabID = Self.tabID(of: notification)
        let inFocus = await MainActor.run { tabID.map(isInFocus) ?? false }
        return inFocus ? [] : [.banner, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let tabID = Self.tabID(of: response.notification)
        await MainActor.run { open(tabID) }
    }
}

extension AgentNotification {
    /// N1 or N2 for a notice, with the strings from `copy.md`.
    init(_ notice: AgentNotice, tabID: UUID, tabName: String, projectName: String, agent: AgentIdentity) {
        self.tabID = tabID
        switch notice {
        case .turnEnded(let message):
            kind = .turnEnded
            title = L10n.notifyTurnEndedTitle(tabName)
            subtitle = L10n.notifyTurnEndedSubtitle(projectName)
            body =
                AgentMessage.clean(message).map(L10n.notifyTurnEndedBodyWithMessage)
                ?? L10n.notifyTurnEndedBody(agent.displayName)
        case .needsYou(let message, let tool):
            kind = .needsYou
            title = L10n.notifyNeedsYouTitle(tabName)
            subtitle = L10n.notifyNeedsYouSubtitle(projectName)
            // The tool names a permission request only (copy answer 2).
            if let message = AgentMessage.clean(message) {
                body = L10n.notifyNeedsYouBodyWithMessage(message)
            } else if let tool {
                body = L10n.notifyNeedsYouBodyTool(agent.displayName, tool)
            } else {
                body = L10n.notifyNeedsYouBody(agent.displayName)
            }
        }
    }
}
