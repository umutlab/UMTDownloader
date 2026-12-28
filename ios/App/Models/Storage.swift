import Foundation

enum Storage {
    static let documents = URL.documentsDirectory
    static let updates = URL.applicationSupportDirectory.appending(path: "yt-dlp")
    static let archive = URL.applicationSupportDirectory.appending(path: "archive.txt")
    static let partials = URL.cachesDirectory.appending(path: "Partial")

    static func partial(for task: UUID) -> URL {
        partials.appending(path: task.uuidString)
    }

    /// Cookie files sit outside the job folders, so the launch cleanup removes any that a killed app left.
    static func cookiesFile() -> URL {
        partials.appending(path: "\(UUID().uuidString).txt")
    }

    static func prepare() {
        let manager = FileManager.default
        for url in [URL.applicationSupportDirectory, partials] {
            try? manager.createDirectory(at: url, withIntermediateDirectories: true)
        }
        // Downloads can be fetched again, so keep them out of iCloud backups.
        var folder = documents
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }

    /// The app container moves between updates, so only paths relative to Documents are stored.
    static func relativePath(of path: String) -> String {
        let base = documents.resolvingSymlinksInPath().path + "/"
        let full = URL(filePath: path).resolvingSymlinksInPath().path
        return full.hasPrefix(base) ? String(full.dropFirst(base.count)) : path
    }

    static func load<T: Decodable>(_ name: String, as type: T.Type = T.self) -> T? {
        guard let data = try? Data(contentsOf: file(name)) else { return nil }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            // Keep the unreadable file for recovery instead of overwriting it on the next save.
            try? FileManager.default.moveItem(at: file(name), to: file("\(name)-\(UUID().uuidString)"))
            return nil
        }
    }

    static func save(_ value: some Encodable, as name: String) {
        do {
            try JSONEncoder().encode(value).write(
                to: file(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            NSLog("Could not save %@: %@", name, error.localizedDescription)
        }
    }

    private static func file(_ name: String) -> URL {
        URL.applicationSupportDirectory.appending(path: "\(name).json")
    }
}
