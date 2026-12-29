import Foundation

/// A group of apps you made.
public struct AppSet: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID, name: String, apps: Set<String>
    public init(id: UUID = UUID(), name: String, apps: Set<String> = []) { self.id = id; self.name = name; self.apps = apps }
}

/// Everything you set up yourself. This is what a backup holds. The appdb login is never in it.
public struct Extras: Codable, Equatable, Sendable {
    public var pinned: Set<String> = [], hidden: Set<String> = []
    public var notes: [String: String] = [:]
    public var options: [String: InstallOptions] = [:]
    public var sources: [Source] = []
    public var collections: [AppSet] = []
    /// Icons you chose, as small PNG pictures.
    public var icons: [String: Data] = [:]
    /// Uploads that already carry an icon you chose, with a short mark of which one.
    public var dressed: [Int: String] = [:]
    /// How many uploads of each app to keep. 0 keeps them all.
    public var keep = 0
    public init() {}

    private enum Keys: String, CodingKey { case pinned, hidden, notes, options, sources, collections, keep, icons, dressed }
    /// Parts missing from an older backup are left empty instead of refusing the whole file.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        pinned = try c.decodeIfPresent(Set<String>.self, forKey: .pinned) ?? []
        hidden = try c.decodeIfPresent(Set<String>.self, forKey: .hidden) ?? []
        notes = try c.decodeIfPresent([String: String].self, forKey: .notes) ?? [:]
        options = try c.decodeIfPresent([String: InstallOptions].self, forKey: .options) ?? [:]
        sources = try c.decodeIfPresent([Source].self, forKey: .sources) ?? []
        collections = try c.decodeIfPresent([AppSet].self, forKey: .collections) ?? []
        icons = try c.decodeIfPresent([String: Data].self, forKey: .icons) ?? [:]
        dressed = try c.decodeIfPresent([Int: String].self, forKey: .dressed) ?? [:]
        keep = max(0, try c.decodeIfPresent(Int.self, forKey: .keep) ?? 0)
    }

    /// A short mark for an icon, so a changed one is noticed.
    public static func mark(_ icon: Data?) -> String { icon.map { d in String(d.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }, radix: 36) } ?? "" }
    /// True when this upload doesn't have the icon you want for its app.
    public func needsDressing(_ b: Build) -> Bool { !b.bundleID.isEmpty && Self.mark(icons[b.bundleID]) != dressed[b.id] ?? "" }

    /// Adds a backup to what is here. What is here wins where both have something.
    public mutating func merge(_ other: Extras) {
        pinned.formUnion(other.pinned); hidden.formUnion(other.hidden)
        notes.merge(other.notes) { mine, _ in mine }
        options.merge(other.options) { mine, _ in mine }; icons.merge(other.icons) { mine, _ in mine }; dressed.merge(other.dressed) { mine, _ in mine }
        for s in other.sources where !sources.contains(where: { $0.id == s.id }) { sources.append(s) }
        for c in other.collections {
            if let i = collections.firstIndex(where: { $0.id == c.id || $0.name.lowercased() == c.name.lowercased() }) { collections[i].apps.formUnion(c.apps) } else { collections.append(c) }
        }
    }
}
