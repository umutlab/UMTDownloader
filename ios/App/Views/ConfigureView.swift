import SwiftUI

struct ConfigureView: View {
    enum Kind: String, CaseIterable {
        case video, audio, playlist, command
    }

    @Environment(DownloadStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("lastKind") private var kind = Kind.video
    @AppStorage("lastTemplate") private var templateID = ""
    @State private var info: MediaInfo?
    @State private var playlist: PlaylistInfo?
    @State private var selection: Set<Int> = []
    @State private var isAudioPlaylist = false
    @State private var loading: Task<Void, Never>?
    @State private var failure: String?
    let url: String

    init(url: String) {
        self.url = url
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(url).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    Picker("Type", selection: $kind) {
                        Text("Video").tag(Kind.video)
                        Text("Audio").tag(Kind.audio)
                        Text("Playlist").tag(Kind.playlist)
                        Text("Command").tag(Kind.command)
                    }
                    .pickerStyle(.segmented)
                }
                switch kind {
                case .video: single { VideoOptions() }
                case .audio: single { AudioOptions() }
                case .playlist: playlistSections
                case .command: commandSection
                }
                if let failure {
                    Section { Text(failure).foregroundStyle(.red).textSelection(.enabled) }
                }
            }
            .navigationTitle("Download")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Download", action: download).disabled(!canDownload)
                }
            }
            .navigationDestination(item: $info) { info in
                FormatPickerView(url: url, info: info, isAudio: kind == .audio) { dismiss() }
            }
            .onChange(of: kind) { stopLoading() }
            .onDisappear { stopLoading() }
        }
    }

    private func single(@ViewBuilder options: () -> some View) -> some View {
        Group {
            Section { options() }
            Section {
                loadButton("Choose format, clip or title") {
                    info = try await store.info(for: url)
                }
            }
        }
    }

    @ViewBuilder private var playlistSections: some View {
        Section {
            Toggle("Audio only", isOn: $isAudioPlaylist)
            loadButton("Load playlist") {
                let loaded = try await store.playlist(for: url)
                playlist = loaded
                selection = Set(loaded.entries.map(\.index))
                if loaded.entries.isEmpty { failure = String(localized: "This link is not a playlist.") }
            }
        }
        if let playlist, !playlist.entries.isEmpty {
            Section(playlist.title) {
                Button(selection.isEmpty ? "Select all" : "Select none") {
                    selection = selection.isEmpty ? Set(playlist.entries.map(\.index)) : []
                }
                ForEach(playlist.entries) { entry in
                    Toggle(isOn: Binding(
                        get: { selection.contains(entry.index) },
                        set: { if $0 { selection.insert(entry.index) } else { selection.remove(entry.index) } }
                    )) {
                        VStack(alignment: .leading) {
                            Text(entry.title).lineLimit(2)
                            if let duration = entry.duration {
                                Text(formatDuration(duration)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var commandSection: some View {
        Section {
            if store.templates.isEmpty {
                Text("Add a command template in Settings first.").foregroundStyle(.secondary)
            } else {
                Picker("Template", selection: $templateID) {
                    Text("None").tag("")
                    ForEach(store.templates) { Text($0.name).tag($0.id.uuidString) }
                }
                if let template { Text(template.options).font(.footnote.monospaced()) }
            }
        }
    }

    private func loadButton(
        _ title: LocalizedStringKey, action: @escaping @MainActor () async throws -> Void
    ) -> some View {
        Button {
            failure = nil
            loading = Task {
                do {
                    try await action()
                } catch EngineError.cancelled {
                } catch {
                    if !Task.isCancelled { failure = error.localizedDescription }
                }
                if !Task.isCancelled { loading = nil }
            }
        } label: {
            HStack {
                Text(title)
                Spacer()
                if loading != nil { ProgressView() }
            }
        }
        .disabled(loading != nil)
    }

    private func stopLoading() {
        loading?.cancel()
        loading = nil
        failure = nil
    }

    private var template: CommandTemplate? {
        store.templates.first { $0.id.uuidString == templateID }
    }

    private var canDownload: Bool {
        switch kind {
        case .video, .audio: true
        case .playlist: playlist != nil && !selection.isEmpty
        case .command: template != nil
        }
    }

    private func download() {
        var preferences = store.preferences
        switch kind {
        case .video, .audio:
            preferences.audioOnly = kind == .audio
            store.add([DownloadTask(url: url, title: url, preferences: preferences)])
        case .playlist:
            preferences.audioOnly = isAudioPlaylist
            // The queue takes the last task first, so this keeps the playlist order.
            store.add((playlist?.entries ?? []).filter { selection.contains($0.index) }.reversed().map {
                DownloadTask(url: url, title: $0.title, preferences: preferences, playlistIndex: $0.index)
            })
        case .command:
            guard let template else { return }
            store.add([DownloadTask(
                url: url, title: "\(template.name): \(url)", preferences: preferences, template: template.options)])
        }
        dismiss()
    }
}

struct FormatPickerView: View {
    @Environment(DownloadStore.self) private var store
    @State private var video: String?
    @State private var audio: String?
    @State private var title = ""
    @State private var isClipped = false
    @State private var clip = Clip()
    @State private var splitChapters = false
    let url: String
    let info: MediaInfo
    let isAudio: Bool
    let done: () -> Void

    var body: some View {
        Form {
            Section {
                HStack {
                    Thumbnail(address: info.thumbnail)
                    VStack(alignment: .leading) {
                        Text(info.title ?? url).font(.headline).lineLimit(2)
                        Text(info.author).font(.caption).foregroundStyle(.secondary)
                    }
                }
                TextField("New title", text: $title)
            }
            Section {
                Toggle("Download a part", isOn: $isClipped)
                if isClipped {
                    TimeField(title: "Start", seconds: $clip.start)
                    TimeField(title: "End", seconds: $clip.end)
                }
                Toggle("Split by chapters", isOn: $splitChapters)
            } footer: {
                if isClipped, !isClipValid { Text("The end must come after the start.").foregroundStyle(.red) }
            }
            if !isAudio {
                formats("Video", formats: all.filter(\.hasVideo), selection: $video)
            }
            formats("Audio", formats: all.filter { $0.hasAudio && !$0.hasVideo }, selection: $audio)
        }
        .navigationTitle("Format")
        .toolbar {
            Button("Download", action: download).disabled(isClipped && !isClipValid)
        }
        .onAppear { if clip.end == 0 { clip.end = Int(info.duration ?? 0) } }
    }

    private var all: [MediaFormat] { (info.formats ?? []).reversed() }
    private var isClipValid: Bool { clip.start >= 0 && clip.end > clip.start }

    private func formats(
        _ title: LocalizedStringKey, formats: [MediaFormat], selection: Binding<String?>
    ) -> some View {
        Section(title) {
            Picker(title, selection: selection) {
                Text("Automatic").tag(String?.none)
                ForEach(formats) { format in
                    VStack(alignment: .leading) {
                        Text([format.ext, format.format_note ?? format.format_id].compactMap { $0 }
                            .joined(separator: " · "))
                        Text(format.summary).font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(Optional(format.format_id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }

    private func download() {
        var preferences = store.preferences
        preferences.audioOnly = isAudio
        preferences.newTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        preferences.clips = isClipped ? [clip] : []
        preferences.splitChapters = splitChapters
        preferences.formatId = formatSelector
        store.add([DownloadTask(url: url, title: info.title ?? url, preferences: preferences, info: info)])
        done()
    }

    /// Completes a video-only choice with sound, and the other way round.
    private var formatSelector: String {
        let chosenVideo = all.first { $0.format_id == video }
        switch (chosenVideo, audio) {
        case (nil, nil): return ""
        case (nil, let audio?): return isAudio ? audio : "bv*+\(audio)/\(audio)"
        case (let video?, let audio?): return "\(video.format_id)+\(audio)"
        case (let video?, nil):
            return video.hasAudio ? video.format_id : "\(video.format_id)+ba[ext=m4a]/\(video.format_id)+ba/\(video.format_id)"
        }
    }
}

private struct TimeField: View {
    let title: LocalizedStringKey
    @Binding var seconds: Int
    @State private var text = ""

    var body: some View {
        LabeledContent(title) {
            TextField("0:00", text: $text)
                .multilineTextAlignment(.trailing)
                .keyboardType(.numbersAndPunctuation)
                .onChange(of: text) { seconds = Self.parse(text) ?? -1 }
                .onAppear { text = formatDuration(Double(seconds)) }
        }
    }

    static func parse(_ text: String) -> Int? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...3).contains(parts.count), parts.allSatisfy({ (0..<100_000).contains($0 ?? -1) }) else { return nil }
        return parts.reduce(0) { $0 * 60 + ($1 ?? 0) }
    }
}
