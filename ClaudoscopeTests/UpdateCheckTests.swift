import XCTest
@testable import Claudoscope

/// The update check asks the GitHub API first and falls back to the releases
/// page only when that fails (403 once the per-IP rate limit is used up).
final class UpdateCheckTests: XCTestCase {
    private final class StubProtocol: URLProtocol {
        nonisolated(unsafe) static var handler: ((URLRequest) -> (status: Int, finalURL: URL, body: String)?)!
        nonisolated(unsafe) static var hosts: [String] = []

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            Self.hosts.append(request.url!.host!)
            guard let reply = Self.handler(request) else {
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
            let response = HTTPURLResponse(url: reply.finalURL, statusCode: reply.status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private let api = "api.github.com"
    private let releases = "https://github.com/cordwainersmith/Claudoscope/releases"

    private func service(api apiReply: (Int, String)?, page: (Int, String)?) -> UpdateService {
        StubProtocol.hosts = []
        StubProtocol.handler = { request in
            if request.url!.host == "api.github.com" {
                return apiReply.map { ($0.0, request.url!, $0.1) }
            }
            return page.map { ($0.0, URL(string: $0.1)!, "") }
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return UpdateService(session: URLSession(configuration: config))
    }

    func testApiSuccessNeverTouchesTheFallback() async throws {
        let s = service(api: (200, #"{"tag_name":"v9.1.0","body":"notes"}"#), page: (200, "\(releases)/tag/v8.0.0"))
        let release = try await s.fetchLatestRelease()
        XCTAssertEqual(release, .init(tagName: "v9.1.0", notes: "notes"))
        XCTAssertEqual(StubProtocol.hosts, [api])
    }

    func testRateLimitedApiFallsBackToReleasesPage() async throws {
        for reply in [(403, "{}"), (429, "{}"), (500, ""), (200, "not json"), (200, "{}")] {
            let release = try await service(api: reply, page: (200, "\(releases)/tag/v9.1.0")).fetchLatestRelease()
            XCTAssertEqual(release, .init(tagName: "v9.1.0", notes: nil), "\(reply)")
        }
        let offline = try await service(api: nil, page: (200, "\(releases)/tag/v9.1.0")).fetchLatestRelease()
        XCTAssertEqual(offline.tagName, "v9.1.0")
    }

    func testBothFailingReportsTheApiError() async {
        for page: (Int, String)? in [nil, (404, "\(releases)/latest"), (200, "\(releases)"), (200, "https://github.com/login")] {
            do {
                _ = try await service(api: (403, "{}"), page: page).fetchLatestRelease()
                XCTFail("expected an error")
            } catch {
                XCTAssertEqual(error.localizedDescription, "GitHub API returned an error")
            }
        }
    }

    @MainActor
    func testCheckFindsAnUpdateThroughEitherSource() async {
        for reply in [(200, #"{"tag_name":"v9999.0.0","body":"n"}"#), (403, "{}")] {
            let s = service(api: reply, page: (200, "\(releases)/tag/v9999.0.0"))
            await s.checkForUpdates()
            XCTAssertNil(s.error)
            XCTAssertEqual(s.updateAvailable?.version, "9999.0.0")
            XCTAssertEqual(s.updateAvailable?.downloadURL.absoluteString,
                           "https://dl.claudoscope.com/v9999.0.0/Claudoscope.dmg?type=update")
        }
    }

    @MainActor
    func testCheckOffersNothingForAnOlderReleaseAndShowsFailures() async {
        let older = service(api: (403, "{}"), page: (200, "\(releases)/tag/v0.0.0"))
        await older.checkForUpdates()
        XCTAssertNil(older.updateAvailable)
        XCTAssertNil(older.error)

        let failing = service(api: (403, "{}"), page: nil)
        await failing.checkForUpdates()
        XCTAssertNil(failing.updateAvailable)
        XCTAssertEqual(failing.error, "GitHub API returned an error")
    }

    func testReleaseTagIsStrict() {
        func tag(_ s: String) -> String? { UpdateService.releaseTag(fromReleasePage: URL(string: s)!) }
        XCTAssertEqual(tag("\(releases)/tag/v1.5.0"), "v1.5.0")
        XCTAssertNil(tag("\(releases)/tag/v1.5.0-beta"))
        XCTAssertNil(tag("\(releases)/tag/v1.5.0/../x"))
        XCTAssertNil(tag("https://evil.example/cordwainersmith/Claudoscope/releases/tag/v1.5.0"))
        XCTAssertNil(tag("https://github.com/other/Claudoscope/releases/tag/v1.5.0"))
    }
}
