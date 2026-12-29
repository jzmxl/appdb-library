import Foundation

public struct TooBig: Error, LocalizedError {
    public var errorDescription: String? { "This app is too big to change its icon on the phone." }
}

/// Gives an .ipa a different icon. The rest of the file is copied across untouched.
public enum Dress {
    /// The picture files iOS looks for, with their width in pixels.
    public static let sizes: [(name: String, side: Int)] = [("ShelfIcon60x60@2x.png", 120), ("ShelfIcon60x60@3x.png", 180), ("ShelfIcon76x76@2x~ipad.png", 152), ("ShelfIcon83.5x83.5@2x~ipad.png", 167)]
    private static let kept = "AppInstallerOriginalIcons"
    private static let keys = ["CFBundleIcons", "CFBundleIcons~ipad", "CFBundleIconFiles", "CFBundleIconFiles~ipad", "CFBundleIconFile", "CFBundleIconName"]

    /// `pictures` is keyed by the names in `sizes`. Nil puts the app's own icon back.
    public static func change(_ ipa: URL, pictures: [String: Data]?, to out: URL) throws {
        let zip = try Zip(ipa)
        guard let e = IpaFile.plist(in: zip) else { throw NotAnApp() }
        guard var info = try PropertyListSerialization.propertyList(from: Data(zip.unpack(e)), format: nil) as? [String: Any] else { throw NotAnApp() }
        let folder = Array(e.raw.dropLast("Info.plist".utf8.count))
        let ours = Set(sizes.map { folder + Array($0.name.utf8) })

        // The app's own settings stay inside the file, so the icon can always be put back.
        let original = info[kept] as? [String: Any] ?? info.filter { keys.contains($0.key) }
        for k in keys { info[k] = original[k] }
        var added: [(name: [UInt8], data: Data)] = []
        if let pictures {
            info[kept] = original
            func icons(_ old: Any?, _ files: [String]) -> [String: Any] {
                var d = old as? [String: Any] ?? [:]
                d["CFBundlePrimaryIcon"] = ["CFBundleIconFiles": files] as [String: Any]
                return d
            }
            info["CFBundleIcons"] = icons(original["CFBundleIcons"], ["ShelfIcon60x60"])
            info["CFBundleIcons~ipad"] = icons(original["CFBundleIcons~ipad"] ?? original["CFBundleIcons"], ["ShelfIcon60x60", "ShelfIcon76x76", "ShelfIcon83.5x83.5"])
            for k in keys.dropFirst(2) { info[k] = nil }
            for s in sizes { if let d = pictures[s.name] { added.append((folder + Array(s.name.utf8), d)) } }
            guard added.count == sizes.count else { throw NotAnApp() }
        } else { info[kept] = nil }
        added.append((e.raw, try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)))
        try zip.rebuild(leavingOut: ours.union([e.raw]), adding: added, to: out)
    }
}

extension Zip {
    /// Writes the zip again without some files and with others added. Packed data is copied as it is, never unpacked.
    func rebuild(leavingOut gone: Set<[UInt8]>, adding: [(name: [UInt8], data: Data)], to url: URL) throws {
        try Data().write(to: url)
        let out = try FileHandle(forWritingTo: url)
        defer { try? out.close() }
        var at = 0, list = Data(), count = 0
        func put(_ d: Data) throws { try out.write(contentsOf: d); at += d.count }
        func n(_ v: Int, _ size: Int) -> [UInt8] { (0..<size).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } }

        let order = entries.sorted { $0.offset < $1.offset }
        for (i, e) in order.enumerated() {
            // Each file runs up to where the next begins, which takes in any trailing notes about its size.
            let end = i + 1 < order.count ? order[i + 1].offset : listStart
            guard end > e.offset, try start(e) + e.packed <= end else { throw BadZip() }
            if gone.contains(e.raw) { continue }
            var record = e.record
            record.replaceSubrange(42..<46, with: n(at, 4))
            list.append(contentsOf: record); count += 1
            var from = e.offset
            while from < end { let d = Data(try slice(from, min(1 << 20, end - from))); try put(d); from += d.count }
            guard at < 0xffff_ff00 else { throw TooBig() }
        }
        for f in adding {
            let sum = Int(Self.checksum([UInt8](f.data))), size = f.data.count
            let flags = f.name.contains { $0 > 127 } ? 0x800 : 0
            let shared = n(flags, 2) + n(0, 2) + n(0, 2) + n(0x5c21, 2) + n(sum, 4) + n(size, 4) + n(size, 4) + n(f.name.count, 2) + n(0, 2)
            list.append(contentsOf: n(0x0201_4b50, 4) + n(0x0314, 2) + n(20, 2) + shared + n(0, 2) + n(0, 2) + n(0, 2) + n(0o100644 << 16, 4) + n(at, 4) + f.name)
            count += 1
            try put(Data(n(0x0403_4b50, 4) + n(20, 2) + shared + f.name) + f.data)
        }
        guard count < 0xffff, at + list.count < 0xffff_ff00 else { throw TooBig() }
        let begins = at
        try put(list)
        try put(Data(n(0x0605_4b50, 4) + n(0, 4) + n(count, 2) + n(count, 2) + n(list.count, 4) + n(begins, 4) + n(0, 2)))
    }
}
