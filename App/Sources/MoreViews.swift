import ShelfKit
import SwiftUI

struct OptionsView: View {
    var app: ShelfApp
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.dismiss) private var close
    @State private var o = InstallOptions()
    /// The name is changed on its own screen, so a reset leaves it alone.
    private var plain: InstallOptions { var p = InstallOptions(); p.name = o.name; return p }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("5 letters", text: $o.copyID).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if let p = o.problem { Text(p).font(.footnote).foregroundColor(Look.coral) }
                } header: { Text("Install as a second copy") } footer: { Text("Any 5 letters. The copy sits beside the normal app with its own data. Keep the same letters to update that copy later.") }.listRowBackground(Look.card)
                Section {
                    Toggle("Smoother 120 Hz scrolling", isOn: $o.proMotion)
                    Toggle("Remove widgets and extensions", isOn: $o.removeExtensions)
                    Toggle("Fix shared app data", isOn: $o.appGroups)
                    Toggle("Faster code for emulators (JIT)", isOn: $o.jit)
                    Toggle("Push notifications", isOn: $o.push)
                } header: { Text("Extras") } footer: { Text("appdb makes these changes while signing. Some apps crash with them on. appdb warns that push raises the risk of Apple revoking the certificate, so only use it where you need it.") }.listRowBackground(Look.card)
                if o != plain { Section { Button("Reset options", role: .destructive) { o = plain } }.listRowBackground(Look.card) }
            }
            .scrollContentBackground(.hidden).background(Look.night.ignoresSafeArea())
            .navigationTitle("Install options").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { model.extras.options[app.id] = o.isPlain ? nil : o; close() }.disabled(o.problem != nil) }
            }
            .onAppear { o = model.extras.options[app.id] ?? InstallOptions() }
        }
    }
}

struct StorageView: View {
    @EnvironmentObject private var model: ShelfModel
    @State private var asking = false
    @State private var tidying = false
    private var surplus: [Build] { model.apps.flatMap { Shelf.surplus($0, keep: model.extras.keep) } }
    private var old: [Build] { Shelf.leftovers(model.apps) }
    private func total(_ a: ShelfApp) -> Int64 { a.builds.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        List {
            Section {
                if let u = model.usage {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(Look.size(u.used).isEmpty ? "Nothing" : Look.size(u.used)) of \(Look.size(u.limit)) used").font(.headline)
                        Bar(value: Double(u.used) / Double(u.limit))
                    }
                    .padding(.vertical, 6)
                } else { Text("\(Look.size(model.apps.reduce(0) { $0 + total($1) })) in your library").font(.headline) }
            }
            .listRowBackground(Look.card)
            Section {
                if old.isEmpty { Text("Nothing to clean up").foregroundColor(Look.soft) }
                else { Button("Delete \(old.count) older \(old.count == 1 ? "upload" : "uploads")", role: .destructive) { asking = true } }
            } footer: { Text(old.isEmpty ? "Every app has only its newest upload." : "Frees \(Look.size(old.reduce(0) { $0 + $1.bytes })). The newest upload of each app stays.") }
                .listRowBackground(Look.card)
            Section {
                Picker("Keep of each app", selection: $model.extras.keep) {
                    Text("Every upload").tag(0)
                    ForEach([1, 2, 3, 5], id: \.self) { Text($0 == 1 ? "The newest" : "Newest \($0)").tag($0) }
                }
                if !surplus.isEmpty { Button("Clean up \(surplus.count) now", role: .destructive) { tidying = true } }
            } header: { Text("Automatic clean-up") } footer: { Text(model.extras.keep == 0 ? "Off. Choose a number and App Installer deletes older uploads from appdb after each install." : "After each install, that app's older uploads are deleted from appdb for good. The one on your iPhone is always kept.") }
                .listRowBackground(Look.card)
            Section("Biggest first") {
                ForEach(model.apps.sorted { total($0) > total($1) }) { a in
                    HStack(spacing: 12) {
                        Icon(build: a.newest, side: 34)
                        VStack(alignment: .leading) {
                            Text(a.newest.name).lineLimit(1)
                            if a.builds.count > 1 { Text("\(a.builds.count) uploads").font(.footnote).foregroundColor(Look.soft) }
                        }
                        Spacer()
                        Text(Look.size(total(a))).monospacedDigit().foregroundColor(Look.soft)
                    }
                }
            }
            .listRowBackground(Look.card)
        }
        .scrollContentBackground(.hidden).background(Look.night.ignoresSafeArea()).navigationTitle("Storage").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete \(surplus.count) older \(surplus.count == 1 ? "upload" : "uploads") from appdb?", isPresented: $tidying, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { let s = surplus; Task { await model.delete(s) } }
        } message: { Text("This can't be undone. Apps already on your iPhone aren't touched.") }
        .confirmationDialog("Delete \(old.count) older \(old.count == 1 ? "upload" : "uploads") from appdb?", isPresented: $asking, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await model.delete(old) } }
        } message: { Text("This can't be undone. Apps already on your iPhone aren't touched.") }
    }
}

struct ActivityView: View {
    @EnvironmentObject private var model: ShelfModel
    var body: some View {
        List {
            Section {
                if model.active.isEmpty { Text("None").foregroundColor(Look.soft) }
                ForEach(model.active) { a in
                    HStack {
                        VStack(alignment: .leading) { Text(a.name).lineLimit(1); Text(a.bundleID).font(.footnote).foregroundColor(Look.soft).lineLimit(1).truncationMode(.middle) }
                        Spacer()
                        Button("I deleted it") { Task { await model.free(a) } }.buttonStyle(Pill(quiet: true))
                    }
                }
            } header: { Text("On your iPhone, according to appdb") } footer: { Text("Free Apple accounts only allow a few apps at once. Telling appdb you deleted one frees its place.") }
                .listRowBackground(Look.card)
            Section("Install history") {
                if model.history.isEmpty { Text("Nothing yet").foregroundColor(Look.soft) }
                ForEach(Array(model.history.sorted { $0.date > $1.date }.enumerated()), id: \.offset) { _, h in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack { Text(h.name).lineLimit(1); Text(h.version).foregroundColor(Look.soft); Spacer(); Text(Look.day(h.date).opened).font(.footnote).foregroundColor(Look.soft) }
                        if let e = h.error { Text(e).font(.footnote).foregroundColor(Look.coral) }
                    }
                }
            }
            .listRowBackground(Look.card)
        }
        .scrollContentBackground(.hidden).background(Look.night.ignoresSafeArea()).navigationTitle("Activity").navigationBarTitleDisplayMode(.inline)
    }
}
