import AppIntents
import SwiftUI
import UserNotifications

@main
struct UMTDownloaderApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(DownloadStore.shared)
                .onOpenURL { url in
                    // Only fills in the link: another app must not start downloads by itself.
                    if let link = Links.shared(from: url) { DownloadStore.shared.incomingLink = link }
                }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        DownloadStore.shared.start()
        return true
    }
}

/// Lets a Shortcut in the share sheet hand links to the app.
struct DownloadLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Download Link"
    static let description = IntentDescription("Opens UMTDownloader with a link, ready to download.")
    static let openAppWhenRun = true

    @Parameter(title: "Link")
    var link: String

    @MainActor
    func perform() async throws -> some IntentResult {
        DownloadStore.shared.incomingLink = Links.first(in: link)
        return .result()
    }
}

struct Shortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: DownloadLinkIntent(), phrases: ["Download with \(.applicationName)"],
            shortTitle: "Download Link", systemImageName: "arrow.down.circle")
    }
}
