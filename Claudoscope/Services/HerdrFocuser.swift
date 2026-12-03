import AppKit
import Foundation

/// Jumps to the Herdr pane a session runs in, for notification taps. Uses
/// Herdr's own CLI (`Herdr do pane.focus`), which talks to the running app over
/// its unix socket, so no Apple Events and no Automation prompt. Runs on a
/// background queue with a 5s watchdog, like `TerminalFocuser`.
enum HerdrFocuser {

    static let bundleId = "dev.herdr.app"

    /// Focus the pane showing `terminal` (a Herdr terminal id such as "t3") and
    /// bring Herdr forward. `completion` gets false when Herdr isn't running, the
    /// id is malformed, or Herdr has no such pane, so the caller can fall back.
    static func focus(terminal: String, completion: @escaping @Sendable (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard isValidTerminalId(terminal),
                  let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleId }),
                  let executable = app.executableURL,
                  run(executable, arguments: arguments(terminal: terminal)) else {
                completion(false)
                return
            }
            app.activate(options: [.activateAllWindows])
            completion(true)
        }
    }

    /// Pure, internal for tests.
    static func arguments(terminal: String) -> [String] {
        ["do", "pane.focus", "{\"terminal\":\"\(terminal)\"}"]
    }

    /// Herdr ids are short tokens ("t3", or "machine/t3" for a remote pane). The
    /// hook already strips other characters; this keeps the JSON argument safe.
    static func isValidTerminalId(_ id: String) -> Bool {
        !id.isEmpty && id.range(of: "^[A-Za-z0-9/._-]+$", options: .regularExpression) != nil
    }

    /// True when the command exits 0 within 5s.
    private static func run(_ executable: URL, arguments: [String]) -> Bool {
        let proc = Process()
        proc.executableURL = executable
        proc.arguments = arguments
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
        } catch {
            return false
        }
        let watchdog = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: watchdog)
        proc.waitUntilExit()
        watchdog.cancel()
        return proc.terminationStatus == 0
    }
}
