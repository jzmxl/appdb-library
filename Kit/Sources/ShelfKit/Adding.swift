import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// How appdb is getting on with an app that was just sent to it.
public struct Check: Equatable, Sendable {
    public var id: String
    public var words: String
    public var finished: Bool
    public var failed: Bool { words.range(of: "error", options: .caseInsensitive) != nil }

    init?(_ j: Loose) {
        guard let id = j["id"].string else { return nil }
        self.id = id; words = plainWords(j["status"].string ?? ""); finished = j["is_finished"].bool
    }
}

public struct Usage: Equatable, Sendable {
    public var used: Int64, limit: Int64
    public init(used: Int64, limit: Int64) { self.used = used; self.limit = limit }
}

/// An app appdb believes is on the phone. With a free account each one uses up a slot.
public struct ActiveApp: Identifiable, Equatable, Sendable {
    public var id: String, name: String, bundleID: String, icon: URL?
    public init(id: String, name: String, bundleID: String, icon: URL? = nil) { self.id = id; self.name = name; self.bundleID = bundleID; self.icon = icon }
    init?(_ j: Loose) {
        guard let id = j["installation_history_uuid"].string else { return nil }
        self.id = id; bundleID = j["bundle_id"].string ?? ""; name = j["name"].string ?? bundleID; icon = j["icon_uri"].webURL
    }
}

/// Changes appdb can make to an app while it signs it.
public struct InstallOptions: Codable, Equatable, Sendable {
    public var name = "", copyID = ""
    public var removeExtensions = false, proMotion = false, push = false, jit = false, appGroups = false
    public init() {}

    public var isPlain: Bool { self == InstallOptions() }
    /// Why these can't be used yet.
    public var problem: String? { copyID.isEmpty || copyID.range(of: "^[a-zA-Z]{5}$", options: .regularExpression) != nil ? nil : "The copy's ID must be exactly 5 letters." }

    var fields: [String: String] {
        var f: [String: String] = [:]
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { f["name"] = trimmed }
        if !copyID.isEmpty { f["alongside"] = copyID }
        for (key, on) in [("remove_plugins", removeExtensions), ("enable_promotion", proMotion), ("push", push), ("use_jit_support", jit), ("patch_groups", appGroups)] where on { f[key] = "true" }
        return Dictionary(uniqueKeysWithValues: f.map { ("enable_features[\($0.key)]", $0.value) })
    }
}

extension AppdbClient {
    /// appdb's own site makes up a 40-character name for each upload, then asks after it by that name.
    public static func newJob() -> String { String((0..<40).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! }) }

    /// Writes the upload to a file piece by piece, so a big app never has to fit in memory.
    public func prepareUpload(of ipa: URL, job: String, into body: URL) throws -> URLRequest {
        let edge = "shelf-" + job
        var head = ""
        for (k, v) in [("lt", token ?? ""), ("lang", "en"), ("brand", "appdb"), ("job_id", job)] { head += "--\(edge)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n" }
        let safe = ipa.lastPathComponent.map { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) ? String($0) : "_" }.joined()
        head += "--\(edge)\r\nContent-Disposition: form-data; name=\"ipa\"; filename=\"\(safe.lowercased().hasSuffix(".ipa") ? safe : safe + ".ipa")\"\r\nContent-Type: application/octet-stream\r\n\r\n"
        try Data(head.utf8).write(to: body)
        let from = try FileHandle(forReadingFrom: ipa), to = try FileHandle(forWritingTo: body)
        defer { try? from.close(); try? to.close() }
        try to.seekToEnd()
        while let piece = try from.read(upToCount: 1 << 20), !piece.isEmpty { try to.write(contentsOf: piece) }
        try to.write(contentsOf: Data("\r\n--\(edge)--\r\n".utf8))
        var r = URLRequest(url: Self.base.appendingPathComponent("add_ipa", isDirectory: true), timeoutInterval: 900)
        r.httpMethod = "POST"
        r.setValue("multipart/form-data; boundary=\(edge)", forHTTPHeaderField: "Content-Type")
        return r
    }

    /// Checks appdb's answer to an upload.
    public func accept(_ data: Data, _ code: Int) throws {
        if code == 413 { throw AppdbError.refused("appdb says this file is too big.") }
        _ = try read(data, code)
    }

    /// appdb fetches the .ipa from the link itself.
    public func add(link: URL, job: String) async throws { _ = try await ask("add_ipa", ["url": link.absoluteString, "job_id": job], wait: 180) }
    public func checks() async throws -> [Check] { try await ask("get_ipa_analyze_jobs")["data"].items.compactMap(Check.init) }
    public func delete(_ build: Build) async throws { _ = try await ask("delete_ipa", ["id": "\(build.id)"]) }
    public func active() async throws -> [ActiveApp] { try await ask("get_active_apps")["data"].items.compactMap(ActiveApp.init) }
    public func markDeleted(_ apps: [ActiveApp]) async throws {
        guard !apps.isEmpty else { return }
        _ = try await ask("set_apps_removed", Dictionary(uniqueKeysWithValues: apps.enumerated().map { ("installation_history_uuids[\($0.offset)]", $0.element.id) }))
    }
    public func cancel(_ uuid: String) async throws { _ = try await ask("cancel_command", ["uuid": uuid]) }
    public func clearQueue() async throws { _ = try await ask("clear") }
    public func usage() async throws -> Usage? {
        let u = try await ask("get_customer_profile")["data"]["usage"]["private_ipa_storage"]
        guard let used = u["used_bytes"].int, let limit = u["limit_bytes"].int, limit > 0 else { return nil }
        return Usage(used: Int64(used), limit: Int64(limit))
    }
}
