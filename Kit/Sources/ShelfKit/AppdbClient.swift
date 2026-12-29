import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum AppdbError: Error, Equatable, LocalizedError {
    /// No signal, a timeout, or appdb not answering. Worth another try.
    case offline
    case signedOut(String)
    case refused(String)
    case unreadable

    public var errorDescription: String? {
        switch self {
        case .offline: return "Can't reach appdb. Check your connection and try again."
        case .signedOut(let m), .refused(let m): return m
        case .unreadable: return "appdb sent something this app doesn't understand. Try again in a minute."
        }
    }
}

public struct StartedInstall: Equatable, Sendable {
    public var uuid: String
    /// True when appdb sends the app itself. False when this app has to open iOS's install prompt.
    public var isPushed: Bool
    /// Its line in the installation history, so an install that never happened can be left out.
    public var history: String?
    public init(uuid: String, isPushed: Bool, history: String? = nil) { self.uuid = uuid; self.isPushed = isPushed; self.history = history }
}

public struct AppdbClient: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)

    static let base = URL(string: "https://api.dbservices.to/v1.7/")!
    static let pageLength = 25
    public var token: String?
    let transport: Transport

    public init(token: String?, transport: @escaping Transport) { self.token = token; self.transport = transport }

    // MARK: Calls

    /// Swaps the 8-character code from appdb's devices page for a login.
    public static func signIn(code: String, transport: @escaping Transport) async throws -> String {
        let reply = try await AppdbClient(token: nil, transport: transport).ask("link", ["type": "control", "link_code": code])
        guard let token = reply["data"]["link_token"].string else { throw AppdbError.unreadable }
        return token
    }

    public func library() async throws -> [Build] {
        var found: [Build] = [], seen = Set<Int>(), start = 0
        for _ in 0..<80 {
            let reply = try await ask("get_ipas", ["start": "\(start)", "length": "\(Self.pageLength)"])
            guard case .list(let page) = reply["data"] else { throw AppdbError.unreadable }
            var fresh = page.compactMap(Build.init).filter { seen.insert($0.id).inserted }
            for i in fresh.indices { fresh[i].place = found.count + i }
            found += fresh
            start += page.count
            if fresh.isEmpty { break }
            if let total = reply["total"].int { if start >= total { break } } else if page.count < Self.pageLength { break }
        }
        return found
    }

    public func history() async throws -> [PastInstall] {
        try await ask("get_installation_history", ["start": "0", "length": "200"])["data"].items.compactMap(PastInstall.init)
    }

    /// Goes further back, for statistics.
    public func longHistory() async throws -> [PastInstall] {
        var all: [PastInstall] = [], seen = Set<String>(), start = 0
        for _ in 0..<10 {
            let page = try await ask("get_installation_history", ["start": "\(start)", "length": "200"])["data"].items
            let fresh = page.compactMap(PastInstall.init).filter { $0.uuid.isEmpty || seen.insert($0.uuid).inserted }
            all += fresh; start += page.count
            if fresh.isEmpty { break }
        }
        return all
    }

    /// The names and kinds of the fields appdb sends for a library app, for fault finding. Only dates are shown, nothing private.
    public func shape() async throws -> [String] {
        guard case .object(let o) = try await ask("get_ipas", ["start": "0", "length": "1"])["data"].items.first ?? .nothing else { return ["no apps"] }
        return o.sorted { $0.key < $1.key }.map { k, v in
            let dated = k.hasSuffix("_at") || k.contains("date") || k == "added"
            switch v {
            case .text(let t): return "\(k): text" + (dated ? " \(t)" : "")
            case .number(let n): return "\(k): number" + (dated ? " \(Int(n))" : "")
            case .flag: return "\(k): yes/no"
            case .list: return "\(k): list"
            case .object: return "\(k): group"
            case .nothing: return "\(k): empty"
            }
        }
    }

    public func phone() async throws -> LinkedPhone { LinkedPhone(try await ask("get_configuration")["data"]) }

    public func install(_ build: Build, options: InstallOptions = InstallOptions()) async throws -> StartedInstall {
        guard let ticket = build.ticket else { throw AppdbError.refused(build.refusal ?? "appdb can't install this app.") }
        let data = try await ask("install", ["type": "universal", "id": "\(build.id)", "installation_ticket": ticket, "as_ipa_file": "0"].merging(options.fields) { a, _ in a })["data"]
        guard let uuid = data["command_uuid"].string else { throw AppdbError.unreadable }
        return StartedInstall(uuid: uuid, isPushed: data["installation_type"].string == "push", history: data["installation_history_uuid"].string)
    }

    /// Asks appdb for a signed copy of a library app as a file, instead of an install.
    public func requestFile(_ build: Build) async throws -> StartedInstall {
        guard let ticket = build.ticket else { throw AppdbError.refused(build.refusal ?? "appdb can't sign this app.") }
        let data = try await ask("install", ["type": "universal", "id": "\(build.id)", "installation_ticket": ticket, "as_ipa_file": "1"])["data"]
        guard let uuid = data["command_uuid"].string else { throw AppdbError.unreadable }
        return StartedInstall(uuid: uuid, isPushed: false, history: data["installation_history_uuid"].string)
    }

    /// Waits for that copy to be signed, then says where it is. `open` fetches a plain web address, without the login.
    public func fileLink(_ started: StartedInstall, open: @Sendable (URL) async throws -> Data, pause: @Sendable (Double) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1e9)) }) async throws -> URL {
        var lost = 0, after = 0
        for _ in 0..<300 {
            try await pause(2)
            let commands: [Command]
            do { commands = try await status(since: started.uuid); lost = 0 }
            catch AppdbError.offline { lost += 1; if lost >= 60 { throw AppdbError.offline }; continue }
            let mine = commands.filter { $0.uuid == started.uuid }, look = mine.isEmpty ? commands : mine
            if let bad = look.first(where: { $0.status.contains("failed") }) { throw AppdbError.refused(bad.error ?? "appdb couldn't sign this app and didn't say why.") }
            let ok = look.filter { $0.status == "ok" }
            if let u = ok.compactMap(\.file).first { return u }
            if let m = ok.compactMap(\.manifest).first, let d = try? await open(m), let u = Self.package(in: d) { return u }
            if !ok.isEmpty { after += 1; if after > 5 { break } }
        }
        throw AppdbError.refused("appdb didn't give the file back.")
    }

    /// The .ipa's address inside the list iOS uses to install it.
    static func package(in manifest: Data) -> URL? {
        guard let p = try? PropertyListSerialization.propertyList(from: manifest, format: nil) as? [String: Any], let items = p["items"] as? [[String: Any]] else { return nil }
        let assets = items.flatMap { $0["assets"] as? [[String: Any]] ?? [] }
        return assets.first { $0["kind"] as? String == "software-package" }.flatMap { Loose.text($0["url"] as? String ?? "").webURL }
    }

    public func status(since uuid: String) async throws -> [Command] {
        try await ask("get_status", ["since_uuid": uuid])["data"].items.map(Command.init)
    }

    // MARK: Plumbing

    static let signedOutCodes: Set<String> = ["ERROR_NO_DEVICE_LINKED", "ERROR_BROKEN_LINK_TOKEN", "ERROR_INVALID_LINK_TOKEN",
                                              "ERROR_LINK_TOKEN_EXPIRED", "ERROR_DEVICE_IS_NOT_LINKED"]

    /// Everything goes in the body of an https request, so the login is never part of a web address.
    func request(_ action: String, _ fields: [String: String]) -> URLRequest {
        var all = fields
        all["lang"] = "en"; all["brand"] = "appdb"
        if let token { all["lt"] = token }
        var r = URLRequest(url: Self.base.appendingPathComponent(action, isDirectory: true), timeoutInterval: 30)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(all.sorted { $0.key < $1.key }.map { "\(escape($0.key))=\(escape($0.value))" }.joined(separator: "&").utf8)
        return r
    }

    func ask(_ action: String, _ fields: [String: String] = [:], wait: TimeInterval = 30) async throws -> Loose {
        let data: Data, code: Int
        var sending = request(action, fields)
        sending.timeoutInterval = wait
        do { (data, code) = try await transport(sending) }
        catch is CancellationError { throw CancellationError() }
        catch { if Task.isCancelled { throw CancellationError() }; throw AppdbError.offline }
        return try read(data, code)
    }

    func read(_ data: Data, _ code: Int) throws -> Loose {
        guard let reply = try? JSONDecoder().decode(Loose.self, from: data), case .object = reply else {
            throw code >= 500 ? AppdbError.offline : AppdbError.unreadable
        }
        if reply["success"].bool { return reply }
        let first = reply["errors"].items.first ?? .nothing
        let id = first["code"].string ?? ""
        let words = first["translated"].string.map(plainWords)
        if Self.signedOutCodes.contains(id) { throw AppdbError.signedOut("appdb no longer accepts this sign-in. Get a new code to carry on.") }
        if id == "ERROR_MAINTENANCE_MODE" { throw AppdbError.refused("appdb is down for maintenance. Try again later.") }
        if id == "ERROR_MUST_UPGRADE" { throw AppdbError.refused("appdb has changed how apps connect to it, so App Installer needs an update.") }
        throw AppdbError.refused(words ?? "appdb said no without giving a reason.")
    }
}

func escape(_ s: String) -> String {
    s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? ""
}

/// Opens iOS's own "would like to install" prompt.
public func installPrompt(for manifest: URL) -> URL? {
    URL(string: "itms-services://?action=download-manifest&url=" + escape(manifest.absoluteString))
}

/// Spaces and a stray label around a pasted code are dropped. Capitals matter, so they are left alone.
public func tidyCode(_ raw: String) -> String { raw.components(separatedBy: .whitespacesAndNewlines).joined() }
