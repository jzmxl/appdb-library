import BackgroundTasks
import SwiftUI

@main struct AppShelfApp: App {
    @UIApplicationDelegateAdaptor private var hooks: Hooks
    @StateObject private var model: ShelfModel
    @AppStorage("accent") private var accent = Accent.sky
    @Environment(\.scenePhase) private var phase
    private let picture: String?

    init() {
        let args = ProcessInfo.processInfo.arguments
        let i = args.firstIndex(of: "-demo")
        picture = i.map { args.count > $0 + 1 ? args[$0 + 1] : "shelf" }
        _model = StateObject(wrappedValue: i == nil ? ShelfModel() : Demo.model(i.map { args.count > $0 + 1 ? args[$0 + 1] : "" } ?? ""))
    }

    var body: some Scene {
        WindowGroup {
            Locked {
                if model.signedIn { LibraryView(picture: picture) } else { SignInView() }
            }
            .environmentObject(model)
            .environment(\.accent, (picture == "accent" ? Accent.violet : accent).color)
            .preferredColorScheme(.dark)
            .tint((picture == "accent" ? Accent.violet : accent).color)
            .onOpenURL { url in Task { await model.pick([url]) } }
        }
        .onChange(of: phase) { if $0 == .background, picture == nil { Alerts.scheduleCheck() } }
        .backgroundTask(.appRefresh(Alerts.task)) { await model.checkInBackground() }
    }
}

/// Catches the actions you get from holding the Home Screen icon.
final class Hooks: NSObject, UIApplicationDelegate {
    static var waiting: String?
    static let arrived = Notification.Name("shortcut")
    static func fire(_ what: String) { waiting = what; NotificationCenter.default.post(name: arrived, object: nil) }

    func application(_ a: UIApplication, configurationForConnecting s: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { Self.waiting = item.type }
        let c = UISceneConfiguration(name: nil, sessionRole: s.role)
        c.delegateClass = Scene.self
        return c
    }
    final class Scene: NSObject, UIWindowSceneDelegate {
        func windowScene(_ w: UIWindowScene, performActionFor item: UIApplicationShortcutItem) async -> Bool {
            Hooks.fire(item.type)
            return true
        }
    }
}
