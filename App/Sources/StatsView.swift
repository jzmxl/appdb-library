import Charts
import ShelfKit
import SwiftUI

struct StatsView: View {
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.dismiss) private var close
    @Environment(\.accent) private var accent
    @State private var period = Period.weeks
    @State private var picked: Date?
    @State private var sheet: URL?
    @State private var clearing = false

    private var deeds: [LogEntry] { model.deeds }

    var body: some View {
        let s = Stats(deeds, period)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("Period", selection: $period) { ForEach(Period.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                        tile("\(s.worked)", s.worked == 1 ? "install" : "installs")
                        tile(s.rate.map { "\(Int(($0 * 100).rounded()))%" } ?? "None", s.rate == nil ? "tried yet" : "worked, \(s.failed) didn't")
                        tile(s.signing.map(Say.seconds) ?? "Not yet", s.signing == nil ? "timed" : "usual signing time")
                        tile(Look.size(s.bytes).isEmpty ? "0 MB" : Look.size(s.bytes), "installed")
                    }
                    chart(s)
                    if !s.top.isEmpty { list("Most installed", s.top) { $0 == 1 ? "once" : "\($0) times" } }
                    if !s.reasons.isEmpty { list("Why some failed", s.reasons) { "\($0)" } }
                    if let sheet { ShareLink(item: sheet) { Text("Export as a spreadsheet") }.buttonStyle(Wide(quiet: true)) }
                    Text("Counts come from your appdb history and this iPhone. Timings are only from this iPhone, starting with version 3.").font(.footnote).foregroundColor(Look.soft)
                    if !model.log.isEmpty { Button("Clear this iPhone's timings", role: .destructive) { clearing = true }.font(.footnote).frame(minHeight: 44) }
                }
                .padding(16).frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
            .background(Look.night.ignoresSafeArea()).navigationTitle("Statistics").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { close() } } }
            .confirmationDialog("Clear this iPhone's timings?", isPresented: $clearing, titleVisibility: .visible) { Button("Clear", role: .destructive) { model.log = [] } } message: { Text("Time estimates start learning again. Your appdb history isn't touched.") }
            .task { await model.loadLongHistory(); writeSheet() }
            .onChange(of: period) { _ in picked = nil }
        }
    }

    private func tile(_ value: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
            Text(name).font(.footnote).foregroundColor(Look.soft)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).panel().accessibilityElement(children: .combine)
    }

    private func label(_ d: Date, _ unit: Calendar.Component, long: Bool = false) -> String {
        switch unit {
        case .weekOfYear: return (long ? "Week of " : "") + d.formatted(.dateTime.day().month(.abbreviated))
        case .month: return long ? d.formatted(.dateTime.month(.wide).year()) : d.formatted(.dateTime.month(.narrow))
        default: return d.formatted(.dateTime.year())
        }
    }

    private func chart(_ s: Stats) -> some View {
        let shown = s.buckets.first { $0.start == picked } ?? s.buckets.last
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(s.unit == .weekOfYear ? "Installs each week" : s.unit == .month ? "Installs each month" : "Installs each year").font(.headline)
                if let b = shown { Text("\(label(b.start, s.unit, long: true)): \(b.worked) installed" + (b.failed > 0 ? ", \(b.failed) failed" : "")).font(.footnote).foregroundColor(Look.soft) }
            }
            // Named columns, so each bar sits over its own label.
            Chart(s.buckets) { b in
                BarMark(x: .value("When", key(b.start)), y: .value("Installs", b.worked), width: .ratio(0.6)).cornerRadius(4)
                    .foregroundStyle(b.id == shown?.id ? accent : accent.opacity(0.45))
                    .accessibilityLabel(label(b.start, s.unit, long: true)).accessibilityValue("\(b.worked) installed, \(b.failed) failed")
            }
            .chartXAxis { AxisMarks { v in AxisValueLabel { if let k = v.as(String.self), let t = Double(k) { Text(label(Date(timeIntervalSince1970: t), s.unit)).foregroundColor(Look.soft) } } } }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                if let n = v.as(Double.self), n == n.rounded() { AxisGridLine().foregroundStyle(Look.raised); AxisValueLabel { Text("\(Int(n))").foregroundColor(Look.soft) } }
            } }
            .chartYScale(domain: 0...Double(max(3, s.buckets.map(\.worked).max() ?? 0)))
            .chartOverlay { proxy in
                GeometryReader { g in
                    Rectangle().fill(.clear).contentShape(Rectangle()).gesture(SpatialTapGesture().onEnded { t in
                        if let k: String = proxy.value(atX: t.location.x - g[proxy.plotAreaFrame].origin.x), let d = Double(k) { picked = Date(timeIntervalSince1970: d) }
                    })
                }
            }
            .frame(height: 170).dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
        .padding(14).panel()
    }
    private func key(_ d: Date) -> String { String(d.timeIntervalSince1970) }

    private func list(_ title: String, _ rows: [Stats.Tally], _ count: @escaping (Int) -> String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            ForEach(rows) { r in HStack(alignment: .top) { Text(r.name).lineLimit(3); Spacer(minLength: 12); Text(count(r.count)).foregroundColor(Look.soft) }.font(.subheadline) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func writeSheet() {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("App Installer history.csv")
        sheet = (try? Data(Stats.csv(deeds).utf8).write(to: u)) == nil ? nil : u
    }
}

/// What the author wrote about a release.
struct NotesView: View {
    var source: Source
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("What's new").font(.title2.weight(.bold))
                Text("\(source.repo), \(source.latest?.tag ?? "")").font(.subheadline).foregroundColor(Look.soft)
                Text((try? AttributedString(markdown: source.latest?.notes ?? "", options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(source.latest?.notes ?? "")).font(.body).textSelection(.enabled)
            }
            .padding(20).padding(.top, 14).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Look.night.ignoresSafeArea()).presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
}
