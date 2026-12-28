import Foundation
import os
import WebKit

struct EngineEvent: Decodable, Sendable {
    var fraction: Double?
    var downloaded: Int64?
    var total: Int64?
    var speed: Double?
    var eta: Double?
    var processing: Bool?
    /// ffmpeg is still working. Carries no numbers.
    var alive: Bool?
}

struct EngineRequest: Encodable {
    var job = UUID().uuidString
    var action: String
    var url: String?
    var preferences: Preferences?
    var home: String?
    var temp: String?
    var playlistIndex: Int?
    var `extractor`: String?
    var template: String?
}

enum EngineError: LocalizedError {
    case cancelled
    case failed(message: String, log: String)

    var errorDescription: String? {
        switch self {
        case .cancelled: String(localized: "Canceled")
        case .failed(let message, _): message
        }
    }
}

/// Async front of the embedded yt-dlp. Every job gets its own thread because Python blocks.
final class Engine: Sendable {
    static let shared = Engine()

    typealias EventHandler = @Sendable (EngineEvent) -> Void

    private struct Response<Result: Decodable>: Decodable {
        var result: Result?
        var error: String?
        var cancelled: Bool?
        var log: String?
    }

    private static let handlers = OSAllocatedUnfairLock<[String: EventHandler]>(initialState: [:])

    /// The loaded yt-dlp version, available once Python is up.
    let version: Task<String, Error>

    private init() {
        UMTPython.eventHandler = { job, json in
            guard let handler = Self.handlers.withLock({ $0[job] }),
                  let event = try? JSONDecoder().decode(EngineEvent.self, from: Data(json.utf8)) else { return }
            handler(event)
        }
        UMTPython.scriptEvaluator = { code, reply in
            Task { @MainActor in
                do {
                    reply(try await Self.evaluate(code), nil)
                } catch {
                    reply(nil, (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
                        ?? error.localizedDescription)
                }
            }
        }
        version = Task.detached(priority: .userInitiated) {
            try await Self.onThread { try UMTPython.start(withUpdatesDirectory: Storage.updates.path) }
        }
    }

    func run<Result: Decodable>(
        _ request: EngineRequest, onEvent: EventHandler? = nil
    ) async throws -> Result {
        _ = try await version.value
        let payload = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        let job = request.job
        if let onEvent {
            Self.handlers.withLock { $0[job] = onEvent }
        }
        defer {
            Self.handlers.withLock { $0[job] = nil }
            UMTPython.finishJob(job)
        }
        let json = try await withTaskCancellationHandler {
            try await Self.onThread { UMTPython.run(payload) }
        } onCancel: {
            UMTPython.cancelJob(job)
        }
        let response = try JSONDecoder().decode(Response<Result>.self, from: Data(json.utf8))
        if let result = response.result { return result }
        if response.cancelled == true { throw EngineError.cancelled }
        throw EngineError.failed(message: response.error ?? "Unknown error", log: response.log ?? "")
    }

    private static func onThread<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let thread = Thread { continuation.resume(with: Result { try work() }) }
            thread.stackSize = 8 << 20
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    /// Runs yt-dlp's YouTube challenge solver in a throwaway web view: WebKit has a JIT, unlike an
    /// in-app JSContext, and the site's code stays outside this process with no cookies, storage or network.
    @MainActor
    static func evaluate(_ code: String) async throws -> String {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        guard let offline = try await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "offline",
            encodedContentRuleList: #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}}]"#
        ) else { throw CocoaError(.featureUnsupported) }
        configuration.userContentController.add(offline)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        let body = """
        const __out = []; const console = { log: (...a) => __out.push(a.join(" ")) };
        \(code)
        return __out.join("\\n");
        """
        let value = try await webView.callAsyncJavaScript(body, contentWorld: .page)
        return value as? String ?? ""
    }
}
