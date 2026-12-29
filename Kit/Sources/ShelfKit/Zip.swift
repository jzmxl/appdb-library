import Foundation
#if canImport(Compression)
import Compression
#endif

/// Reads what is in a zip without unpacking all of it.
final class Zip {
    struct Entry { var name: String, method: Int, sum: Int, packed: Int, full: Int, offset: Int, raw: [UInt8] = [], record: [UInt8] = [] }
    let entries: [Entry]
    let size: Int
    /// Where the list of contents starts, which is where the files themselves end.
    let listStart: Int
    private let file: FileHandle

    init(_ url: URL) throws {
        file = try FileHandle(forReadingFrom: url)
        size = Int(try file.seekToEnd())
        (entries, listStart) = try Self.list(file, size)
    }
    deinit { try? file.close() }

    /// Where an entry's own bytes start.
    func start(_ e: Entry) throws -> Int {
        guard e.offset + 30 <= size else { throw BadZip() }
        let head = try Self.bytes(file, e.offset, 30)
        guard Self.n(head, 0, 4) == 0x0403_4b50 else { throw BadZip() }
        return e.offset + 30 + Self.n(head, 26, 2) + Self.n(head, 28, 2)
    }

    /// For small files, kept in memory.
    func unpack(_ e: Entry) throws -> [UInt8] {
        guard e.full <= 8_000_000, e.packed <= 8_000_000 else { throw BadZip() }
        let raw = try Self.bytes(file, start(e), e.packed), out: [UInt8]
        switch e.method {
        case 0: out = raw
        case 8: out = try inflate(raw, limit: 8_000_000)
        default: throw BadZip()
        }
        // Each file in a zip carries a checksum. Damaged contents stop here, before anything tries to make sense of them.
        guard Self.checksum(out) == UInt32(e.sum) else { throw BadZip() }
        return out
    }

    /// For big files, a piece at a time straight to disk.
    func extract(_ e: Entry, to url: URL) throws {
        let from = try start(e)
        guard e.packed >= 0, from + e.packed <= size else { throw BadZip() }
        try Data().write(to: url)
        let out = try FileHandle(forWritingTo: url)
        defer { try? out.close() }
        var sum: UInt32 = 0xffff_ffff, written = 0
        func write(_ d: Data) throws {
            written += d.count
            guard written <= e.full else { throw BadZip() }
            sum = d.reduce(sum) { Self.table[Int(($0 ^ UInt32($1)) & 0xff)] ^ ($0 >> 8) }
            try out.write(contentsOf: d)
        }
        try file.seek(toOffset: UInt64(from))
        var left = e.packed
        func piece() throws -> Data {
            guard left > 0 else { return Data() }
            guard let d = try file.read(upToCount: min(left, 1 << 20)), !d.isEmpty else { throw BadZip() }
            left -= d.count
            return d
        }
        switch e.method {
        case 0: while left > 0 { try write(piece()) }
        case 8:
            #if canImport(Compression)
            let room = 1 << 20, buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: room), s = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
            defer { buffer.deallocate(); s.deallocate() }
            guard compression_stream_init(s, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { throw BadZip() }
            defer { compression_stream_destroy(s) }
            var state = COMPRESSION_STATUS_OK
            while state == COMPRESSION_STATUS_OK {
                let d = try piece()
                let before = written
                try d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                    s.pointee.src_ptr = raw.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer(buffer)
                    s.pointee.src_size = d.count
                    repeat {
                        s.pointee.dst_ptr = buffer; s.pointee.dst_size = room
                        state = compression_stream_process(s, left == 0 ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
                        let got = room - s.pointee.dst_size
                        if got > 0 { try write(Data(bytes: buffer, count: got)) }
                    } while state == COMPRESSION_STATUS_OK && (s.pointee.src_size > 0 || s.pointee.dst_size == 0)
                }
                if d.isEmpty && written == before && state == COMPRESSION_STATUS_OK { throw BadZip() }
            }
            guard state == COMPRESSION_STATUS_END else { throw BadZip() }
            #else
            guard e.packed <= 64_000_000, e.full <= 64_000_000 else { throw BadZip() }
            try write(Data(inflate(Self.bytes(file, from, e.packed), limit: e.full)))
            #endif
        default: throw BadZip()
        }
        guard written == e.full, ~sum == UInt32(e.sum) else { throw BadZip() }
    }

    private static let table: [UInt32] = (0..<256).map { i in (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xedb8_8320 ^ (c >> 1) : c >> 1 } }
    func slice(_ at: Int, _ count: Int) throws -> [UInt8] { try Self.bytes(file, at, count) }
    static func checksum(_ b: [UInt8]) -> UInt32 { ~b.reduce(0xffff_ffff) { table[Int(($0 ^ UInt32($1)) & 0xff)] ^ ($0 >> 8) } }

    private static func bytes(_ f: FileHandle, _ at: Int, _ count: Int) throws -> [UInt8] {
        guard at >= 0, count >= 0 else { throw BadZip() }
        try f.seek(toOffset: UInt64(at))
        let d = try f.read(upToCount: count) ?? Data()
        guard d.count == count else { throw BadZip() }
        return [UInt8](d)
    }
    private static func n(_ b: [UInt8], _ at: Int, _ size: Int) -> Int { (0..<size).reduce(0) { $0 | Int(b[at + $1]) << (8 * $1) } }

    private static func list(_ f: FileHandle, _ size: Int) throws -> ([Entry], Int) {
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
            guard p + 46 + nameLength + extra + note <= all.count else { throw BadZip() }
            var e = Entry(name: String(decoding: all[(p + 46)..<(p + 46 + nameLength)], as: UTF8.self), method: n(all, p + 10, 2), sum: n(all, p + 16, 4), packed: n(all, p + 20, 4), full: n(all, p + 24, 4), offset: n(all, p + 42, 4))
            e.raw = Array(all[(p + 46)..<(p + 46 + nameLength)]); e.record = Array(all[p..<(p + 46 + nameLength + extra + note)])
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
        return (found, start)
    }
}
