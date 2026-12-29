import ShelfKit
import SwiftUI

enum Say {
    static func seconds(_ s: Double) -> String {
        let n = Int(s.rounded())
        if n < 60 { return "\(max(1, n)) sec" }
        return n < 600 && n % 60 >= 10 ? "\(n / 60) min \(n % 60) sec" : "\(Int((Double(n) / 60).rounded())) min"
    }
    static func left(_ s: Double?) -> String {
        guard let s else { return "Longer than usual" }
        return s < 3 ? "Almost done" : "About \(s < 60 ? "\(Int((s / 5).rounded(.up)) * 5) sec" : "\(Int((s / 60).rounded(.up))) min") left"
    }
    static func clock(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
}

/// One app on its way to your Home Screen, with every step timed as it happens.
struct JourneyCard<Buttons: View>: View {
    var name: String
    var info: IpaInfo?
    var build: Build?
    var track: Track
    /// What appdb last said, or why it is trying again.
    var words: String?
    var failure: String?
    var closeName: String
    var close: () -> Void
    @ViewBuilder var buttons: () -> Buttons
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.accent) private var accent

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { t in
            let p = track.progress(model.guess, now: t.date)
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    if let info { FileIcon(info: info, side: 52) } else if let build { Icon(build: build, side: 52) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).font(.headline).lineLimit(1)
                        Text([info?.version ?? build?.version ?? "", Look.size(track.bytes)].filter { !$0.isEmpty }.joined(separator: ", ")).font(.footnote).foregroundColor(Look.soft).lineLimit(1)
                        if failure == nil {
                            Text(track.isFinished ? "Done in \(Say.seconds(track.took.values.reduce(0, +)))" : Say.left(p.left)).font(.footnote).monospacedDigit().foregroundColor(accent)
                        }
                    }
                    Spacer(minLength: 0)
                    if failure == nil { Text("\(Int(p.done * 100))%").font(.title2.weight(.semibold)).monospacedDigit() }
                    Button(action: close) { Image(systemName: "xmark").font(.subheadline.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundColor(Look.soft).accessibilityLabel(closeName).padding(-8)
                }
                if failure == nil { Bar(value: p.done) }
                VStack(alignment: .leading, spacing: 10) { ForEach(track.kinds, id: \.self) { step($0, t.date) } }
                if let failure, track.current == nil { Text(failure).font(.footnote).foregroundColor(Look.coral).fixedSize(horizontal: false, vertical: true) }
                buttons()
            }
        }
        .padding(16).background(failure == nil ? Look.pine : Look.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func step(_ k: StepKind, _ now: Date) -> some View {
        let active = track.current == k, seconds = track.took[k]
        return HStack(alignment: .top, spacing: 10) {
            Group {
                if active && failure != nil { Image(systemName: "xmark.circle.fill").foregroundColor(Look.coral) }
                else if active { ProgressView().controlSize(.small).tint(accent) }
                else if seconds != nil { Image(systemName: "checkmark.circle.fill").foregroundColor(accent) }
                else { Image(systemName: "circle").foregroundColor(Look.soft) }
            }
            .font(.subheadline).frame(width: 20, height: 20).dynamicTypeSize(...DynamicTypeSize.xLarge)
            VStack(alignment: .leading, spacing: 2) {
                Text(title(k, done: seconds != nil && !active)).font(.subheadline.weight(active ? .semibold : .regular)).foregroundColor(active || seconds != nil ? .white : Look.soft)
                if active, let d = failure ?? detail(k, now) { Text(d).font(.footnote).monospacedDigit().foregroundColor(failure == nil ? Look.soft : Look.coral).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            if active && failure == nil { Text(Say.clock(track.elapsed(now: now))).font(.footnote).monospacedDigit().foregroundColor(Look.soft).accessibilityHidden(true) }
            else if let seconds, !active { Text(Say.seconds(seconds)).font(.footnote).monospacedDigit().foregroundColor(Look.soft) }
        }
        .accessibilityElement(children: .combine)
    }

    private func title(_ k: StepKind, done: Bool) -> String {
        switch k {
        case .download: return done ? "Downloaded" : "Downloading"
        case .upload: return done ? "Uploaded" : "Uploading"
        case .check: return done ? "Checked by appdb" : "appdb checks it"
        case .sign: return done ? "Signed" : "Signing"
        case .install: return done ? "Installed" : "Installing on your iPhone"
        }
    }

    private func detail(_ k: StepKind, _ now: Date) -> String? {
        if let words, !words.isEmpty { return words }
        switch k {
        case .download, .upload:
            guard let f = track.fraction, track.bytes > 0 else { return nil }
            return "\(Look.size(Int64(f * Double(track.bytes)))) of \(Look.size(track.bytes))" + (track.speed(now: now).map { ", \(Look.size(Int64($0))) a second" } ?? "")
        case .sign: return "Usually takes \(model.guess.isLearned(.sign) ? "you " : "about ")\(Say.seconds(model.guess.seconds(.sign, track.bytes)))"
        case .install: return "Tap Install when your iPhone asks. iOS doesn't share its progress, so this part is an estimate."
        case .check: return nil
        }
    }
}

struct RunningCard: View {
    var running: Running
    @EnvironmentObject private var model: ShelfModel
    private var failure: String? { if case .failed(let why) = running.stage { return why }; return nil }

    var body: some View {
        JourneyCard(name: running.build.name, build: running.build, track: running.track, failure: failure, closeName: running.stage.isOver ? "Close" : "Cancel install", close: model.dismiss) {
            if failure != nil { Button("Try again") { model.tryAgain() }.buttonStyle(Pill()) }
            if case .ready = running.stage {
                HStack(spacing: 8) {
                    Button("Ask again") { model.showPrompt() }.buttonStyle(Pill())
                    Button("It installed") { model.itInstalled() }.buttonStyle(Pill(quiet: true))
                }
            }
        }
    }
}

struct UploadCard: View {
    var upload: Upload
    @EnvironmentObject private var model: ShelfModel
    private var failure: String? { if case .failed(let why) = upload.phase { return why }; return nil }
    private var lent: Build? { if case .library(let b) = upload.origin { return b }; return nil }
    private var words: String? {
        if let r = upload.retrying { return r }
        if lent != nil, upload.phase == .fetching(0) { return "appdb signs a copy to send back, so its icon can be changed." }
        if case .checking(let w) = upload.phase { return w }
        return nil
    }

    var body: some View {
        JourneyCard(name: upload.name, info: upload.info ?? IpaInfo(name: upload.name, bundleID: "", version: ""), track: upload.track, words: words, failure: failure, closeName: upload.isOver ? "Close" : "Stop adding \(upload.name)", close: { model.clear(upload) }) {
            if failure != nil {
                if let lent {
                    Text("You can pick the original .ipa yourself instead.").font(.footnote).foregroundColor(Look.soft)
                    HStack(spacing: 8) { Button("Pick the .ipa") { model.supply(upload) }.buttonStyle(Pill()); Button("Try again") { model.retry(upload) }.buttonStyle(Pill(quiet: true)) }
                    Button("Install without the new icon") { model.clear(upload); model.installAsItIs(lent) }.font(.subheadline).frame(minHeight: 44)
                } else { Button("Try again") { model.retry(upload) }.buttonStyle(Pill()) }
            }
        }
    }
}

/// What is still to come. Tap it to change the order.
struct WaitingRow: View {
    var open: () -> Void
    @EnvironmentObject private var model: ShelfModel
    var body: some View {
        let names = model.waitingUploads.map(\.name) + model.queue.map(\.name)
        HStack(spacing: 12) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.paused ? "Paused, \(names.count) waiting" : "\(names.count) more waiting").font(.headline)
                    Text(names.joined(separator: ", ")).font(.footnote).foregroundColor(Look.soft).lineLimit(1)
                    Text("About \(Say.seconds(model.waitingSeconds)) in all").font(.footnote).foregroundColor(Look.soft)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityHint("Change the order")
            Button(model.paused ? "Resume" : "Pause") { model.setPaused(!model.paused) }.buttonStyle(Pill(quiet: !model.paused))
        }
        .padding(14).panel()
    }
}

struct QueueView: View {
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.dismiss) private var close

    var body: some View {
        NavigationStack {
            List {
                if !model.waitingUploads.isEmpty {
                    Section("To upload") {
                        ForEach(model.waitingUploads) { Text($0.name) }
                            .onMove { model.moveUploads($0, $1) }.onDelete { i in i.map { model.waitingUploads[$0] }.forEach(model.clear) }
                    }
                    .listRowBackground(Look.card)
                }
                if !model.queue.isEmpty {
                    Section("To install") {
                        ForEach(model.queue) { b in HStack { Text(b.name); Spacer(); Text(b.version).foregroundColor(Look.soft) } }
                            .onMove { model.queue.move(fromOffsets: $0, toOffset: $1) }.onDelete { model.queue.remove(atOffsets: $0) }
                    }
                    .listRowBackground(Look.card)
                }
                Section {
                    Button(model.paused ? "Resume" : "Pause after this one") { model.setPaused(!model.paused) }
                } footer: { Text("Drag to change the order. Pausing lets the current app finish first.") }.listRowBackground(Look.card)
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden).background(Look.night.ignoresSafeArea()).navigationTitle("Waiting").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { close() } } }
            .onChange(of: model.queue.isEmpty && model.waitingUploads.isEmpty) { if $0 { close() } }
        }
    }
}
