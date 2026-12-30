import XCTest
@testable import Claudoscope

@MainActor
final class SessionDeletedDuringParseTests: XCTestCase {
    /// The transcript is a pipe, so its parse cannot end before the test has
    /// deleted the session and written the line.
    func testDeletedSessionStaysGone() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projectId = "-deleted-during-parse"
        let project = root.appendingPathComponent("projects/\(projectId)")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = project.appendingPathComponent("session.jsonl")
        XCTAssertEqual(mkfifo(url.path, 0o600), 0)

        let store = SessionStore()
        let update = Task { await store.handleFileChange(.sessionUpdated(url)) }
        // Without a reader this fails, so once it opens the parse is running.
        let deadline = Date().addingTimeInterval(10)
        var pipe = open(url.path, O_WRONLY | O_NONBLOCK)
        while pipe == -1, Date() < deadline {
            await Task.yield()
            pipe = open(url.path, O_WRONLY | O_NONBLOCK)
        }
        guard pipe != -1 else { return XCTFail("The parse never opened the transcript") }

        try FileManager.default.removeItem(at: url)
        await store.handleFileChange(.sessionDeleted(url))
        let line = #"{"type":"user","uuid":"u1","timestamp":"2026-01-01T10:00:00.000Z","message":{"role":"user","content":"hello"}}"#
        let writer = FileHandle(fileDescriptor: pipe)
        try writer.write(contentsOf: Data((line + "\n").utf8))
        try writer.close()
        await update.value

        XCTAssertNil(store.sessionsByProject[projectId])
    }
}
