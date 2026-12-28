import BackgroundTasks
import UIKit

/// Keeps downloads alive after the app leaves the screen: a Live Activity backed task on iOS 26,
/// and the short grace period iOS grants on older versions.
@MainActor
final class BackgroundKeeper {
    private var onExpire: () -> Void = {}
    private var isRunning = false
    private var graceTask = UIBackgroundTaskIdentifier.invalid
    private var continuedTask: BGTask?
    private var isRegistered = false

    private var identifier: String? {
        (Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])?.first
    }

    /// Call once, before the app finishes launching.
    func register(onExpire: @escaping () -> Void) {
        self.onExpire = onExpire
        guard #available(iOS 26.0, *), let identifier else { return }
        isRegistered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated { self.launched(task) }
        }
    }

    func begin() {
        guard !isRunning else { return }
        isRunning = true
        startGrace()
        guard #available(iOS 26.0, *), isRegistered, let identifier else { return }
        let request = BGContinuedProcessingTaskRequest(
            identifier: identifier, title: String(localized: "Downloading"), subtitle: "")
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            NSLog("Background task was refused: %@", error.localizedDescription)
        }
    }

    func update(fraction: Double, subtitle: String) {
        // The grace period may have run out during an earlier trip to the background.
        if isRunning, UIApplication.shared.applicationState == .active { startGrace() }
        guard #available(iOS 26.0, *), let task = continuedTask as? BGContinuedProcessingTask else { return }
        // iOS stops tasks whose progress stands still, so every sign of life moves it a little.
        let total: Int64 = 1_000_000
        task.progress.totalUnitCount = total
        task.progress.completedUnitCount = min(
            total - 1, max(Int64(fraction * Double(total)), task.progress.completedUnitCount + 1))
        if task.subtitle != subtitle {
            task.updateTitle(task.title, subtitle: subtitle)
        }
    }

    func end() {
        guard isRunning else { return }
        isRunning = false
        continuedTask?.setTaskCompleted(success: true)
        continuedTask = nil
        if #available(iOS 26.0, *), let identifier {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        }
        endGrace()
    }

    private func launched(_ task: BGTask) {
        guard isRunning else {
            task.setTaskCompleted(success: true)
            return
        }
        continuedTask = task
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                guard let self, self.continuedTask === task else { return }
                self.continuedTask = nil
                self.onExpire()
                task.setTaskCompleted(success: false)
            }
        }
    }

    private func startGrace() {
        guard graceTask == .invalid else { return }
        graceTask = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.endGrace() }
        }
    }

    private func endGrace() {
        guard graceTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(graceTask)
        graceTask = .invalid
    }
}
