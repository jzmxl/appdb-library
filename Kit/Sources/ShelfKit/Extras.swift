import Foundation

/// Everything you set up yourself. This is what a backup holds. The appdb login is never in it.
public struct Extras: Codable, Equatable, Sendable {
    public var pinned: Set<String> = [], hidden: Set<String> = []
    public var notes: [String: String] = [:]
    public var options: [String: InstallOptions] = [:]
    public var sources: [Source] = []
    public init() {}

    private enum Keys: String, CodingKey { case pinned, hidden, notes, options, sources }
    /// Parts missing from an older backup are left empty instead of refusing the whole file.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        pinned = try c.decodeIfPresent(Set<String>.self, forKey: .pinned) ?? []
        hidden = try c.decodeIfPresent(Set<String>.self, forKey: .hidden) ?? []
        notes = try c.decodeIfPresent([String: String].self, forKey: .notes) ?? [:]
        options = try c.decodeIfPresent([String: InstallOptions].self, forKey: .options) ?? [:]
        sources = try c.decodeIfPresent([Source].self, forKey: .sources) ?? []
    }

    /// Adds a backup to what is here. What is here wins where both have something.
    public mutating func merge(_ other: Extras) {
        pinned.formUnion(other.pinned); hidden.formUnion(other.hidden)
        notes.merge(other.notes) { mine, _ in mine }
        options.merge(other.options) { mine, _ in mine }
        for s in other.sources where !sources.contains(where: { $0.id == s.id }) { sources.append(s) }
    }
}
