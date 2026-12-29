import Foundation

struct BadZip: Error {}

/// Unpacks the one kind of compression used inside .ipa files. Written out here so it runs, and is tested, anywhere.
func inflate(_ input: [UInt8], limit: Int) throws -> [UInt8] {
    var pos = 0, hold = 0, held = 0, out: [UInt8] = []
    func bits(_ n: Int) throws -> Int {
        while held < n {
            guard pos < input.count else { throw BadZip() }
            hold |= Int(input[pos]) << held; pos += 1; held += 8
        }
        let v = hold & ((1 << n) - 1)
        hold >>= n; held -= n
        return v
    }
    struct Codes { var count = [Int](repeating: 0, count: 16), symbol: [Int] = [] }
    func codes(_ lengths: [Int]) -> Codes {
        var c = Codes()
        lengths.forEach { c.count[$0] += 1 }
        c.count[0] = 0
        var start = [Int](repeating: 0, count: 16)
        for i in 1..<16 { start[i] = start[i - 1] + c.count[i - 1] }
        c.symbol = [Int](repeating: 0, count: lengths.count)
        for (s, l) in lengths.enumerated() where l > 0 { c.symbol[start[l]] = s; start[l] += 1 }
        return c
    }
    func read(_ c: Codes) throws -> Int {
        var code = 0, first = 0, index = 0
        for l in 1..<16 {
            code |= try bits(1)
            let n = c.count[l]
            if code - n < first { return c.symbol[index + code - first] }
            index += n; first = (first + n) << 1; code <<= 1
        }
        throw BadZip()
    }
    let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    let lengthMore = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    let backBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    let backMore = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    func block(_ letters: Codes, _ backs: Codes) throws {
        while true {
            let s = try read(letters)
            if s == 256 { return }
            if s < 256 { out.append(UInt8(s)) }
            else {
                guard s - 257 < 29 else { throw BadZip() }
                let length = lengthBase[s - 257] + (try bits(lengthMore[s - 257]))
                let d = try read(backs)
                guard d < 30 else { throw BadZip() }
                let back = backBase[d] + (try bits(backMore[d]))
                guard back <= out.count else { throw BadZip() }
                for _ in 0..<length { out.append(out[out.count - back]) }
            }
            if out.count > limit { throw BadZip() }
        }
    }
    while true {
        let last = try bits(1)
        switch try bits(2) {
        case 0:
            hold = 0; held = 0
            guard pos + 4 <= input.count else { throw BadZip() }
            let n = Int(input[pos]) | Int(input[pos + 1]) << 8
            pos += 4
            guard pos + n <= input.count, out.count + n <= limit else { throw BadZip() }
            out += input[pos..<pos + n]; pos += n
        case 1:
            let l = (0..<288).map { $0 < 144 ? 8 : $0 < 256 ? 9 : $0 < 280 ? 7 : 8 }
            try block(codes(l), codes([Int](repeating: 5, count: 30)))
        case 2:
            let nl = try bits(5) + 257, nd = try bits(5) + 1, nc = try bits(4) + 4
            var l = [Int](repeating: 0, count: 19)
            for i in 0..<nc { l[[16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15][i]] = try bits(3) }
            let small = codes(l)
            var all: [Int] = []
            while all.count < nl + nd {
                let s = try read(small)
                if s < 16 { all.append(s); continue }
                guard s > 16 || !all.isEmpty else { throw BadZip() }
                let value = s == 16 ? all[all.count - 1] : 0
                let times = s == 16 ? 3 + (try bits(2)) : s == 17 ? 3 + (try bits(3)) : 11 + (try bits(7))
                all += [Int](repeating: value, count: times)
            }
            guard all.count == nl + nd else { throw BadZip() }
            try block(codes(Array(all[..<nl])), codes(Array(all[nl...])))
        default: throw BadZip()
        }
        if last == 1 { return out }
    }
}
