import Foundation

/// Pure logic for session lifecycle notifications: parsing hook spool payloads
/// and classifying the passive idle prompt. No I/O and no posting, so it is
/// unit-testable under `swift test`. Mirrors `CostAlertEngine`.
enum SessionNotificationEngine {

    /// Decoded Claude Code hook payload, as written to the spool by
    /// `claudoscope-notify.sh`. The same bridge script forwards both the
    /// `Notification` and `Stop` hooks, so `hookEventName` distinguishes them.
    struct SpoolEvent: Sendable, Equatable {
        let sessionId: String
        let cwd: String?
        let transcriptPath: String?
        let notificationType: String?
        let message: String?
        let hookEventName: String?
        /// Herdr terminal id (e.g. "t3") when the session runs in a Herdr pane.
        var herdrTerminal: String? = nil
    }

    private static let idlePhrase = "waiting for your input"

    /// Parse a spool file's raw JSON. Tolerates missing keys; returns nil only
    /// when the payload is not a JSON object or carries no `session_id`. Accepts
    /// both the plain hook payload and the Herdr wrapper
    /// `{"herdr_terminal": id, "hook": payload}`.
    static func parseSpoolPayload(_ data: Data) -> SpoolEvent? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let wrapped = obj["hook"] as? [String: Any]
        let hook = wrapped ?? obj
        guard let sessionId = hook["session_id"] as? String, !sessionId.isEmpty else {
            return nil
        }
        let herdrTerminal = wrapped == nil ? nil : (obj["herdr_terminal"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return SpoolEvent(
            sessionId: sessionId,
            cwd: hook["cwd"] as? String,
            transcriptPath: hook["transcript_path"] as? String,
            notificationType: hook["notification_type"] as? String,
            message: hook["message"] as? String,
            hookEventName: hook["hook_event_name"] as? String,
            herdrTerminal: herdrTerminal
        )
    }

    /// True when a Notification is the passive idle prompt ("waiting for your
    /// input"), which re-fires ~every 60s, as opposed to a real block (permission
    /// prompt, plan approval, MCP elicitation). Idle is dropped; blocks fire.
    /// Mirrors `session-notify.sh`'s idle detection.
    static func isIdlePrompt(notificationType: String?, message: String?) -> Bool {
        if let type = notificationType, !type.isEmpty {
            return type.contains("idle")
        }
        if let message, message.localizedCaseInsensitiveContains(idlePhrase) {
            return true
        }
        return false
    }
}
