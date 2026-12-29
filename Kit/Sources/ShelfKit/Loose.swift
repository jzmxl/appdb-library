import Foundation

/// appdb sends the same field as a number, as text, as yes/no or as null. This reads any of them.
public enum Loose: Decodable, Equatable, Sendable {
    case text(String), number(Double), flag(Bool), list([Loose]), object([String: Loose]), nothing

    public init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        if box.decodeNil() { self = .nothing }
        else if let v = try? box.decode(Bool.self) { self = .flag(v) }
        else if let v = try? box.decode(Double.self) { self = .number(v) }
        else if let v = try? box.decode(String.self) { self = .text(v) }
        else if let v = try? box.decode([Loose].self) { self = .list(v) }
        else { self = .object(try box.decode([String: Loose].self)) }
    }

    public subscript(_ key: String) -> Loose {
        if case .object(let o) = self { return o[key] ?? .nothing }
        return .nothing
    }

    public var items: [Loose] { if case .list(let l) = self { return l }; return [] }

    /// Text, or nil when missing or empty.
    public var string: String? {
        switch self {
        case .text(let t): return t.isEmpty ? nil : t
        case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : String(n)
        case .flag(let f): return f ? "true" : "false"
        default: return nil
        }
    }

    public var int: Int? {
        switch self {
        case .number(let n): return n.isFinite && abs(n) < 1e15 ? Int(n) : nil
        case .text(let t): return Int(t.trimmingCharacters(in: .whitespaces))
        case .flag(let f): return f ? 1 : 0
        default: return nil
        }
    }

    public var bool: Bool {
        switch self {
        case .flag(let f): return f
        case .number(let n): return n != 0
        case .text(let t): return ["1", "true", "yes"].contains(t.lowercased())
        default: return false
        }
    }

    public var date: Date? {
        if let i = int { return i > 0 ? Date(timeIntervalSince1970: TimeInterval(i > 100_000_000_000 ? i / 1000 : i)) : nil }
        guard let s = string else { return nil }
        if let d = ISO8601DateFormatter().date(from: s) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        for style in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd"] { f.dateFormat = style; if let d = f.date(from: s) { return d } }
        return nil
    }

    /// Only a web address that is safe to open: https with a host.
    public var webURL: URL? {
        guard let s = string, let u = URL(string: s), u.scheme?.lowercased() == "https", u.host?.isEmpty == false else { return nil }
        return u
    }

    /// `params` arrives as JSON packed inside text.
    public var unpacked: Loose {
        guard case .text(let t) = self else { return self }
        return (try? JSONDecoder().decode(Loose.self, from: Data(t.utf8))) ?? .nothing
    }
}

/// appdb's messages can hold HTML. Shown as plain words.
public func plainWords(_ html: String) -> String {
    var s = html.replacingOccurrences(of: "<br[^>]*>", with: "\n", options: .regularExpression)
    s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
    for (code, char) in [("&nbsp;", " "), ("&quot;", "\""), ("&#39;", "'"), ("&#039;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] {
        s = s.replacingOccurrences(of: code, with: char)
    }
    return s.trimmingCharacters(in: .whitespacesAndNewlines)
}
