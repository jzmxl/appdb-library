import Foundation

/// The last install of an app that we know about.
public struct InstallRecord: Codable, Equatable, Sendable {
    public var buildID: Int
    public var version: String
    public var date: Date
    /// Marked by hand: it is not on the phone any more.
    public var removed: Bool

    public init(buildID: Int, version: String, date: Date, removed: Bool = false) {
        self.buildID = buildID; self.version = version; self.date = date; self.removed = removed
    }
}

/// One app on the shelf, with every build of it, newest first.
public struct ShelfApp: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable { case notInstalled, installed, update(from: String) }

    public var id: String
    public var builds: [Build]
    public var installed: InstallRecord?

    public var newest: Build { builds[0] }
    public var older: [Build] { Array(builds.dropFirst()) }

    public var state: State {
        guard let installed else { return .notInstalled }
        if installed.buildID == newest.id { return .installed }
        // A build we can still see further down the list is older for certain.
        if builds.contains(where: { $0.id == installed.buildID }) { return .update(from: installed.version) }
        if let added = newest.added { return added > installed.date ? .update(from: installed.version) : .installed }
        // Otherwise only a higher version number counts, so an older upload is never offered as an update.
        return newest.version.compare(installed.version, options: .numeric) == .orderedDescending ? .update(from: installed.version) : .installed
    }

    public var hasUpdate: Bool { if case .update = state { return true }; return false }
}

public enum ShelfOrder: String, CaseIterable, Sendable { case newest = "Newest", name = "Name", size = "Size", installed = "Last installed" }

public enum ShelfFilter: String, CaseIterable, Sendable { case all = "All", updates = "Updates", missing = "Not installed", pinned = "Pinned", hidden = "Hidden" }

public enum Shelf {
    /// Puts builds of the same app together and works out what is installed.
    public static func arrange(_ builds: [Build], history all: [PastInstall], own: [String: InstallRecord], ignoring: Set<String> = []) -> [ShelfApp] {
        let history = all.filter { $0.error == nil && !ignoring.contains($0.uuid) }
        return Dictionary(grouping: builds) { $0.bundleID.isEmpty ? "id-\($0.id)" : $0.bundleID }.map { key, group in
            let sorted = group.sorted { $0.place < $1.place }
            let ids = Set(group.map(\.id)), names = Set(group.map { $0.name.lowercased() })
            let past = history.filter { $0.buildID > 0 && ids.contains($0.buildID) || names.contains($0.name.lowercased()) }
                .max { $0.date < $1.date }.map { InstallRecord(buildID: $0.buildID, version: $0.version, date: $0.date) }
            let last = [past, own[key]].compactMap { $0 }.max { $0.date < $1.date }
            return ShelfApp(id: key, builds: sorted, installed: last?.removed == true ? nil : last)
        }
    }

    public static func show(_ apps: [ShelfApp], order: ShelfOrder, search: String = "", filter: ShelfFilter = .all, pinned: Set<String> = [], hidden: Set<String> = [], in only: Set<String>? = nil) -> [ShelfApp] {
        let words = search.trimmingCharacters(in: .whitespaces)
        return apps.filter { app in
            if let only, !only.contains(app.id) { return false }
            let fits: Bool
            switch filter {
            case .all: fits = !hidden.contains(app.id)
            case .updates: fits = app.hasUpdate && !hidden.contains(app.id)
            case .missing: fits = app.installed == nil && !hidden.contains(app.id)
            case .pinned: fits = pinned.contains(app.id)
            case .hidden: fits = hidden.contains(app.id)
            }
            return fits
                && (words.isEmpty || app.newest.name.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                    || app.id.range(of: words, options: .caseInsensitive) != nil)
        }.sorted { a, b in
            if pinned.contains(a.id) != pinned.contains(b.id) { return pinned.contains(a.id) }
            let byName = a.newest.name.lowercased() == b.newest.name.lowercased() ? a.id < b.id : a.newest.name.lowercased() < b.newest.name.lowercased()
            switch order {
            case .name: return byName
            case .newest: return a.newest.place == b.newest.place ? byName : a.newest.place < b.newest.place
            case .installed: return a.installed?.date == b.installed?.date ? byName : (a.installed?.date ?? .distantPast) > (b.installed?.date ?? .distantPast)
            case .size: return a.newest.bytes == b.newest.bytes ? byName : a.newest.bytes > b.newest.bytes
            }
        }
    }

    /// Uploads past the newest few. The one on your phone is always kept, so you can see and reinstall it.
    public static func surplus(_ app: ShelfApp, keep: Int) -> [Build] {
        keep > 0 ? app.builds.dropFirst(keep).filter { $0.id != app.installed?.buildID } : []
    }

    /// Older uploads of apps that have a newer one.
    public static func leftovers(_ apps: [ShelfApp]) -> [Build] { apps.flatMap(\.older) }
}
