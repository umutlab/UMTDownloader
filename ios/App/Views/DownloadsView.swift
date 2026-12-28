import SwiftUI

struct DownloadsView: View {
    private struct Link: Identifiable {
        let url: String
        var id: String { url }
    }

    @Environment(DownloadStore.self) private var store
    @State private var text = ""
    @State private var link: Link?
    @State private var isInvalid = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Paste a link", text: $text)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.go)
                            .onSubmit { open(text) }
                        PasteButton(payloadType: String.self) { strings in
                            Task { @MainActor in open(strings.first ?? "") }
                        }
                        .labelStyle(.iconOnly)
                    }
                    Button("Download", systemImage: "arrow.down.circle.fill") { open(text) }
                        .disabled(text.isEmpty)
                }
                if store.isWaitingForWiFi {
                    Section {
                        Label("Waiting for Wi-Fi", systemImage: "wifi.exclamationmark")
                        Button("Use cellular data") { store.preferences.cellular = true }
                    }
                }
                Section {
                    ForEach(store.tasks) { task in
                        TaskRow(task: task, progress: store.progress[task.id])
                    }
                }
            }
            .overlay {
                if store.tasks.isEmpty {
                    ContentUnavailableView(
                        "No downloads", systemImage: "arrow.down.circle",
                        description: Text("Only download content you have permission to."))
                        .padding(.top, 160)
                        .allowsHitTesting(false)
                }
            }
            .navigationTitle("UMTDownloader")
            .toolbar {
                if store.tasks.contains(where: { $0.state == .completed }) {
                    Button("Clear finished", systemImage: "checkmark.circle", action: store.removeCompleted)
                }
            }
            .sheet(item: $link) { ConfigureView(url: $0.url) }
            .alert("No link found", isPresented: $isInvalid) {} message: {
                Text("Enter an address that starts with http or https.")
            }
            .onChange(of: store.incomingLink, initial: true) { _, incoming in
                guard let incoming else { return }
                store.incomingLink = nil
                open(incoming)
            }
        }
    }

    private func open(_ input: String) {
        guard let url = Links.first(in: input) else {
            isInvalid = true
            return
        }
        text = ""
        link = Link(url: url)
    }
}

private struct TaskRow: View {
    @Environment(DownloadStore.self) private var store
    let task: DownloadTask
    let progress: LiveProgress?
    @State private var isShowingLog = false

    var body: some View {
        HStack(spacing: 12) {
            Thumbnail(address: task.info?.thumbnail)
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title).font(.subheadline.weight(.medium)).lineLimit(2)
                status.font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            action.buttonStyle(.borderless).labelStyle(.iconOnly).font(.title3)
        }
        .swipeActions {
            Button("Delete", systemImage: "trash", role: .destructive) { store.remove(task.id) }
        }
        .contextMenu {
            Button("Copy link", systemImage: "link") { UIPasteboard.general.string = task.url }
            if case .failed = task.state {
                Button("Show log", systemImage: "text.alignleft") { isShowingLog = true }
            }
            Button("Delete", systemImage: "trash", role: .destructive) { store.remove(task.id) }
        }
        .sheet(isPresented: $isShowingLog) {
            if case .failed(let message, let log) = task.state { LogView(text: message + "\n\n" + log) }
        }
    }

    @ViewBuilder private var status: some View {
        switch task.state {
        case .queued: Text("Waiting")
        case .fetching: Text("Getting information…")
        case .downloading: ProgressLine(event: progress?.event ?? EngineEvent())
        case .completed:
            if let warning = task.warning {
                Text(warning).foregroundStyle(.orange)
            } else {
                Label("Completed", systemImage: "checkmark")
            }
        case .canceled: Text("Canceled")
        case .failed(let message, _):
            Text(message).foregroundStyle(.red).lineLimit(3)
        }
    }

    @ViewBuilder private var action: some View {
        switch task.state {
        case .queued, .fetching, .downloading:
            Button("Cancel", systemImage: "xmark.circle") { store.cancel(task.id) }
        case .canceled, .failed:
            Button("Resume", systemImage: "arrow.clockwise.circle") { store.restart(task.id) }
        case .completed:
            if !task.files.isEmpty {
                ShareLink(items: task.files.map { Storage.documents.appending(path: $0) })
            }
        }
    }
}

private struct ProgressLine: View {
    let event: EngineEvent

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if event.processing == true {
                ProgressView().progressViewStyle(.linear)
                Text("Processing…")
            } else {
                ProgressView(value: event.fraction ?? 0)
                Text(details).monospacedDigit().lineLimit(1)
            }
        }
    }

    private var details: String {
        [
            event.fraction.map { $0.formatted(.percent.precision(.fractionLength(0))) },
            event.total.map { $0.formatted(.byteCount(style: .file)) },
            event.speed.map { Int64($0).formatted(.byteCount(style: .file)) + "/s" },
            event.eta.map(formatDuration),
        ].compactMap { $0 }.joined(separator: " · ")
    }
}

struct LogView: View {
    @Environment(\.dismiss) private var dismiss
    let text: String

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(text).font(.caption.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            .navigationTitle("Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { ShareLink(item: text) }
            }
        }
    }
}
