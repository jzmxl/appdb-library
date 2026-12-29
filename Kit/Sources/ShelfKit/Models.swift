import Foundation

/// One uploaded build in the personal library.
public struct Build: Identifiable, Equatable, Hashable, Sendable {
    public var id: Int
    public var name: String
    public var bundleID: String
    public var version: String
    public var bytes: Int64
    public var added: Date?
    public var minimumIOS: String?
    public var icon: URL?
    public var ticket: String?
    /// Why appdb will not install it, in appdb's words.
    public var refusal: String?
    /// Its place in appdb's own list, where 0 is the newest. appdb doesn't always send dates, but always sends this order.
    public var place: Int = 0

    public init(id: Int, name: String, bundleID: String, version: String, bytes: Int64 = 0, added: Date? = nil,
                minimumIOS: String? = nil, icon: URL? = nil, ticket: String? = nil, refusal: String? = nil, place: Int = 0) {
        self.place = place
        self.id = id; self.name = name; self.bundleID = bundleID; self.version = version; self.bytes = bytes
        self.added = added; self.minimumIOS = minimumIOS; self.icon = icon; self.ticket = ticket; self.refusal = refusal
    }

    init?(_ j: Loose) {
        guard let id = j["id"].int else { return nil }
        self.id = id
        bundleID = j["bundle_id"].string ?? ""
        name = j["name"].string ?? (bundleID.isEmpty ? "App \(id)" : bundleID)
        version = j["bundle_version"].string ?? j["version"].string ?? ""
        bytes = Int64(j["size"].int ?? 0)
        added = j["updated_at"].date ?? j["added_at"].date ?? j["created_at"].date ?? j["added"].date
        minimumIOS = j["min_ios_version"].string
        icon = j["icon_uri"].webURL
        let t = j["installation_ticket"].string
        ticket = t == "0" || t == "false" ? nil : t
        refusal = j["no_installation_ticket_failure_reason"]["translated"].string.map(plainWords)
        if ticket == nil && refusal == nil { refusal = "appdb hasn't made this app installable yet." }
        if ticket != nil && j["is_compatible"]["result"].string == "false" {
            refusal = j["is_compatible"]["reason"].string.map(plainWords) ?? "appdb says this app doesn't work on this iPhone."
        }
    }
}

/// One line of appdb's installation history.
public struct PastInstall: Equatable, Sendable {
    public var uuid: String
    public var buildID: Int
    public var name: String
    public var version: String
    public var date: Date
    /// Why it failed, if it did.
    public var error: String?
    public var bytes: Int64 = 0

    public init(uuid: String = "", buildID: Int, name: String, version: String, date: Date, error: String? = nil, bytes: Int64 = 0) {
        self.bytes = bytes
        self.uuid = uuid; self.buildID = buildID; self.name = name; self.version = version; self.date = date; self.error = error
    }

    init?(_ j: Loose) {
        guard let when = j["queued_at"].date else { return nil }
        let o = j["object"]
        uuid = j["uuid"].string ?? ""; buildID = o["id"].int ?? 0; name = o["name"].string ?? ""; version = o["version"].string ?? ""; date = when
        error = j["error"].string.map(plainWords)
        bytes = Int64(o["size"].int ?? 0)
        if let v = j["version"].string { version = v }
    }
}

/// The phone this login belongs to, as appdb knows it.
/// appdb's reply also carries signing certificates and their passwords. Those are never read or kept.
public struct LinkedPhone: Equatable, Sendable {
    public var model: String?
    public var email: String?
    public var method: String?
    public var notices: [String]
    /// When appdb PLUS runs out, how many free installs are left without it, and anything wrong with the certificate.
    public var plusUntil: Date?
    public var freeInstallsLeft: Int?
    public var certificateProblem: String?

    public init(model: String?, email: String?, method: String?, notices: [String] = [], plusUntil: Date? = nil, freeInstallsLeft: Int? = nil, certificateProblem: String? = nil) {
        self.model = model; self.email = email; self.method = method; self.notices = notices
        self.plusUntil = plusUntil; self.freeInstallsLeft = freeInstallsLeft; self.certificateProblem = certificateProblem
    }

    init(_ j: Loose) {
        model = j["nice_idevice_model"].string ?? j["model"].string ?? j["name"].string
        email = j["email"].string
        switch j["app_installation_method"].string {
        case "enterprise": method = "appdb's free certificate"
        case "certificate": method = "Your own certificate"
        case "dev_account": method = "Your Apple developer account"
        case "shared_dev_account": method = "A shared developer account"
        case "free_dev_account": method = "Your free Apple account"
        default: method = nil
        }
        method = j["signing_with"].string.map(plainWords) ?? method
        plusUntil = j["plus_till"].date
        freeInstallsLeft = j["free_signs_left"].int
        certificateProblem = (j["p12_validation_error"].string ?? j["provision_validation_error"].string).map(plainWords)
        notices = j["important_messages"].items.compactMap { $0["message"].string.map(plainWords) }.filter { !$0.isEmpty }
    }
}

/// What appdb says about an install that is under way.
public struct Command: Equatable, Sendable {
    public var uuid: String
    public var status: String
    public var manifest: URL?
    /// A direct link to the signed .ipa, when one was asked for.
    public var file: URL?
    public var finished: Bool
    public var error: String?

    public init(uuid: String, status: String, manifest: URL? = nil, finished: Bool = false, error: String? = nil) {
        self.uuid = uuid; self.status = status; self.manifest = manifest; self.finished = finished; self.error = error
    }

    init(_ j: Loose) {
        let p = j["params"].unpacked
        uuid = j["uuid"].string ?? ""
        status = (j["status"].string ?? "").lowercased()
        manifest = p["manifest_uri"].webURL
        file = Self.link(p) ?? Self.link(j)
        finished = p["is_installation_finished"].bool
        error = p["error"].string.map(plainWords)
    }

    /// appdb doesn't document where the link is, so this takes any address that ends in .ipa, then any field named for one.
    private static func link(_ j: Loose) -> URL? {
        guard case .object(let o) = j else { return nil }
        let links = o.sorted { $0.key < $1.key }.compactMap { k, v in v.webURL.map { (k.lowercased(), $0) } }
        return links.first { $0.1.pathExtension.lowercased() == "ipa" }?.1
            ?? links.first { k, _ in (k.contains("ipa") || k.contains("download")) && !k.contains("manifest") && !k.contains("icon") && !k.contains("image") }?.1
    }
}
