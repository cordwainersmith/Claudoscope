import XCTest
@testable import Claudoscope

/// Changes for Claude Code 2.1.349-2.1.358: CMD008, CFG037, MCP parameter
/// rules, and the connector-downloads folder.
final class CC2135xTests: XCTestCase {
    var tempDir: URL!

    override func setUp() async throws {
        try await super.setUp()
        tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("CC2135xTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
        try await super.tearDown()
    }

    private var managedURL: URL { tempDir.appendingPathComponent("managed-settings.json") }
    private var projectRoot: URL { tempDir.appendingPathComponent("project") }
    private var linter: ConfigLinterService { ConfigLinterService(managedSettingsURL: managedURL) }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func writeJSON(_ obj: [String: Any], to url: URL) throws {
        try write(String(decoding: JSONSerialization.data(withJSONObject: obj), as: UTF8.self), to: url)
    }

    // MARK: - CMD008

    private func memoryFindings(_ content: String) async throws -> [LintResult] {
        try write(content, to: tempDir.appendingPathComponent("projects/-Users-x-my-app-v2/memory/MEMORY.md"))
        return await linter.lintMemoryIndex(projectRoot: "/Users/x/my_app.v2", globalClaudeDir: tempDir)
    }

    func testCMD008FiresOverLineOrByteLimit() async throws {
        let long = try await memoryFindings(Array(repeating: "- x", count: 201).joined(separator: "\n"))
        XCTAssertEqual(long.map(\.checkId), [.CMD008])
        XCTAssertTrue(long[0].message.contains("201 lines"))
        let wide = try await memoryFindings(String(repeating: "x", count: 25_001))
        XCTAssertEqual(wide.count, 1)
    }

    func testCMD008QuietAtLimitOrWithoutFile() async throws {
        let atLimit = try await memoryFindings(Array(repeating: "- x", count: 200).joined(separator: "\n") + "\n")
        XCTAssertTrue(atLimit.isEmpty)
        let missing = await linter.lintMemoryIndex(projectRoot: "/Users/x/other", globalClaudeDir: tempDir)
        XCTAssertTrue(missing.isEmpty)
    }

    func testCMD008IsWiredIntoLint() async throws {
        let dir = String(projectRoot.path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        try write(String(repeating: "- x\n", count: 300), to: tempDir.appendingPathComponent("projects/\(dir)/memory/MEMORY.md"))
        let results = await linter.lint(projectRoot: projectRoot.path, globalClaudeDir: tempDir)
        XCTAssertEqual(results.filter { $0.checkId == .CMD008 }.count, 1)
    }

    // MARK: - CFG037

    func testCFG037FlagsTrailingSpacesInEveryScope() async throws {
        let bad: [String: Any] = ["sandbox": ["filesystem": ["allowRead": ["~/data ", "~/ok"], "allowWrite": ["/tmp/out "]]]]
        try writeJSON(bad, to: tempDir.appendingPathComponent("settings.json"))
        try writeJSON(bad, to: managedURL)
        try writeJSON(bad, to: projectRoot.appendingPathComponent(".claude/settings.json"))
        let found = await linter.lintConfig(globalClaudeDir: tempDir, projectRoot: projectRoot).filter { $0.checkId == .CFG037 }
        XCTAssertEqual(found.count, 6)
        XCTAssertEqual(Set(found.compactMap(\.displayPath)), ["settings.json", "managed-settings.json", ".claude/settings.json"])
    }

    func testCFG037QuietForCleanAndInnerSpaces() async throws {
        try writeJSON(["sandbox": ["filesystem": ["allowRead": ["~/My Files"], "denyRead": ["~/x "]]]],
                      to: tempDir.appendingPathComponent("settings.json"))
        let found = await linter.lintConfig(globalClaudeDir: tempDir, projectRoot: nil)
        XCTAssertFalse(found.contains { $0.checkId == .CFG037 })
    }

    // MARK: - MCP parameter rules (2.1.352)

    func testMcpParameterRulesAreAccepted() async throws {
        let rule = "mcp__github__create_pull_request(repo:acme*)"
        try writeJSON(["permissions": ["deny": [rule], "ask": [rule]]], to: tempDir.appendingPathComponent("settings.json"))
        let servers: Set<String> = ["github", "github_enterprise"]
        let mcp = await linter.lintMcpPermissionRules(globalClaudeDir: tempDir, projectRoot: nil, mcpServerNames: servers)
        XCTAssertTrue(mcp.isEmpty)
        let config = await linter.lintConfig(globalClaudeDir: tempDir, projectRoot: nil)
        XCTAssertFalse(config.contains { $0.message.contains(rule) })
    }

    // MARK: - CFG038

    func testSkippedMcpParameterRules() {
        let reason = ConfigLinterService.skippedMcpParameterRuleReason
        XCTAssertNil(reason("mcp__github__create_pull_request(repo:acme*)", false))
        XCTAssertNil(reason("mcp__github__create_issue", true))
        XCTAssertNil(reason("mcp__github__*", false))
        XCTAssertNil(reason("Bash(ls:*)", true))
        XCTAssertNotNil(reason("mcp__github(repo:x)", false))
        XCTAssertNotNil(reason("mcp__github__*(repo:x)", false))
        XCTAssertNotNil(reason("mcp__github__create_issue(x)", false))
        XCTAssertNotNil(reason("mcp__github__create_issue(repo:x)", true))
    }

    func testCFG038ReadsUserProjectAndManaged() async throws {
        let rules: [String: Any] = ["permissions": ["deny": ["mcp__github(repo:x)"], "allow": ["mcp__github__get(repo:x)"]]]
        try writeJSON(rules, to: tempDir.appendingPathComponent("settings.json"))
        try writeJSON(rules, to: managedURL)
        try writeJSON(rules, to: projectRoot.appendingPathComponent(".claude/settings.json"))
        let found = await linter.lintMcpPermissionRules(globalClaudeDir: tempDir, projectRoot: projectRoot, mcpServerNames: [])
        XCTAssertEqual(found.filter { $0.checkId == .CFG038 && $0.severity == .error }.count, 3)
        XCTAssertEqual(found.filter { $0.checkId == .CFG038 && $0.severity == .warning }.count, 3)
    }

    // MARK: - connector-downloads (2.1.354)

    func testScannerSkipsConnectorDownloads() async throws {
        let rec = #"{"type":"user","uuid":"u1","sessionId":"s1","timestamp":"2026-12-24T10:00:00.000Z","message":{"role":"user","content":"hi"}}"#
        try write(rec, to: tempDir.appendingPathComponent("projects/-Users-x-app/s1.jsonl"))
        try write(rec, to: tempDir.appendingPathComponent("projects/connector-downloads/export.jsonl"))
        let scanner = ProjectScanner(claudeDir: tempDir, parser: SessionParser(), pricingTable: PricingTables.anthropic)
        let (projects, _) = await scanner.scan()
        XCTAssertEqual(projects.map(\.id), ["-Users-x-app"])
    }
}
