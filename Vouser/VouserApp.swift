import SwiftUI
import UIKit
import UserNotifications

@MainActor
@Observable
final class NotificationRoute {
    static let shared = NotificationRoute()
    var stopID: UUID?
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                           didReceive response: UNNotificationResponse) async {
        guard let rawID = response.notification.request.content.userInfo["stopID"] as? String,
              let id = UUID(uuidString: rawID) else { return }
        await MainActor.run { NotificationRoute.shared.stopID = id }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                           willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}

@main
@MainActor
struct VouserApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = TripStore()

    var body: some Scene {
        WindowGroup {
            VouserRoot()
                .environment(store)
                .preferredColorScheme(.dark)
                .tint(Palette.mint)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active { store.syncNotifications() }
                }
        }
    }
}

