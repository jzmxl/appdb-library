import AppIntents

struct UpdateAllIntent: AppIntent {
    static var title: LocalizedStringResource = "Update all apps"
    static var description = IntentDescription("Opens App Installer and installs every new build in your library.")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { Hooks.fire("update"); return .result() }
}
struct PickFilesIntent: AppIntent {
    static var title: LocalizedStringResource = "Install from Files"
    static var description = IntentDescription("Opens App Installer's file picker.")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { Hooks.fire("files"); return .result() }
}
struct StatisticsIntent: AppIntent {
    static var title: LocalizedStringResource = "Show install statistics"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { Hooks.fire("stats"); return .result() }
}
struct Shortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: UpdateAllIntent(), phrases: ["Update all my apps with \(.applicationName)", "Update my apps in \(.applicationName)"], shortTitle: "Update all apps", systemImageName: "arrow.down.circle")
        AppShortcut(intent: PickFilesIntent(), phrases: ["Install a file with \(.applicationName)"], shortTitle: "Install from Files", systemImageName: "folder")
        AppShortcut(intent: StatisticsIntent(), phrases: ["Show my \(.applicationName) statistics"], shortTitle: "Statistics", systemImageName: "chart.bar")
    }
}
