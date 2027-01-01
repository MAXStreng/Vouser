import SwiftData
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
        Task { @MainActor in GlobalKeyboardDismissManager.shared.install() }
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
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @State private var store = TripStore()
    @State private var themeManager = ThemeManager.shared
    @State private var languageManager = LanguageManager.shared
    @State private var account = VouserAccountStore.shared
    @State private var iCloudSync = ICloudSyncManager.shared
    private let toolsContainer = VouserToolsStorage.makeModelContainer()

    var body: some Scene {
        WindowGroup {
            ZStack {
                if account.requiresForceUpdate {
                    ForceUpdateBlockingView()
                        .transition(.opacity)
                } else if !hasCompletedOnboarding {
                    VouserOnboardingView(isReplay: false) {
                        DeveloperLog.shared.record("引导", "初次使用引导已完成")
                        withAnimation(.smooth(duration: 0.45)) {
                            hasCompletedOnboarding = true
                        }
                    }
                    .transition(.opacity)
                } else if !account.hasCompletedInitialLogin {
                    AuthGateView(allowsDismiss: false)
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                } else {
                    VouserRoot()
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                }
            }
            .animation(.smooth(duration: 0.45), value: account.requiresForceUpdate)
            .animation(.smooth(duration: 0.45), value: hasCompletedOnboarding)
            .animation(.smooth(duration: 0.45), value: account.hasCompletedInitialLogin)
            .environment(store)
            .environment(\.locale, clock.locale(for: languageManager.current))
            .preferredColorScheme(appearance.scheme)
            .tint(Palette.accent)
            .sheet(isPresented: $account.showingMembershipPromo) {
                MembershipPromoSheet()
            }
            .sheet(isPresented: $account.showingAuthSheet) {
                AuthGateView(allowsDismiss: true)
            }
            .task {
                GlobalKeyboardDismissManager.shared.install()
                DeveloperModeSession.shared.lock()
                account.enforceNonMemberDefaults()
                await account.loadAuthConfig()
                await account.refreshSession()
                await iCloudSync.syncOnLaunchIfEnabled(tripStore: store)
            }
            .onChange(of: account.isMember) { _, _ in
                account.enforceNonMemberDefaults()
            }
            .onChange(of: themeManager.current) { _, _ in store.live.update(store.trips) }
            .onChange(of: tone) { _, _ in store.syncNotifications() }
            .onChange(of: clock) { _, _ in store.live.update(store.trips) }
            .onChange(of: formatLanguage, initial: true) { _, newValue in
                languageManager.select(newValue)
                store.live.update(store.trips)
            }
            .onChange(of: hasCompletedOnboarding) { _, completed in
                if completed && account.hasCompletedInitialLogin && scenePhase == .active {
                    store.setForeground(true)
                }
            }
            .onChange(of: account.hasCompletedInitialLogin) { _, loggedIn in
                if loggedIn && hasCompletedOnboarding && scenePhase == .active {
                    store.setForeground(true)
                    CompanionStore.shared.startPolling()
                }
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                store.setForeground(phase == .active && hasCompletedOnboarding && account.hasCompletedInitialLogin)
                if phase == .active {
                    DeveloperLog.shared.record("应用", "Vouser 进入前台")
                    account.startSessionHeartbeat()
                    if account.hasCompletedInitialLogin {
                        CompanionStore.shared.startPolling()
                    }
                    Task {
                        await account.loadAuthConfig()
                        await account.refreshSession()
                    }
                } else if phase == .background {
                    account.stopSessionHeartbeat()
                    CompanionStore.shared.stopPolling()
                    DeveloperModeSession.shared.lock()
                }
            }
        }
        .modelContainer(toolsContainer)
    }
}

