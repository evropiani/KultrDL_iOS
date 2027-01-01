import AVFoundation
import BackgroundTasks
import KultrDLCore
import SwiftUI
import UIKit
import UserNotifications

@main
struct KultrDLApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .onOpenURL { url in AppGraph.shared.actions.open(url) }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        WhatsNew.noteLaunch()
        // Background tasks have to be registered before launch finishes.
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Downloads.backgroundTaskId, using: DispatchQueue.main) { task in
            guard let task = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            MainActor.assumeIsolated { AppGraph.shared.downloads.run(task) }
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Recommender.backgroundTaskId, using: DispatchQueue.main) { task in
            guard let task = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            MainActor.assumeIsolated { AppGraph.shared.recommender.run(task) }
        }
        UNUserNotificationCenter.current().delegate = self
        _ = AppGraph.shared
        // Through notifications: a SwiftUI app lives in scenes, and iOS doesn't call the
        // delegate's own methods for leaving and coming back then.
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.left() }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cameBack() }
        }
        application.beginReceivingRemoteControlEvents()
        #if DEBUG
        ScreenshotDriver.start()
        #endif
        return true
    }

    private func left() {
        let graph = AppGraph.shared
        graph.library.saveNow()
        graph.downloads.scheduleProcessing()
        graph.recommender.schedule()
        let listening = graph.listening
        Task { await listening.saveNow() }
    }

    private func cameBack() {
        let graph = AppGraph.shared
        graph.library.checkFiles()
        graph.downloads.start()
        graph.updateEngineIfDue()
        // KultrDL often stays open for days, with Home on screen: look again on coming back to it.
        graph.follows.checkIfStale()
        graph.recommender.refreshIfStale()
    }

    /**
     * A new-release alert was tapped: show Home, where they are.
     *
     * Not as an async function: Swift then answers iOS from a background
     * thread, and iOS, which is just bringing KultrDL to the front, ends it
     * for that ("Call must be made on main thread"). The alert seemed to
     * open nothing. CI taps one for real (.github/tapcheck).
     */
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let graph = AppGraph.shared
        graph.actions.openedFromOutside = Date()
        if graph.ui.playerOpen { graph.actions.closePlayer() }
        graph.ui.tab = .home
        graph.ui.setPath([], for: .home)
        completionHandler()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
