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
    public var errorDescription: String? { "This isn't an iPhone app file. It needs to be an .ipa." }
}

public enum IpaFile {
    private struct Entry { var name: String, method: Int, sum: Int, packed: Int, full: Int, offset: Int }

    public static func read(_ url: URL) throws -> IpaInfo {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = Int(try file.seekToEnd())
        do {
            let entries = try list(file, size)
            guard let plistEntry = entries.first(where: { e in
                let p = e.name.split(separator: "/", omittingEmptySubsequences: false)
                return p.count == 3 && p[0] == "Payload" && p[1].hasSuffix(".app") && p[2] == "Info.plist"
            }) else { throw NotAnApp() }
            let data = Data(try unpack(plistEntry, file, size))
            guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let bundleID = info["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { throw NotAnApp() }
            func text(_ k: String) -> String? { (info[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
            let folder = plistEntry.name.dropLast("Info.plist".count)
            let icons = ((info["CFBundleIcons"] as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any])?["CFBundleIconFiles"] as? [String] ?? info["CFBundleIconFiles"] as? [String] ?? []
            let picture = entries.filter { e in e.name.lowercased().hasSuffix(".png") && e.full < 2_000_000 && icons.contains { e.name.hasPrefix(folder + $0) } }.max { $0.full < $1.full }
            return IpaInfo(name: text("CFBundleDisplayName") ?? text("CFBundleName") ?? url.deletingPathExtension().lastPathComponent, bundleID: bundleID,
                           version: text("CFBundleShortVersionString") ?? text("CFBundleVersion") ?? "", build: text("CFBundleVersion") ?? "",
                           minimumIOS: text("MinimumOSVersion"), bytes: Int64(size), icon: picture.flatMap { try? Data(unpack($0, file, size)) })
        } catch { throw NotAnApp() }
    }

    private static let table: [UInt32] = (0..<256).map { i in (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xedb8_8320 ^ (c >> 1) : c >> 1 } }
    private static func checksum(_ b: [UInt8]) -> UInt32 { ~b.reduce(0xffff_ffff) { table[Int(($0 ^ UInt32($1)) & 0xff)] ^ ($0 >> 8) } }

    private static func bytes(_ f: FileHandle, _ at: Int, _ count: Int) throws -> [UInt8] {
        guard at >= 0, count >= 0 else { throw BadZip() }
        try f.seek(toOffset: UInt64(at))
        let d = try f.read(upToCount: count) ?? Data()
        guard d.count == count else { throw BadZip() }
        return [UInt8](d)
    }
    private static func n(_ b: [UInt8], _ at: Int, _ size: Int) -> Int { (0..<size).reduce(0) { $0 | Int(b[at + $1]) << (8 * $1) } }

    private static func list(_ f: FileHandle, _ size: Int) throws -> [Entry] {
        let tail = min(size, 65_557)
        guard tail >= 22 else { throw BadZip() }
        let end = try bytes(f, size - tail, tail)
        guard let at = stride(from: tail - 22, through: 0, by: -1).first(where: { n(end, $0, 4) == 0x0605_4b50 }) else { throw BadZip() }
        var length = n(end, at + 12, 4), start = n(end, at + 16, 4)
        // Very large files keep the real numbers in a second record.
        if start == 0xffff_ffff || length == 0xffff_ffff, at >= 20, n(end, at - 20, 4) == 0x0706_4b50 {
            let big = try bytes(f, n(end, at - 12, 7), 56)
            guard n(big, 0, 4) == 0x0606_4b50 else { throw BadZip() }
            length = n(big, 40, 7); start = n(big, 48, 7)
        }
        guard length < 64_000_000, start + length <= size else { throw BadZip() }
        let all = try bytes(f, start, length)
        var found: [Entry] = [], p = 0
        while p + 46 <= all.count, n(all, p, 4) == 0x0201_4b50 {
            let nameLength = n(all, p + 28, 2), extra = n(all, p + 30, 2), note = n(all, p + 32, 2)
            guard p + 46 + nameLength + extra <= all.count else { throw BadZip() }
            var e = Entry(name: String(decoding: all[(p + 46)..<(p + 46 + nameLength)], as: UTF8.self), method: n(all, p + 10, 2), sum: n(all, p + 16, 4), packed: n(all, p + 20, 4), full: n(all, p + 24, 4), offset: n(all, p + 42, 4))
            var x = p + 46 + nameLength
            let stop = x + extra
            while x + 4 <= stop {
                let id = n(all, x, 2), len = n(all, x + 2, 2)
                var q = x + 4
                x = q + len
                guard id == 1, x <= stop else { continue }
                if e.full == 0xffff_ffff, q + 8 <= x { e.full = n(all, q, 7); q += 8 }
                if e.packed == 0xffff_ffff, q + 8 <= x { e.packed = n(all, q, 7); q += 8 }
                if e.offset == 0xffff_ffff, q + 8 <= x { e.offset = n(all, q, 7) }
            }
            found.append(e)
            p += 46 + nameLength + extra + note
        }
        return found
    }

    private static func unpack(_ e: Entry, _ f: FileHandle, _ size: Int) throws -> [UInt8] {
        guard e.full <= 8_000_000, e.packed <= 8_000_000, e.offset + 30 <= size else { throw BadZip() }
        let head = try bytes(f, e.offset, 30)
        guard n(head, 0, 4) == 0x0403_4b50 else { throw BadZip() }
        let raw = try bytes(f, e.offset + 30 + n(head, 26, 2) + n(head, 28, 2), e.packed)
        let out: [UInt8]
        switch e.method {
        case 0: out = raw
        case 8: out = try inflate(raw, limit: 8_000_000)
        default: throw BadZip()
        }
        // Each file in a zip carries a checksum. Damaged contents stop here, before anything tries to make sense of them.
        guard checksum(out) == UInt32(e.sum) else { throw BadZip() }
        return out
    }
}
