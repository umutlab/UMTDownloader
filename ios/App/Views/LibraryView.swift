import QuickLook
import SwiftUI

struct LibraryView: View {
    @Environment(DownloadStore.self) private var store
    @State private var search = ""
    @State private var preview: URL?
    @State private var pendingDeletion: LibraryItem?
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List(items) { item in
                row(item)
            }
            .overlay {
                if store.library.isEmpty {
                    ContentUnavailableView("Nothing here yet", systemImage: "square.stack")
                } else if items.isEmpty {
                    ContentUnavailableView.search
                }
            }
            .navigationTitle("Library")
            .searchable(text: $search)
            .quickLookPreview($preview)
            .confirmationDialog(
                "Delete", isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
                presenting: pendingDeletion
            ) { item in
                Button("Delete file", role: .destructive) { store.delete([item.id], withFiles: true) }
                Button("Remove from library only") { store.delete([item.id], withFiles: false) }
            } message: { Text($0.title) }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {}
        }
    }

    private var items: [LibraryItem] {
        search.isEmpty ? store.library : store.library.filter {
            $0.title.localizedStandardContains(search) || $0.author.localizedStandardContains(search)
        }
    }

    private func row(_ item: LibraryItem) -> some View {
        Button {
            if item.exists { preview = item.file } else { message = String(localized: "The file no longer exists.") }
        } label: {
            HStack(spacing: 12) {
                Thumbnail(address: item.thumbnail)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.subheadline.weight(.medium)).lineLimit(2)
                    Text([item.author, item.source, item.file.pathExtension.uppercased()]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .tint(.primary)
        .swipeActions {
            Button("Delete", systemImage: "trash") { pendingDeletion = item }.tint(.red)
            ShareLink(item: item.file)
        }
        .contextMenu {
            ShareLink(item: item.file)
            Button("Save to Photos", systemImage: "photo") {
                Task {
                    do {
                        try await PhotoSaver.save(item.file)
                        message = String(localized: "Saved to Photos.")
                    } catch {
                        message = String(localized: "Photos cannot store this file, or access was denied.")
                    }
                }
            }
            Button("Copy link", systemImage: "link") { UIPasteboard.general.string = item.url }
            Button("Delete", systemImage: "trash", role: .destructive) { pendingDeletion = item }
        }
    }
}
