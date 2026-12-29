import ShelfKit
import SwiftUI

struct DetailView: View {
    var id: String
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.dismiss) private var close
    @Environment(\.accent) private var accent
    @State private var options = false
    @State private var naming = false
    @State private var going: [Build] = []

    var body: some View {
        if let app = model.apps.first(where: { $0.id == id }) { page(app) } else { Color.clear.onAppear { close() } }
    }

    private func page(_ app: ShelfApp) -> some View {
        let b = app.newest
        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 16) {
                    Icon(build: b, side: 84)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(b.name).font(.title2.weight(.bold)).lineLimit(2)
                        Text(state(app)).font(.subheadline).foregroundColor(app.hasUpdate ? accent : Look.soft)
                    }
                }
                if let why = b.refusal { Label(why, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundColor(Look.coral) }
                Button(model.isBusy(b) ? "Installing" : app.hasUpdate ? "Update" : app.installed == nil ? "Install" : "Reinstall") { model.install(b); close() }
                    .buttonStyle(Wide()).disabled(b.ticket == nil || model.isBusy(b))
                HStack(spacing: 10) {
                    small("Options", model.extras.options[app.id] == nil ? "slider.horizontal.3" : "slider.horizontal.below.square.filled.and.square") { options = true }
                    small(model.extras.pinned.contains(id) ? "Unpin" : "Pin", model.extras.pinned.contains(id) ? "pin.slash" : "pin") { model.pin(id) }
                    small(model.extras.hidden.contains(id) ? "Show" : "Hide", model.extras.hidden.contains(id) ? "eye" : "eye.slash") { model.hide(id) }
                    small("Delete", "trash") { going = app.builds }
                }
                if app.state == .installed, let back = app.older.first(where: { $0.ticket != nil }) {
                    Button("Go back to \(back.version == b.version || back.version.isEmpty ? "the upload before" : back.version)") { model.install(back); close() }.buttonStyle(Wide(quiet: true)).disabled(model.isBusy(back))
                }
                if !b.bundleID.isEmpty {
                    Button { naming = true } label: {
                        HStack(spacing: 10) {
                            Text("Name and icon"); Spacer()
                            Text(model.extras.options[id]?.name ?? "").foregroundColor(Look.soft).lineLimit(1)
                            if let i = model.extras.icons[id] { Picture(data: i, side: 28) }
                            Image(systemName: "chevron.right").font(.footnote).foregroundColor(Look.soft)
                        }
                        .font(.subheadline).foregroundColor(.white).padding(.horizontal, 16).frame(minHeight: 48).panel().contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if !model.extras.collections.isEmpty {
                    Menu {
                        ForEach(model.extras.collections) { c in Button { model.put(id, in: c) } label: { Label(c.name, systemImage: c.apps.contains(id) ? "checkmark" : "rectangle.stack") } }
                    } label: {
                        HStack { Text("Collections"); Spacer(); Text(model.extras.collections.filter { $0.apps.contains(id) }.map(\.name).joined(separator: ", ")).foregroundColor(Look.soft).lineLimit(1); Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundColor(Look.soft) }
                            .font(.subheadline).foregroundColor(.white).padding(.horizontal, 16).frame(minHeight: 48).panel()
                    }
                }
                if let o = model.extras.options[app.id] { Text("Installs with your options" + (o.copyID.isEmpty ? "" : ", as copy \(o.copyID)") + ".").font(.footnote).foregroundColor(accent) }

                VStack(spacing: 0) {
                    fact("Version", b.version)
                    fact("Size", Look.size(b.bytes))
                    fact("Added", b.added.map { Look.day($0).opened } ?? "")
                    fact("Needs", b.minimumIOS.map { "iOS \($0) or later" } ?? "")
                    fact("App ID", b.bundleID, last: true)
                }
                .padding(.horizontal, 16).background(Look.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                VStack(alignment: .leading, spacing: 6) {
                    Text("Note").font(.headline)
                    TextField("Only you see this", text: Binding { model.extras.notes[id] ?? "" } set: { model.extras.notes[id] = $0.isEmpty ? nil : $0 }, axis: .vertical).lineLimit(1...5).padding(14).panel()
                }

                if !app.older.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Older uploads").font(.headline)
                        ForEach(app.older) { o in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(o.version.isEmpty ? "No version" : o.version).font(.body)
                                    Text(["\(o.added.map { "Added " + Look.day($0) } ?? "")", Look.size(o.bytes)].filter { !$0.isEmpty }.joined(separator: ", ")).font(.footnote).foregroundColor(Look.soft)
                                }
                                Spacer()
                                Button("Install") { model.install(o); close() }.buttonStyle(Pill(quiet: true)).disabled(o.ticket == nil || model.isBusy(o)).accessibilityLabel("Install version \(o.version)")
                                Button { going = [o] } label: { Image(systemName: "trash").frame(width: 40, height: 44) }.foregroundColor(Look.soft).accessibilityLabel("Delete version \(o.version)")
                            }
                        }
                    }
                }
                if app.installed != nil {
                    VStack(alignment: .leading, spacing: 4) {
                        Button("I've deleted this from my iPhone") { model.markRemoved(app) }.font(.subheadline).frame(minHeight: 44)
                        Text("iPhone doesn't tell App Installer when you delete something, so mark it here.").font(.footnote).foregroundColor(Look.soft)
                    }
                }
            }
            .padding(20).padding(.top, 14).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .background(Look.night.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $options) { OptionsView(app: app) }
        .sheet(isPresented: $naming) { NameIconView(id: id, name: b.name, build: b) { close() } }
        .confirmationDialog(going.count > 1 ? "Delete \(b.name) and all \(going.count) uploads from appdb?" : "Delete \(b.name) \(going.first?.version ?? "") from appdb?", isPresented: Binding { !going.isEmpty } set: { if !$0 { going = [] } }, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { let g = going; Task { await model.delete(g) } }
        } message: { Text("This can't be undone. The app on your iPhone isn't touched.") }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }

    private func small(_ name: String, _ image: String, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            VStack(spacing: 6) { Image(systemName: image).font(.body).frame(height: 20); Text(name).font(.caption).lineLimit(1).minimumScaleFactor(0.7) }
                .frame(maxWidth: .infinity, minHeight: 58).panel().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func state(_ app: ShelfApp) -> String {
        switch app.state {
        case .notInstalled: return "Not installed"
        case .installed: return "Installed " + (app.installed.map { Look.day($0.date) } ?? "")
        case .update(let from): return from.isEmpty || from == app.newest.version ? "New build since you installed" : "You have \(from), this is \(app.newest.version)"
        }
    }

    @ViewBuilder private func fact(_ name: String, _ value: String, last: Bool = false) -> some View {
        if !value.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(name).foregroundColor(Look.soft)
                Spacer(minLength: 16)
                Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
            }
            .font(.subheadline).padding(.vertical, 12)
            if !last { Divider().overlay(Look.raised) }
        }
    }
}
