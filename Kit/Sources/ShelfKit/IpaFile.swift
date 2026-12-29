import Foundation

/// What an .ipa says about itself, read on the phone before anything is sent.
public struct IpaInfo: Equatable, Sendable {
    public var name: String
    public var bundleID: String
    public var version: String
    public var build: String
    public var minimumIOS: String?
    public var bytes: Int64
    public var icon: Data?

    public init(name: String, bundleID: String, version: String, build: String = "", minimumIOS: String? = nil, bytes: Int64 = 0, icon: Data? = nil) {
        self.name = name; self.bundleID = bundleID; self.version = version; self.build = build
        self.minimumIOS = minimumIOS; self.bytes = bytes; self.icon = icon
    }

    /// True when this phone's iOS is too old for it.
    public func needsNewer(than ios: String) -> Bool {
        guard let minimumIOS else { return false }
        return ios.compare(minimumIOS, options: .numeric) == .orderedAscending && !minimumIOS.hasPrefix(ios + ".0")
    }
}

public struct NotAnApp: Error, LocalizedError {
    public init() {}
    public var errorDescription: String? { "This isn't an iPhone app file. It needs to be an .ipa, or a .zip with one inside." }
}

public enum IpaFile {
    public static func read(_ url: URL) throws -> IpaInfo {
        do {
            let zip = try Zip(url)
            guard let plistEntry = plist(in: zip) else { throw NotAnApp() }
            let data = Data(try zip.unpack(plistEntry))
            guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let bundleID = info["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { throw NotAnApp() }
            func text(_ k: String) -> String? { (info[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
            let folder = plistEntry.name.dropLast("Info.plist".count)
            let icons = ((info["CFBundleIcons"] as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any])?["CFBundleIconFiles"] as? [String] ?? info["CFBundleIconFiles"] as? [String] ?? []
            let picture = zip.entries.filter { e in e.name.lowercased().hasSuffix(".png") && e.full < 2_000_000 && icons.contains { e.name.hasPrefix(folder + $0) } }.max { $0.full < $1.full }
            return IpaInfo(name: text("CFBundleDisplayName") ?? text("CFBundleName") ?? url.deletingPathExtension().lastPathComponent, bundleID: bundleID,
                           version: text("CFBundleShortVersionString") ?? text("CFBundleVersion") ?? "", build: text("CFBundleVersion") ?? "",
                           minimumIOS: text("MinimumOSVersion"), bytes: Int64(zip.size), icon: picture.flatMap { try? Data(zip.unpack($0)) })
        } catch { throw NotAnApp() }
    }

    static func plist(in zip: Zip) -> Zip.Entry? {
        zip.entries.first { e in
            let p = e.name.split(separator: "/", omittingEmptySubsequences: false)
            return p.count == 3 && p[0] == "Payload" && p[1].hasSuffix(".app") && p[2] == "Info.plist"
        }
    }

    /// Takes the .ipa files out of an ordinary .zip. Each lands in the folder under its own plain name.
    public static func unwrap(_ url: URL, into folder: () throws -> URL) throws -> [URL] {
        guard let zip = try? Zip(url) else { throw NotAnApp() }
        let inside = zip.entries.filter { $0.name.lowercased().hasSuffix(".ipa") && !$0.name.hasPrefix("__MACOSX/") && $0.full > 0 }.prefix(10)
        guard !inside.isEmpty else { throw NotAnApp() }
        return try inside.map { e in
            // Only the last part of the name is used, so nothing can be written outside the folder.
            let name = e.name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? "app.ipa"
            let to = try folder().appendingPathComponent(name)
            do { try zip.extract(e, to: to) } catch { try? FileManager.default.removeItem(at: to); throw NotAnApp() }
            return to
        }
    }
}
