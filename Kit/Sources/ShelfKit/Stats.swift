import Foundation

public enum Period: String, CaseIterable, Sendable { case weeks = "5 weeks", year = "Year", all = "All" }

/// Install statistics, from appdb's history and this phone's own timings.
public struct Stats: Equatable, Sendable {
    public struct Bucket: Identifiable, Equatable, Sendable { public var start: Date, worked: Int, failed: Int; public var id: Date { start } }
    public struct Tally: Identifiable, Equatable, Sendable { public var name: String, count: Int; public var id: String { name } }

    public var worked = 0, failed = 0
    public var bytes: Int64 = 0
    public var signing: Double?
    public var buckets: [Bucket] = []
    public var unit = Calendar.Component.weekOfYear
    public var top: [Tally] = [], reasons: [Tally] = []
    public var rate: Double? { worked + failed > 0 ? Double(worked) / Double(worked + failed) : nil }

    /// One list with nothing counted twice. This phone's record wins, because it knows if you cancelled.
    public static func deeds(history: [PastInstall], log: [LogEntry], ignoring: Set<String> = []) -> [LogEntry] {
        let mine = Set(log.compactMap(\.history))
        return (log + history.filter { !mine.contains($0.uuid) && ($0.error != nil || !ignoring.contains($0.uuid)) }.map {
            LogEntry(history: $0.uuid, name: $0.name, bundleID: "", version: $0.version, bytes: $0.bytes, date: $0.date, error: $0.error)
        }).sorted { $0.date > $1.date }
    }

    public init(_ deeds: [LogEntry], _ period: Period, now: Date = Date(), calendar: Calendar = .current) {
        var starts: [Date] = []
        func back(_ c: Calendar.Component, _ count: Int) {
            unit = c
            guard let this = calendar.dateInterval(of: c, for: now)?.start else { return }
            starts = (0..<count).reversed().compactMap { calendar.date(byAdding: c, value: -$0, to: this) }
        }
        switch period {
        case .weeks: back(.weekOfYear, 5)
        case .year: back(.month, 12)
        case .all:
            let first = deeds.map(\.date).min() ?? now
            let months = max(0, calendar.dateComponents([.month], from: calendar.dateInterval(of: .month, for: first)?.start ?? first, to: now).month ?? 0) + 1
            if months <= 24 { back(.month, max(months, 3)) }
            else { back(.year, (calendar.dateComponents([.year], from: calendar.dateInterval(of: .year, for: first)?.start ?? first, to: now).year ?? 0) + 1) }
        }
        let used = deeds.filter { $0.date >= starts.first ?? now && $0.date <= now }
        buckets = starts.enumerated().map { i, s in
            let end = i + 1 < starts.count ? starts[i + 1] : Date.distantFuture
            let here = used.filter { $0.date >= s && $0.date < end }
            return Bucket(start: s, worked: here.filter { $0.error == nil }.count, failed: here.filter { $0.error != nil }.count)
        }
        let good = used.filter { $0.error == nil }, bad = used.filter { $0.error != nil }
        worked = good.count; failed = bad.count
        bytes = good.reduce(0) { $0 + $1.bytes }
        signing = median(good.compactMap { $0.took[StepKind.sign.rawValue] })
        func tally(_ names: [String]) -> [Tally] {
            var shown: [String: String] = [:], n: [String: Int] = [:]
            for x in names { let k = x.lowercased(); if shown[k] == nil { shown[k] = x }; n[k, default: 0] += 1 }
            return n.map { Tally(name: shown[$0.key] ?? $0.key, count: $0.value) }.sorted { ($1.count, $0.name.lowercased()) < ($0.count, $1.name.lowercased()) }
        }
        top = Array(tally(good.map(\.name)).prefix(5))
        reasons = Array(tally(bad.compactMap(\.error)).prefix(3))
    }

    /// A spreadsheet file of everything.
    public static func csv(_ deeds: [LogEntry]) -> String {
        func cell(_ s: String) -> String {
            // A leading = + - or @ would run as a formula in a spreadsheet.
            let safe = s.first.map { "=+-@\t\r".contains($0) } == true ? "'" + s : s
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm"
        var lines = [(["Date", "App", "Version", "Size MB", "Result", "Reason"] + StepKind.allCases.map { "\($0.rawValue.prefix(1).uppercased() + $0.rawValue.dropFirst()) seconds" }).map(cell).joined(separator: ",")]
        for d in deeds {
            let size = d.bytes > 0 ? String(format: "%.1f", Double(d.bytes) / 1e6) : ""
            lines.append(([f.string(from: d.date), d.name, d.version].map(cell) + [size, cell(d.error == nil ? "Installed" : "Failed"), cell(d.error ?? "")]
                + StepKind.allCases.map { k in d.took[k.rawValue].map { String(format: "%.0f", $0) } ?? "" }).joined(separator: ","))
        }
        // The mark at the front makes Excel read accents properly.
        return "\u{feff}" + lines.joined(separator: "\r\n") + "\r\n"
    }
}
