import XCTest
@testable import UMTDownloader

final class AppTests: XCTestCase {
    func testLinksAreFoundInSharedText() {
        XCTAssertEqual(Links.first(in: "Look: https://example.com/a?b=1 !"), "https://example.com/a?b=1")
        XCTAssertNil(Links.first(in: "file:///etc/passwd"))
        XCTAssertNil(Links.first(in: "nothing here"))
    }

    func testURLSchemeAcceptsOnlyWebLinks() throws {
        let good = try XCTUnwrap(URL(string: "umtdownloader://download?url=https%3A%2F%2Fexample.com%2Fv"))
        XCTAssertEqual(Links.shared(from: good), "https://example.com/v")
        let bad = try XCTUnwrap(URL(string: "umtdownloader://download?url=file%3A%2F%2F%2Fetc%2Fpasswd"))
        XCTAssertNil(Links.shared(from: bad))
    }

    func testPreferencesSurviveMissingKeys() throws {
        let decoded = try JSONDecoder().decode(Preferences.self, from: Data(#"{"resolution":"720"}"#.utf8))
        var expected = Preferences()
        expected.resolution = "720"
        XCTAssertEqual(decoded, expected)

        expected.clips = [Clip(start: 1, end: 2)]
        expected.useCookies = true
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(expected)), expected)
    }

    func testCookieExport() throws {
        func cookie(_ value: String) throws -> HTTPCookie {
            try XCTUnwrap(HTTPCookie(properties: [
                .domain: ".example.com", .path: "/", .name: "a", .value: value, .secure: "TRUE",
            ]))
        }
        XCTAssertEqual(
            Cookies.netscape([try cookie("b")]),
            "# Netscape HTTP Cookie File\n.example.com\tTRUE\t/\tTRUE\t0\ta\tb\n")
        XCTAssertFalse(Cookies.netscape([try cookie("b\tc")]).contains("\tc"))
    }

    func testRelativePaths() {
        let file = URL.documentsDirectory.appending(path: "Video/a b.mp4")
        XCTAssertEqual(Storage.relativePath(of: file.path), "Video/a b.mp4")
    }

    func testEngineStarts() async throws {
        let version = try await Engine.shared.version.value
        XCTAssertTrue(version.hasPrefix("20"), version)
    }

    func testScriptsRunInWebKit() async throws {
        let output = try await Engine.evaluate("var x = [1, 2]; console.log(JSON.stringify(x));")
        XCTAssertEqual(output, "[1,2]")
    }

    func testEngineRejectsOtherSchemes() async {
        do {
            let _: MediaInfo = try await Engine.shared.run(
                EngineRequest(action: "info", url: "file:///etc/passwd", preferences: Preferences()))
            XCTFail("Expected an error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("http"), error.localizedDescription)
        }
    }

    /// CI serves a small encrypted HLS stream: this covers sockets, AES, ffmpeg and progress events.
    func testDownloadsAndConverts() async throws {
        guard let address = ProcessInfo.processInfo.environment["MEDIA_URL"] else { throw XCTSkip("No MEDIA_URL") }
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }

        for format in ["", "m4a", "mp3"] {
            var preferences = Preferences()
            preferences.audioOnly = !format.isEmpty
            preferences.convertAudio = format
            preferences.embedMetadata = false
            let result: DownloadResult = try await Engine.shared.run(EngineRequest(
                action: "download", url: address, preferences: preferences,
                home: home.path, temp: home.appending(path: "temp").path))
            let file = try XCTUnwrap(result.files.first)
            XCTAssertEqual(URL(filePath: file).pathExtension, format.isEmpty ? "mp4" : format)
            let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: file)[.size] as? Int)
            XCTAssertGreaterThan(size, 1000)
        }
    }

    /// ffmpeg opens the playlist and its segments itself, so this proves its certificate setup.
    func testClipOverHTTPS() async throws {
        guard ProcessInfo.processInfo.environment["MEDIA_URL"] != nil else { throw XCTSkip("Offline") }
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        var preferences = Preferences()
        preferences.clips = [Clip(start: 0, end: 3)]
        let result: DownloadResult = try await Engine.shared.run(EngineRequest(
            action: "download",
            url: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_4x3/gear1/prog_index.m3u8",
            preferences: preferences, home: home.path, temp: home.appending(path: "temp").path))
        XCTAssertEqual(result.files.count, 1)
    }

    func testCancellation() async throws {
        _ = try await Engine.shared.version.value
        let job = Task {
            let _: MediaInfo = try await Engine.shared.run(
                EngineRequest(action: "info", url: "http://127.0.0.1:9/", preferences: Preferences()))
        }
        job.cancel()
        let result = await job.result
        guard case .failure(EngineError.cancelled) = result else { return XCTFail("\(result)") }
    }
}
