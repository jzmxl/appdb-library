import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct Release: Codable, Equatable, Sendable {
    public var tag: String, file: String, url: URL, bytes: Int64, date: Date
    /// What the author wrote about it.
    public var notes: String?
    public init(tag: String, file: String, url: URL, bytes: Int64, date: Date, notes: String? = nil) { self.notes = notes; self.tag = tag; self.file = file; self.url = url; self.bytes = bytes; self.date = date }
}

/// A public GitHub repo that publishes an .ipa with its releases.
public struct Source: Codable, Equatable, Identifiable, Sendable {
    public var repo: String
    public var latest: Release?
    /// The release you last fetched, and the one you were last told about.
    public var taken: String?, told: String?
    /// The app it turned out to hold, and that app's version, once it has been fetched.
    public var holds: String?, version: String?
    public var id: String { repo.lowercased() }
    public var hasNew: Bool { latest != nil && latest?.tag != taken }
    public init(repo: String, latest: Release? = nil, taken: String? = nil) { self.repo = repo; self.latest = latest; self.taken = taken }
}

public enum GitHub {
    /// Accepts "owner/repo" or any link to the repo.
    public static func repo(from text: String) -> String? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = t.range(of: "github.com/", options: .caseInsensitive) { t = String(t[r.upperBound...]) } else if t.contains("://") { return nil }
        let p = t.split(separator: "/").prefix(2).map(String.init)
        guard p.count == 2, p.allSatisfy({ $0.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil }) else { return nil }
        return p[0] + "/" + (p[1].hasSuffix(".git") ? String(p[1].dropLast(4)) : p[1])
    }

    public static func request(_ repo: String) -> URLRequest {
        var r = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=15")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        return r
    }

    /// The newest release that has an .ipa. Nil when there isn't one.
    public static func newest(_ data: Data, _ code: Int) throws -> Release? {
        if code == 404 { throw AppdbError.refused("GitHub has no public repo with that name.") }
        if code == 403 || code == 429 { throw AppdbError.refused("GitHub is limiting checks from this connection. Try again in an hour.") }
        guard code == 200, let all = try? JSONDecoder().decode(Loose.self, from: data) else { throw AppdbError.refused("GitHub isn't answering properly. Try again later.") }
        let dates = ISO8601DateFormatter()
        return all.items.filter { !$0["draft"].bool }.lazy.compactMap { r -> Release? in
            guard let tag = r["tag_name"].string, let a = r["assets"].items.first(where: { $0["name"].string?.lowercased().hasSuffix(".ipa") == true }),
                  let url = a["browser_download_url"].webURL, url.host == "github.com" else { return nil }
            return Release(tag: tag, file: a["name"].string ?? "", url: url, bytes: Int64(a["size"].int ?? 0), date: r["published_at"].string.flatMap(dates.date) ?? .distantPast, notes: r["body"].string.map { String($0.prefix(4000)) })
        }.first
    }

    /// App Installer's own releases end in the build number, as in v2.0-14.
    public static func buildNumber(_ tag: String) -> Int? { tag.split(separator: "-").last.flatMap { Int($0) } }
}
