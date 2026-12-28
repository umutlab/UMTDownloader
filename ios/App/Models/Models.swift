import Foundation

struct MediaFormat: Codable, Hashable, Identifiable {
    var format_id: String
    var format_note: String?
    var ext: String?
    var vcodec: String?
    var acodec: String?
    var width: Double?
    var height: Double?
    var fps: Double?
    var tbr: Double?
    var filesize: Double?
    var filesize_approx: Double?

    var id: String { format_id }
    var hasVideo: Bool { vcodec != nil && vcodec != "none" }
    var hasAudio: Bool { acodec != nil && acodec != "none" }
    var size: Double? { filesize ?? filesize_approx }

    var summary: String {
        [
            hasVideo ? height.map { "\(Int($0))p" + (fps.map { $0 > 30 ? "\(Int($0))" : "" } ?? "") } : nil,
            hasVideo ? vcodec?.components(separatedBy: ".").first : nil,
            hasAudio ? acodec?.components(separatedBy: ".").first : nil,
            tbr.map { "\(Int($0)) kbps" },
            size.map { Int64($0).formatted(.byteCount(style: .file)) },
        ].compactMap { $0 }.joined(separator: " · ")
    }
}

struct MediaInfo: Codable, Hashable {
    var id: String?
    var title: String?
    var uploader: String?
    var channel: String?
    var duration: Double?
    var thumbnail: String?
    var webpage_url: String?
    var extractor_key: String?
    var vcodec: String?
    var formats: [MediaFormat]?

    var author: String { uploader ?? channel ?? "" }
}

struct PlaylistInfo: Decodable {
    struct Entry: Decodable, Identifiable {
        var index: Int
        var title: String
        var duration: Double?
        var uploader: String?
        var thumbnail: String?
        var id: Int { index }
    }

    var title: String
    var entries: [Entry]
}

struct DownloadResult: Decodable {
    var files: [String]
}

struct UpdateResult: Decodable {
    var version: String
    var installed: Bool
}

struct CommandTemplate: Codable, Identifiable, Hashable {
    var id = UUID()
    var name = ""
    var options = ""
}

struct DownloadTask: Codable, Identifiable {
    enum State: Codable, Equatable {
        case queued, fetching, downloading, completed, canceled
        case failed(message: String, log: String)

        var isActive: Bool { self == .fetching || self == .downloading }
        var canRestart: Bool {
            switch self {
            case .canceled, .failed: true
            default: false
            }
        }
    }

    var id = UUID()
    var url: String
    var title: String
    var preferences: Preferences
    var playlistIndex: Int?
    /// yt-dlp options that replace the preferences.
    var template: String?
    var info: MediaInfo?
    var state = State.queued
    var files: [String] = []
    /// Something the user should know about a completed download.
    var warning: String?
}

struct LibraryItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var author: String
    var url: String
    var thumbnail: String?
    /// Relative to Documents.
    var path: String
    var source: String
    var date = Date()

    var file: URL { URL.documentsDirectory.appending(path: path) }
    var exists: Bool { FileManager.default.fileExists(atPath: file.path) }
}

enum Links {
    /// Finds the first web link in pasted or shared text.
    static func first(in text: String) -> String? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        for match in detector?.matches(in: text, range: range) ?? [] {
            if let url = match.url, isWeb(url) { return url.absoluteString }
        }
        return nil
    }

    static func isWeb(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased()) && url.host()?.isEmpty == false
    }

    /// Reads `umtdownloader://download?url=…`.
    static func shared(from url: URL) -> String? {
        guard url.scheme == "umtdownloader",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let value = items.first(where: { $0.name == "url" })?.value else { return nil }
        return first(in: value)
    }
}
