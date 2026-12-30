import XCTest
@testable import Claudoscope

final class StreamingLineReaderTests: XCTestCase {
    private var url: URL!

    override func setUp() {
        super.setUp()
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("StreamingLineReaderTests-\(UUID().uuidString).jsonl")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url)
        super.tearDown()
    }

    private func lines(_ data: Data, chunkSize: Int) throws -> [String] {
        try data.write(to: url)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return Array(StreamingLineReader(fileHandle: handle, chunkSize: chunkSize))
    }

    /// Lines end inside chunks, exactly at their edge, and span several of them.
    func testLinesAreTheSameForEveryChunkSize() throws {
        let expected = ["first", "", "ä second line that spans many chunks", "", "", "last"]
        for terminator in ["\n", ""] {
            let data = Data((expected.joined(separator: "\n") + terminator).utf8)
            for chunkSize in 1...data.count + 1 {
                XCTAssertEqual(try lines(data, chunkSize: chunkSize), expected, "chunk size \(chunkSize)")
            }
        }
    }

    func testLineThatIsNotUTF8IsSkipped() throws {
        let data = Data("before\n".utf8) + [0xFF, 0xFE, 0x0A] + Data("after\n".utf8) + [0xFF]
        for chunkSize in 1...data.count {
            XCTAssertEqual(try lines(data, chunkSize: chunkSize), ["before", "after"], "chunk size \(chunkSize)")
        }
    }

    func testEmptyFileHasNoLines() throws {
        XCTAssertEqual(try lines(Data(), chunkSize: 4), [])
    }
}
