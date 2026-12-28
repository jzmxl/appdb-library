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
        if let added = newest.added { return added > installed.date ? .update(from: installed.version) : .installed }
        return newest.version == installed.version ? .installed : .update(from: installed.version)
    }

    public var hasUpdate: Bool { if case .update = state { return true }; return false }
}

public enum ShelfOrder: String, CaseIterable, Sendable { case newest = "Newest", name = "Name", size = "Size" }

public enum Shelf {
    /// Puts builds of the same app together and works out what is installed.
    public static func arrange(_ builds: [Build], history all: [PastInstall], own: [String: InstallRecord], ignoring: Set<String> = []) -> [ShelfApp] {
        let history = all.filter { !ignoring.contains($0.uuid) }
        return Dictionary(grouping: builds) { $0.bundleID.isEmpty ? "id-\($0.id)" : $0.bundleID }.map { key, group in
            let sorted = group.sorted { ($0.added ?? .distantPast, $0.id) > ($1.added ?? .distantPast, $1.id) }
            let ids = Set(group.map(\.id)), names = Set(group.map { $0.name.lowercased() })
            let past = history.filter { $0.buildID > 0 && ids.contains($0.buildID) || names.contains($0.name.lowercased()) }
                .max { $0.date < $1.date }.map { InstallRecord(buildID: $0.buildID, version: $0.version, date: $0.date) }
            let last = [past, own[key]].compactMap { $0 }.max { $0.date < $1.date }
            return ShelfApp(id: key, builds: sorted, installed: last?.removed == true ? nil : last)
        }
    }

    public static func show(_ apps: [ShelfApp], order: ShelfOrder, search: String = "", onlyMissing: Bool = false) -> [ShelfApp] {
        let words = search.trimmingCharacters(in: .whitespaces)
        return apps.filter { app in
            (!onlyMissing || app.installed == nil)
                && (words.isEmpty || app.newest.name.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                    || app.id.range(of: words, options: .caseInsensitive) != nil)
        }.sorted { a, b in
            let byName = a.newest.name.lowercased() == b.newest.name.lowercased() ? a.id < b.id : a.newest.name.lowercased() < b.newest.name.lowercased()
            switch order {
            case .name: return byName
            case .newest: return a.newest.added == b.newest.added ? byName : (a.newest.added ?? .distantPast) > (b.newest.added ?? .distantPast)
            case .size: return a.newest.bytes == b.newest.bytes ? byName : a.newest.bytes > b.newest.bytes
            }
        }
    }
}
