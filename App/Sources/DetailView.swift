import ShelfKit
import SwiftUI

struct DetailView: View {
    var id: String
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.dismiss) private var close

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
                        Text(state(app)).font(.subheadline).foregroundColor(app.hasUpdate ? Look.mint : Look.soft)
                    }
                }
                if let why = b.refusal { Label(why, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundColor(Look.coral) }
                Button(model.isBusy(b) ? "Installing" : app.hasUpdate ? "Update" : app.installed == nil ? "Install" : "Reinstall") { model.install(b); close() }
                    .buttonStyle(Wide()).disabled(b.ticket == nil || model.isBusy(b))

                VStack(spacing: 0) {
                    fact("Version", b.version)
                    fact("Size", Look.size(b.bytes))
                    fact("Added", b.added.map { Look.day($0).opened } ?? "")
                    fact("Needs", b.minimumIOS.map { "iOS \($0) or later" } ?? "")
                    fact("App ID", b.bundleID, last: true)
                }
                .padding(.horizontal, 16).background(Look.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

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
                            }
                        }
                    }
                }
                if app.installed != nil {
                    VStack(alignment: .leading, spacing: 4) {
                        Button("I've deleted this app") { model.markRemoved(app) }.font(.subheadline).frame(minHeight: 44)
                        Text("iPhone doesn't tell App Shelf when you delete something, so mark it here.").font(.footnote).foregroundColor(Look.soft)
                    }
                }
            }
            .padding(20).padding(.top, 14).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .background(Look.night.ignoresSafeArea())
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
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
