import Foundation

/// The steps an app goes through on its way to your Home Screen, in order.
public enum StepKind: String, Codable, CaseIterable, Sendable { case download, upload, check, sign, install }

/// Times each step of one install as it happens.
public struct Track: Equatable, Sendable {
    public private(set) var kinds: [StepKind]
    public var bytes: Int64
    public private(set) var took: [StepKind: Double] = [:]
    public private(set) var current: StepKind?
    public private(set) var since: Date
    /// Real progress, for the steps that report it. It never goes backwards.
    public private(set) var fraction: Double?

    /// Set while appdb signs a copy before it can be downloaded, which adds a signing's worth of waiting.
    public var signsFirst = false
    public func usual(_ k: StepKind, _ guess: Guess) -> Double { guess.seconds(k, bytes) + (k == .download && signsFirst ? guess.seconds(.sign, bytes) : 0) }

    public init(_ kinds: [StepKind], bytes: Int64, now: Date = Date()) { self.kinds = kinds; self.bytes = bytes; since = now }

    public mutating func begin(_ k: StepKind, now: Date = Date()) {
        guard current != k else { return }
        finish(now: now)
        if !kinds.contains(k) { kinds = StepKind.allCases.filter { kinds.contains($0) || $0 == k } }
        current = k; since = now; fraction = nil
    }
    public mutating func finish(now: Date = Date()) {
        if let c = current { took[c, default: 0] += max(0, now.timeIntervalSince(since)) }
        current = nil; fraction = nil
    }
    /// Starts the current step's progress again, after a dropped connection.
    public mutating func restart(now: Date = Date()) { since = now; fraction = nil }
    public mutating func report(_ f: Double) { fraction = max(fraction ?? 0, min(1, max(0, f))) }

    public func elapsed(now: Date = Date()) -> Double { max(0, now.timeIntervalSince(since)) }
    public var isFinished: Bool { current == nil && kinds.allSatisfy { took[$0] != nil } }

    /// Bytes a second, once there is enough to judge by.
    public func speed(now: Date = Date()) -> Double? {
        guard let fraction, fraction > 0.02, bytes > 0, elapsed(now: now) > 1 else { return nil }
        return fraction * Double(bytes) / elapsed(now: now)
    }

    /// How far along the whole thing is, and the seconds left. Seconds are nil when a step is running over its usual time.
    public func progress(_ guess: Guess, now: Date = Date()) -> (done: Double, left: Double?) {
        var all = 0.0, done = 0.0, left = 0.0, late = false
        for k in kinds {
            let usual = self.usual(k, guess)
            all += usual
            if took[k] != nil && k != current { done += usual; continue }
            guard k == current else { left += usual; continue }
            let e = elapsed(now: now)
            if let f = fraction {
                done += usual * f
                left += f > 0.05 ? e / f * (1 - f) : usual * (1 - f)
            } else if e < usual {
                done += usual * 0.9 * e / usual
                left += usual - e
            } else {
                // Past its usual time it still creeps on, but never claims to have finished.
                done += usual * (0.9 + 0.09 * (1 - exp((usual - e) / usual)))
                late = true
            }
        }
        return (all > 0 ? min(1, done / all) : 0, late ? nil : left)
    }
}

/// One install or upload that finished, with how long each part took. Kept on the phone.
public struct LogEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// appdb's own line for this install, so it isn't counted twice.
    public var history: String?
    public var name: String, bundleID: String, version: String
    public var bytes: Int64
    public var date: Date
    public var took: [String: Double]
    public var error: String?

    public init(id: UUID = UUID(), history: String? = nil, name: String, bundleID: String, version: String, bytes: Int64, date: Date = Date(), took: [StepKind: Double] = [:], error: String? = nil) {
        self.id = id; self.history = history; self.name = name; self.bundleID = bundleID; self.version = version
        self.bytes = bytes; self.date = date; self.error = error
        self.took = Dictionary(uniqueKeysWithValues: took.map { ($0.key.rawValue, $0.value) })
    }
}

/// Guesses how long a step takes from your own past installs.
public struct Guess: Equatable, Sendable {
    private var samples: [StepKind: [(bytes: Double, seconds: Double)]] = [:]
    public static func == (a: Guess, b: Guess) -> Bool { StepKind.allCases.allSatisfy { k in a.samples[k, default: []].elementsEqual(b.samples[k, default: []]) { $0 == $1 } } }

    public init(_ log: [LogEntry] = []) {
        for e in log.suffix(200) where e.error == nil {
            for (k, s) in e.took { if let kind = StepKind(rawValue: k), s > 0, s < 3600 { samples[kind, default: []].append((Double(e.bytes), s)) } }
        }
    }

    public func isLearned(_ k: StepKind) -> Bool { samples[k, default: []].count >= 3 }

    public func seconds(_ k: StepKind, _ bytes: Int64) -> Double {
        let size = Double(max(0, bytes)), mb = size / 1e6, past = samples[k, default: []]
        func clamp(_ s: Double) -> Double { min(3600, max(1, s)) }
        if k == .download || k == .upload {
            let rates = past.filter { $0.bytes > 0 }.map { $0.bytes / $0.seconds }
            return clamp(size / (median(rates.suffix(15)) ?? 2e6))
        }
        // Apps of a similar size are the best guide.
        if past.count >= 3 { return clamp(median(past.sorted { abs($0.bytes - size) < abs($1.bytes - size) }.prefix(7).map(\.seconds)) ?? 30) }
        switch k {
        case .check: return clamp(8 + mb * 0.05)
        case .sign: return clamp(25 + mb * 0.2)
        default: return clamp(12 + mb * 0.15)
        }
    }
}

func median<C: Collection>(_ values: C) -> Double? where C.Element == Double {
    guard !values.isEmpty else { return nil }
    let s = values.sorted(), m = s.count / 2
    return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
}
