import Foundation
import Network
import Observation
import Photos
import UIKit
import UniformTypeIdentifiers
import UserNotifications

/// Fast-changing values, kept per task so that progress only redraws its own row.
@MainActor
@Observable
final class LiveProgress {
    var event = EngineEvent()
}

@MainActor
@Observable
final class DownloadStore {
    static let shared = DownloadStore()
    static let maxConcurrent = 3

    private(set) var tasks: [DownloadTask] = []
    private(set) var library: [LibraryItem] = []
    private(set) var progress: [UUID: LiveProgress] = [:]
    private(set) var isExpensiveNetwork = false
    /// A link from the clipboard, a shortcut or the URL scheme that waits for the user's choices.
    var incomingLink: String?
    var preferences: Preferences {
        didSet {
            Storage.save(preferences, as: "preferences")
            if preferences.cellular != oldValue.cellular { networkChanged() }
        }
    }
    var templates: [CommandTemplate] {
        didSet { Storage.save(templates, as: "templates") }
    }

    /// Attempts whose engine job has not returned yet, including canceled ones that are winding down.
    @ObservationIgnored private var attempts: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let background = BackgroundKeeper()
    @ObservationIgnored private let monitor = NWPathMonitor()

    private init() {
        Storage.prepare()
        preferences = Storage.load("preferences") ?? Preferences()
        templates = Storage.load("templates") ?? []
        library = Storage.load("library") ?? []
        tasks = (Storage.load("tasks") ?? []).map { (task: DownloadTask) in
            var task = task
            if task.state.isActive || task.state == .queued { task.state = .canceled }
            return task
        }
        removeOrphanedPartials()
    }

    /// Call once at launch.
    func start() {
        background.register { [weak self] in self?.cancelAll() }
        monitor.pathUpdateHandler = { [weak self] path in
            let isExpensive = path.isExpensive
            Task { @MainActor in
                self?.isExpensiveNetwork = isExpensive
                self?.networkChanged()
            }
        }
        monitor.start(queue: .main)
        _ = Engine.shared
    }

    var isWaitingForWiFi: Bool {
        isWiFiRequired && tasks.contains { $0.state == .queued }
    }

    private var isWiFiRequired: Bool {
        isExpensiveNetwork && !preferences.cellular
    }

    // MARK: Queue

    func add(_ new: [DownloadTask]) {
        tasks.insert(contentsOf: new, at: 0)
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
        changed()
    }

    func cancel(_ id: UUID) {
        guard let index = index(of: id), tasks[index].state.isActive || tasks[index].state == .queued else { return }
        tasks[index].state = .canceled
        attempts[id]?.cancel()
        changed()
    }

    func cancelAll() {
        tasks.map(\.id).forEach(cancel)
    }

    func restart(_ id: UUID) {
        guard let index = index(of: id), tasks[index].state.canRestart else { return }
        tasks[index].state = .queued
        changed()
    }

    func remove(_ id: UUID) {
        cancel(id)
        tasks.removeAll { $0.id == id }
        progress[id] = nil
        if attempts[id] == nil { removePartial(id) }
        changed()
    }

    func removeCompleted() {
        tasks.removeAll { $0.state == .completed }
        changed()
    }

    private func index(of id: UUID) -> Int? {
        tasks.firstIndex { $0.id == id }
    }

    private func changed() {
        Storage.save(tasks.filter { $0.state != .completed && !$0.preferences.privateMode }, as: "tasks")
        startNext()
    }

    private func networkChanged() {
        if isWiFiRequired {
            for index in tasks.indices where tasks[index].state.isActive {
                // The partial files stay, so the download continues once Wi-Fi is back.
                tasks[index].state = .queued
                attempts[tasks[index].id]?.cancel()
            }
        }
        startNext()
    }

    private func startNext() {
        if !isWiFiRequired {
            // Newest links sit on top, so the oldest waiting one is last.
            while attempts.count < Self.maxConcurrent,
                  let next = tasks.last(where: { $0.state == .queued && attempts[$0.id] == nil }) {
                launch(next)
            }
        }
        attempts.isEmpty ? background.end() : background.begin()
    }

    private func launch(_ task: DownloadTask) {
        guard let index = index(of: task.id) else { return }
        let needsInfo = task.info == nil && task.template == nil
        tasks[index].state = needsInfo ? .fetching : .downloading
        progress[task.id] = LiveProgress()
        attempts[task.id] = Task {
            await perform(task)
            attempts[task.id] = nil
            progress[task.id] = nil
            if self.index(of: task.id) == nil { removePartial(task.id) }
            changed()
        }
    }

    private func perform(_ task: DownloadTask) async {
        var task = task
        let id = task.id
        let partial = Storage.partial(for: task.id)
        let cookies = Storage.cookiesFile()
        defer { try? FileManager.default.removeItem(at: cookies) }
        do {
            try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
            let options = try await prepared(task.preferences, cookiesFile: cookies)

            if task.info == nil, task.template == nil {
                let info: MediaInfo = try await Engine.shared.run(EngineRequest(
                    action: "info", url: task.url, preferences: options, playlistIndex: task.playlistIndex))
                task.info = info
                guard let index = index(of: task.id), tasks[index].state == .fetching else { return }
                tasks[index].info = info
                tasks[index].title = info.title ?? task.url
                tasks[index].state = .downloading
            }

            let audioOnly = task.preferences.audioOnly || task.info?.vcodec == "none"
            var jobOptions = options
            jobOptions.audioOnly = audioOnly
            let folder = task.template != nil ? "Command" : audioOnly ? "Audio" : "Video"
            let result: DownloadResult = try await Engine.shared.run(EngineRequest(
                action: task.template == nil ? "download" : "command", url: task.url, preferences: jobOptions,
                home: Storage.documents.appending(path: folder).path, temp: partial.path,
                playlistIndex: task.playlistIndex, extractor: task.info?.extractor_key, template: task.template
            )) { [weak self] event in
                Task { @MainActor in self?.report(event, for: id) }
            }
            await finish(task, files: result.files.map(Storage.relativePath))
        } catch {
            fail(task, with: error)
        }
    }

    private func prepared(_ preferences: Preferences, cookiesFile: URL) async throws -> Preferences {
        var options = preferences
        options.av1Hardware = Preferences.supportsAV1
        options.archiveFile = preferences.useArchive ? Storage.archive.path : ""
        if preferences.useCookies {
            try await Cookies.export(to: cookiesFile)
            options.cookiesFile = cookiesFile.path
            options.userAgent = UserDefaults.standard.string(forKey: "cookieUserAgent") ?? ""
        }
        return options
    }

    private func report(_ event: EngineEvent, for id: UUID) {
        if event.alive != true { progress[id]?.event = event }
        let running = tasks.filter(\.state.isActive)
        guard !running.isEmpty else { return }
        let fractions = running.map { progress[$0.id]?.event.fraction ?? 0 }
        background.update(fraction: fractions.reduce(0, +) / Double(running.count),
                          subtitle: running.count == 1 ? running[0].title : String(localized: "\(running.count) downloads"))
    }

    private func finish(_ task: DownloadTask, files: [String]) async {
        let title = task.info?.title ?? (files.first as NSString?)?.lastPathComponent ?? task.url
        if let index = index(of: task.id) {
            tasks[index].state = .completed
            tasks[index].title = task.preferences.newTitle.isEmpty ? title : task.preferences.newTitle
            tasks[index].files = files
        }
        removePartial(task.id)
        if !task.preferences.privateMode {
            library.insert(contentsOf: files.map { path in
                LibraryItem(title: task.preferences.newTitle.isEmpty ? title : task.preferences.newTitle,
                            author: task.info?.author ?? "", url: task.info?.webpage_url ?? task.url,
                            thumbnail: task.info?.thumbnail, path: path, source: task.info?.extractor_key ?? "")
            }, at: 0)
            saveLibrary()
        }
        if task.preferences.saveToPhotos {
            var isSaved = true
            for path in files {
                let file = Storage.documents.appending(path: path)
                // Photos takes no audio files.
                guard UTType(filenameExtension: file.pathExtension)?.conforms(to: .audio) != true else { continue }
                do { try await PhotoSaver.save(file) } catch { isSaved = false }
            }
            if !isSaved, let index = index(of: task.id) {
                tasks[index].warning = String(localized: "Photos cannot store this file, or access was denied.")
            }
        }
        notify(title: String(localized: "Download complete"), body: title)
    }

    private func fail(_ task: DownloadTask, with error: Error) {
        guard let index = index(of: task.id), tasks[index].state.isActive else { return }
        switch error {
        case EngineError.cancelled:
            tasks[index].state = .canceled
        case EngineError.failed(let message, let log):
            tasks[index].state = .failed(message: message, log: log)
            notify(title: String(localized: "Download failed"), body: task.info?.title ?? task.url)
        default:
            tasks[index].state = .failed(message: error.localizedDescription, log: "")
            notify(title: String(localized: "Download failed"), body: task.info?.title ?? task.url)
        }
    }

    private func notify(title: String, body: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    private func removePartial(_ id: UUID) {
        try? FileManager.default.removeItem(at: Storage.partial(for: id))
    }

    private func removeOrphanedPartials() {
        let known = Set(tasks.map(\.id.uuidString))
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Storage.partials.path)) ?? []
        for name in names where !known.contains(name) {
            try? FileManager.default.removeItem(at: Storage.partials.appending(path: name))
        }
    }

    // MARK: One-off engine calls

    func info(for url: String) async throws -> MediaInfo {
        try await query("info", url: url)
    }

    func playlist(for url: String) async throws -> PlaylistInfo {
        try await query("playlist", url: url)
    }

    private func query<T: Decodable>(_ action: String, url: String) async throws -> T {
        let cookies = Storage.cookiesFile()
        defer { try? FileManager.default.removeItem(at: cookies) }
        return try await Engine.shared.run(EngineRequest(
            action: action, url: url, preferences: prepared(preferences, cookiesFile: cookies)))
    }

    // MARK: Library

    func delete(_ items: Set<LibraryItem.ID>, withFiles: Bool) {
        if withFiles {
            for item in library where items.contains(item.id) {
                try? FileManager.default.removeItem(at: item.file)
            }
        }
        library.removeAll { items.contains($0.id) }
        saveLibrary()
    }

    private func saveLibrary() {
        Storage.save(library, as: "library")
    }
}

enum PhotoSaver {
    static func canSave(_ file: URL) -> Bool {
        UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(file.path)
    }

    static func save(_ file: URL) async throws {
        guard canSave(file) else { throw CocoaError(.fileReadUnsupportedScheme) }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: file)
        }
    }
}
