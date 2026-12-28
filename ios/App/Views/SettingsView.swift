import SwiftUI
import WebKit

struct SettingsView: View {
    var body: some View {
        NavigationStack {
            List {
                NavigationLink { SettingsForm("Video") { VideoOptions() } } label: { Label("Video", systemImage: "film") }
                NavigationLink { SettingsForm("Audio") { AudioOptions() } } label: { Label("Audio", systemImage: "music.note") }
                NavigationLink { SettingsForm("Subtitles") { SubtitleOptions() } } label: { Label("Subtitles", systemImage: "captions.bubble") }
                NavigationLink { SettingsForm("Files") { FileOptions() } } label: { Label("Files", systemImage: "folder") }
                NavigationLink { SettingsForm("Network") { NetworkOptions() } } label: { Label("Network", systemImage: "network") }
                NavigationLink { TemplatesView() } label: { Label("Command templates", systemImage: "terminal") }
                NavigationLink { AboutView() } label: { Label("About", systemImage: "info.circle") }
            }
            .navigationTitle("Settings")
        }
    }
}

private struct SettingsForm<Content: View>: View {
    let title: LocalizedStringKey
    let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        Form { content }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

struct VideoOptions: View {
    @Environment(DownloadStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Picker("Preferred format", selection: $store.preferences.videoFormat) {
            Text("Compatible (H.264)").tag("compatible")
            Text("Best quality").tag("quality")
        }
        Picker("Resolution", selection: $store.preferences.resolution) {
            Text("Best").tag("best")
            ForEach(["2160", "1440", "1080", "720", "480", "360"], id: \.self) { Text(verbatim: "\($0)p").tag($0) }
            Text("Lowest").tag("lowest")
        }
        if store.preferences.videoFormat == "quality" {
            Text("Photos and the built-in player may not open every file.").font(.footnote).foregroundStyle(.secondary)
        }
        Toggle("Embed thumbnail", isOn: $store.preferences.embedThumbnail)
        Toggle("Use MKV container", isOn: $store.preferences.mergeMkv)
        SponsorBlockToggle()
    }
}

struct AudioOptions: View {
    @Environment(DownloadStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Picker("Convert to", selection: $store.preferences.convertAudio) {
            Text("Do not convert").tag("")
            Text(verbatim: "MP3").tag("mp3")
            Text(verbatim: "M4A").tag("m4a")
        }
        if store.preferences.convertAudio.isEmpty {
            Toggle("Choose format and quality", isOn: $store.preferences.customAudioPreset)
            if store.preferences.customAudioPreset {
                Picker("Preferred format", selection: $store.preferences.audioFormat) {
                    Text("Automatic").tag("")
                    Text(verbatim: "M4A").tag("m4a")
                    Text(verbatim: "Opus").tag("opus")
                }
                Picker("Quality", selection: $store.preferences.audioQuality) {
                    Text("Best").tag("")
                    Text(verbatim: "192 kbps").tag("high")
                    Text(verbatim: "128 kbps").tag("medium")
                    Text(verbatim: "64 kbps").tag("low")
                }
            }
        }
        Toggle("Embed metadata and artwork", isOn: $store.preferences.embedMetadata)
        if store.preferences.embedMetadata {
            Toggle("Crop artwork to a square", isOn: $store.preferences.cropArtwork)
        }
        SponsorBlockToggle()
    }
}

private struct SponsorBlockToggle: View {
    @Environment(DownloadStore.self) private var store

    var body: some View {
        Toggle("Skip sponsors (SponsorBlock)", isOn: Binding(
            get: { !store.preferences.sponsorBlock.isEmpty },
            set: { store.preferences.sponsorBlock = $0 ? "default" : "" }))
    }
}

private struct SubtitleOptions: View {
    @Environment(DownloadStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Toggle("Download subtitles", isOn: $store.preferences.subtitles)
        if store.preferences.subtitles {
            LabeledContent("Languages") {
                TextField("en.*,tr", text: $store.preferences.subtitleLanguages)
                    .multilineTextAlignment(.trailing).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Picker("Convert to", selection: $store.preferences.subtitleFormat) {
                Text("Do not convert").tag("")
                ForEach(["srt", "vtt", "ass", "lrc"], id: \.self) { Text(verbatim: $0.uppercased()).tag($0) }
            }
            Toggle("Automatic captions", isOn: $store.preferences.autoSubtitles)
            if store.preferences.autoSubtitles {
                Toggle("Translated captions", isOn: $store.preferences.translatedSubtitles)
            }
            Section {
                Toggle("Embed in video", isOn: $store.preferences.embedSubtitles)
                if store.preferences.embedSubtitles {
                    Toggle("Keep subtitle files", isOn: $store.preferences.keepSubtitles)
                }
            } footer: {
                Text("Videos with embedded subtitles are saved as MKV.")
            }
        }
    }
}

private struct FileOptions: View {
    @Environment(DownloadStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Section {
            Toggle("Save videos to Photos", isOn: $store.preferences.saveToPhotos)
            Toggle("Save thumbnail as a file", isOn: $store.preferences.saveThumbnail)
            Toggle("Folder for each site", isOn: $store.preferences.extractorSubdirectory)
            Toggle("Folder for each playlist", isOn: $store.preferences.playlistSubdirectory)
            Toggle("Only simple characters in names", isOn: $store.preferences.restrictFilenames)
        } footer: {
            Text("Downloads are in the Files app, under On My iPhone › UMTDownloader.")
        }
        Section("File name") {
            TextField(Preferences.defaultTemplate, text: $store.preferences.outputTemplate)
                .font(.footnote.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
            if store.preferences.outputTemplate != Preferences.defaultTemplate {
                Button("Reset") { store.preferences.outputTemplate = Preferences.defaultTemplate }
            }
        }
        Section {
            Toggle("Private mode", isOn: $store.preferences.privateMode)
            Toggle("Skip already downloaded media", isOn: $store.preferences.useArchive)
            Button("Clear download archive", role: .destructive) {
                try? FileManager.default.removeItem(at: Storage.archive)
            }
        } footer: {
            Text("Private mode keeps downloads out of the library.")
        }
        Section("Format sorting") {
            Toggle("Use custom sorting", isOn: $store.preferences.formatSorting)
            if store.preferences.formatSorting {
                TextField("res:1080,vcodec:h264", text: $store.preferences.sortingFields)
                    .font(.footnote.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        }
    }
}

private struct NetworkOptions: View {
    @Environment(DownloadStore.self) private var store
    @State private var isBrowsing = false
    @State private var didClear = false

    var body: some View {
        @Bindable var store = store
        Section {
            Toggle("Use cellular data", isOn: $store.preferences.cellular)
            Stepper("Parallel fragments: \(store.preferences.concurrentFragments)",
                    value: $store.preferences.concurrentFragments, in: 1...16)
            LabeledContent("Speed limit (KB/s)") {
                TextField("None", value: $store.preferences.rateLimit, format: .number.grouping(.never))
                    .multilineTextAlignment(.trailing).keyboardType(.numberPad)
            }
            LabeledContent("Proxy") {
                TextField("socks5://host:port", text: $store.preferences.proxy)
                    .multilineTextAlignment(.trailing).keyboardType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Toggle("Force IPv4", isOn: $store.preferences.forceIpv4)
        }
        Section {
            Toggle("Use cookies", isOn: $store.preferences.useCookies)
            Button("Sign in to a website") { isBrowsing = true }
            Button("Delete all cookies", role: .destructive) {
                Task {
                    await Cookies.clear()
                    didClear = true
                }
            }
        } header: {
            Text("Cookies")
        } footer: {
            Text("Cookies stay on this device. Sites may restrict accounts that are used for downloading.")
        }
        .sheet(isPresented: $isBrowsing) { CookieBrowser() }
        .alert("Cookies deleted", isPresented: $didClear) {}
    }
}

private struct CookieBrowser: View {
    @Environment(DownloadStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var page: URL?
    /// Where the user really is, which a redirect can change.
    @State private var host: String?

    var body: some View {
        NavigationStack {
            Group {
                if let page {
                    WebPage(url: page, host: $host)
                } else {
                    ContentUnavailableView("Enter the website's address", systemImage: "globe")
                }
            }
            .safeAreaInset(edge: .top) {
                TextField("example.com", text: $address)
                    .textFieldStyle(.roundedBorder).keyboardType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit {
                        page = Links.first(in: address.contains("://") ? address : "https://" + address)
                            .flatMap(URL.init(string:))
                    }
                    .padding().background(.bar)
            }
            .navigationTitle(host ?? String(localized: "Sign in"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Done") {
                    store.preferences.useCookies = true
                    dismiss()
                }
            }
        }
    }
}

private struct WebPage: UIViewRepresentable {
    let url: URL
    @Binding var host: String?

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.allowsBackForwardNavigationGestures = true
        // Sites can tie a session to the browser that created it.
        view.evaluateJavaScript("navigator.userAgent") { agent, _ in
            UserDefaults.standard.set(agent as? String, forKey: "cookieUserAgent")
        }
        let host = $host
        context.coordinator.observation = view.observe(\.url) { view, _ in
            Task { @MainActor in host.wrappedValue = view.url?.host() }
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.url != url else { return }
        context.coordinator.url = url
        view.load(URLRequest(url: url))
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var url: URL?
        var observation: NSKeyValueObservation?
    }
}

private struct TemplatesView: View {
    @Environment(DownloadStore.self) private var store
    @State private var editing: CommandTemplate?

    var body: some View {
        List {
            ForEach(store.templates) { template in
                Button { editing = template } label: {
                    VStack(alignment: .leading) {
                        Text(template.name)
                        Text(template.options).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .tint(.primary)
            }
            .onDelete { store.templates.remove(atOffsets: $0) }
        }
        .overlay {
            if store.templates.isEmpty { ContentUnavailableView("No templates", systemImage: "terminal") }
        }
        .navigationTitle("Command templates")
        .toolbar { Button("Add", systemImage: "plus") { editing = CommandTemplate() } }
        .sheet(item: $editing) { TemplateEditor(template: $0) }
    }
}

private struct TemplateEditor: View {
    @Environment(DownloadStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var template: CommandTemplate

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $template.name)
                Section {
                    TextEditor(text: $template.options)
                        .font(.footnote.monospaced()).frame(minHeight: 160)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel("yt-dlp options")
                } header: {
                    Text("yt-dlp options")
                } footer: {
                    Text("Enter options only, without a link. Options that start other programs do not work on iOS.")
                }
            }
            .navigationTitle("Template")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        // The keyboard's smart punctuation would break the options.
                        template.options = template.options
                            .replacing(/[“”]/, with: "\"").replacing(/[‘’]/, with: "'").replacing("—", with: "--")
                        if let index = store.templates.firstIndex(where: { $0.id == template.id }) {
                            store.templates[index] = template
                        } else {
                            store.templates.append(template)
                        }
                        dismiss()
                    }
                    .disabled(template.name.isEmpty || template.options.isEmpty)
                }
            }
        }
    }
}

private struct AboutView: View {
    @State private var version = "…"
    @State private var status: String?
    @State private var isUpdating = false

    var body: some View {
        List {
            Section {
                LabeledContent("Version", value: Bundle.main.object(
                    forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                LabeledContent("yt-dlp", value: version)
                Button { Task { await update() } } label: {
                    HStack {
                        Text("Update yt-dlp")
                        Spacer()
                        if isUpdating { ProgressView() }
                    }
                }
                .disabled(isUpdating)
            } footer: {
                if let status { Text(status) }
            }
            Section {
                Link("Source code", destination: URL(string: "https://github.com/umutlab/UMTDownloader")!)
                Link("Licenses", destination: URL(
                    string: "https://github.com/umutlab/UMTDownloader/blob/main/ios/README.md#lisanslar")!)
                Link("yt-dlp", destination: URL(string: "https://github.com/yt-dlp/yt-dlp")!)
                Link("Seal", destination: URL(string: "https://github.com/JunkFood02/Seal")!)
            } footer: {
                Text("Free software under the GPLv3, based on Seal by JunkFood02 and contributors. Only download content you have permission to.")
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                version = try await Engine.shared.version.value
            } catch {
                version = error.localizedDescription
            }
        }
    }

    private func update() async {
        isUpdating = true
        defer { isUpdating = false }
        do {
            let result: UpdateResult = try await Engine.shared.run(EngineRequest(action: "update"))
            status = result.installed
                ? String(localized: "yt-dlp \(result.version) is ready. Close and reopen the app to use it.")
                : String(localized: "yt-dlp is up to date.")
        } catch {
            status = error.localizedDescription
        }
    }
}
