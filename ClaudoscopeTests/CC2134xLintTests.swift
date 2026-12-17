import XCTest
@testable import Claudoscope

/// Lint changes for Claude Code 2.1.326-2.1.348: HOOK006 on mcp_tool hooks,
/// HOOK007, and the sandbox/permission loosening checks HRD016-HRD019.
final class CC2134xLintTests: XCTestCase {
    var tempDir: URL!

    override func setUp() async throws {
        try await super.setUp()
        tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("CC2134xLintTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
        try await super.tearDown()
    }

    private var managedURL: URL { tempDir.appendingPathComponent("managed-settings.json") }
    private var linter: ConfigLinterService { ConfigLinterService(managedSettingsURL: managedURL) }

    private func writeJSON(_ obj: [String: Any], to url: URL) throws {
        try JSONSerialization.data(withJSONObject: obj).write(to: url)
    }

    private func hardening(user: [String: Any] = [:], managed: [String: Any]? = nil) async throws -> [LintResult] {
        try writeJSON(user, to: tempDir.appendingPathComponent("settings.json"))
        if let managed { try writeJSON(managed, to: managedURL) }
        return await linter.lintHardening(globalClaudeDir: tempDir, projectRoot: nil)
    }

    private func results(_ r: [LintResult], _ id: LintCheckId) -> [LintResult] { r.filter { $0.checkId == id } }

    private func group(_ event: String, matcher: String, _ hooks: [HookCommand]) -> HookEventGroup {
        HookEventGroup(event: event, rules: [HookRule(id: UUID().uuidString, matcher: matcher, hooks: hooks, source: .user)])
    }

    // MARK: - HOOK006 on mcp_tool hooks (2.1.328)

    func testHOOK006CoversMcpToolHooks() {
        let failOpen = ConfigLinterService.failOpenGuardHooks([
            group("PreToolUse", matcher: "Bash", [HookCommand(type: "mcp_tool", command: "", timeout: nil)]),
        ])
        XCTAssertEqual(failOpen.count, 1)
        XCTAssertTrue(failOpen[0].message.contains("mcp_tool hook"))

        let blocking = ConfigLinterService.failOpenGuardHooks([
            group("PreToolUse", matcher: "Bash", [HookCommand(type: "mcp_tool", command: "", timeout: nil, onFailure: "block")]),
        ])
        XCTAssertTrue(blocking.isEmpty)
    }

    // MARK: - HOOK007

    func testHOOK007FlagsMatcherValuesTheEventNeverReports() async {
        let hook = [HookCommand(type: "command", command: "x.sh", timeout: nil)]
        let r = await linter.lintHooks(hookGroups: [
            group("Interrupt", matcher: "User", hook),
            group("PreSkillShellCommand", matcher: "Bash|Zsh", hook),
        ], mcpServerNames: [])
        let found = results(r, .HOOK007)
        XCTAssertEqual(found.count, 2)
        XCTAssertTrue(found.contains { $0.message.contains("\"User\"") && $0.message.contains("never fires") })
        XCTAssertTrue(found.contains { $0.message.contains("\"Zsh\"") && $0.message.contains("that part never matches") })
    }

    func testHOOK007QuietForValidMatchers() async {
        let hook = [HookCommand(type: "command", command: "x.sh", timeout: nil)]
        let r = await linter.lintHooks(hookGroups: [
            group("Interrupt", matcher: "user|system", hook),
            group("Interrupt", matcher: "*", hook),
            group("PreSkillShellCommand", matcher: "PowerShell", hook),
            group("PreToolUse", matcher: "Zsh", hook),
        ], mcpServerNames: [])
        XCTAssertTrue(results(r, .HOOK007).isEmpty)
    }
}
