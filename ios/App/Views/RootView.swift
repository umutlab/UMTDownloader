import SwiftUI

struct RootView: View {
    var body: some View {
        TabView {
            DownloadsView()
                .tabItem { Label("Downloads", systemImage: "arrow.down.circle") }
            LibraryView()
                .tabItem { Label("Library", systemImage: "square.stack") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}

struct Thumbnail: View {
    let address: String?

    var body: some View {
        AsyncImage(url: secureURL) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Rectangle().fill(.quaternary).overlay {
                Image(systemName: "film").foregroundStyle(.secondary)
            }
        }
        .frame(width: 96, height: 54)
        .clipShape(.rect(cornerRadius: 8))
        .accessibilityHidden(true)
    }

    private var secureURL: URL? {
        address.flatMap { URL(string: $0.replacing(/^http:/, with: "https:")) }
    }
}

func formatDuration(_ seconds: Double) -> String {
    Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
}
