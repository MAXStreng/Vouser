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
        notification.request.content.sound == nil ? [.banner, .list] : [.banner, .sound, .list]
    }
}

@main
@MainActor
struct VouserApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appearanceMode") private var appearance = AppearanceMode.system
    @AppStorage("reminderTone") private var tone = ReminderTone.system
    @AppStorage("travelFormatLanguage") private var formatLanguage = TravelFormatLanguage.chinese
    @AppStorage("travelClock") private var clock = TravelClock.twentyFourHour
    @State private var store = TripStore()
    @State private var themeManager = ThemeManager.shared

    var body: some Scene {
        WindowGroup {
            VouserRoot()
                .environment(store)
                .environment(\.locale, clock.locale(for: formatLanguage))
                .preferredColorScheme(appearance.scheme)
                .tint(Palette.accent)
                .onChange(of: themeManager.current) { _, _ in store.live.update(store.trips) }
                .onChange(of: tone) { _, _ in store.syncNotifications() }
                .onChange(of: clock) { _, _ in store.live.update(store.trips) }
                .onChange(of: formatLanguage) { _, _ in store.live.update(store.trips) }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    store.setForeground(phase == .active)
                    if phase == .active { DeveloperLog.shared.record("应用", "Vouser 进入前台") }
                }
        }
    }
}

