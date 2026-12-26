import XCTest
@testable import StreamCore

final class StreamLinkTests: XCTestCase {
    let sample = "0123456789abcdef0123456789abcdef01234567"

    func testAceIDAndSchemeNormalize() throws {
        XCTAssertEqual(try StreamLink.parse(" \(sample.uppercased())\n"), .ace(sample))
        XCTAssertEqual(try StreamLink.parse("AcEStReAm://\(sample.uppercased())"), .ace(sample))
    }

    func testInvalidAceIDAndEmpty() {
        for input in ["", "acestream://abc", "acestream://\(sample)?x=y", String(repeating: "g", count: 40)] {
            XCTAssertThrowsError(try StreamLink.parse(input))
        }
    }

    func testMissingEngineNeverFabricatesStream() throws {
        let link = try StreamLink.parse(sample)
        XCTAssertThrowsError(try link.resolve(engineAddress: "", format: .automatic, directIsLive: true)) {
            XCTAssertEqual($0 as? StreamLink.Problem, .engineRequired)
        }
    }

    func testAceResolution() throws {
        let stream = try StreamLink.parse(sample).resolve(
            engineAddress: "http://192.168.1.50:6878/", format: .mp4, directIsLive: false
        )
        XCTAssertEqual(stream.url.absoluteString, "http://192.168.1.50:6878/ace/manifest.m3u8?content_id=\(sample)")
        XCTAssertEqual(stream.format, .hls)
        XCTAssertTrue(stream.isLive)
        XCTAssertTrue(stream.isAce)
        XCTAssertTrue(stream.canChromecast)
    }

    func testDirectURLNeedsNoEngineAndPreservesQuery() throws {
        let raw = "https://example.test/video.m3u8?key=a%2Bb"
        let stream = try StreamLink.parse(raw).resolve(engineAddress: "", format: .automatic, directIsLive: false)
        XCTAssertEqual(stream.url.absoluteString, raw)
        XCTAssertEqual(stream.format, .hls)
        XCTAssertFalse(stream.isAce)
        XCTAssertFalse(stream.isLive)
    }

    func testMP4AndExtensionlessFormat() throws {
        let mp4 = try StreamLink.parse("https://example.test/a.MP4").resolve(engineAddress: "", format: .automatic, directIsLive: true)
        XCTAssertEqual(mp4.format, .mp4)
        XCTAssertFalse(mp4.isLive)
        let hls = try StreamLink.parse("https://example.test/live").resolve(engineAddress: "", format: .hls, directIsLive: true)
        XCTAssertTrue(hls.isLive)
    }

    func testInvalidEngineAndUnsupportedURL() {
        for engine in ["ftp://example.test", "https://example.test/path", "http://example.test?x=y", "http://user:pass@example.test", "http://example.test:0"] {
            XCTAssertThrowsError(try StreamLink.validateEngine(engine))
        }
        for input in ["file:///tmp/a.mp4", "https://user:pass@example.test/a.mp4", "https://"] {
            XCTAssertThrowsError(try StreamLink.parse(input))
        }
    }

    func testCastCannotUseLoopbackAddress() throws {
        for host in ["localhost", "127.0.0.1", "[::1]", "0.0.0.0"] {
            let stream = try StreamLink.parse("http://\(host):6878/test.m3u8").resolve(engineAddress: "", format: .hls, directIsLive: true)
            XCTAssertFalse(stream.canChromecast)
        }
    }

    func testSavedStreamRoundTrip() throws {
        let stream = try StreamLink.parse("https://example.test/demo.mp4").resolve(engineAddress: "", format: .automatic, directIsLive: true, title: "Test")
        let saved = SavedStream(stream)
        let restored = try JSONDecoder().decode(SavedStream.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(saved, restored)
    }
}
