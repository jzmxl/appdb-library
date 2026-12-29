import ShelfKit
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    var picture: String?
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accent) private var accent
    @AppStorage("asList") private var asList = false
    @AppStorage("order") private var order = ShelfOrder.newest
    @State private var filter = ShelfFilter.all
    @State private var search = ""
    @State private var sheet: Sheet?
    /// Apps ticked in Select mode. Nil when not selecting.
    @State private var ticked: Set<String>?
    @State private var going: [Build] = []
    @State private var collection: UUID?
    /// The collection being named. A nil target makes a new one.
    @State private var naming = false
    @State private var renaming: AppSet?
    @State private var forApp: String?
    @State private var typed = ""

    private enum Sheet: Identifiable, Equatable {
        case app(String), settings(String?), review, link, sources, stats, queue, notes(Source)
        var id: String { if case .notes(let s) = self { return "notes" + s.id }; return "\(self)" }
    }

    private var all: [ShelfApp] { Shelf.show(model.apps, order: order, search: search, filter: filter, pinned: model.extras.pinned, hidden: model.extras.hidden, in: model.extras.collections.first { $0.id == collection }?.apps) }
    private var fresh: [ShelfApp] { search.isEmpty && filter == .all && collection == nil && ticked == nil ? Shelf.show(model.apps, order: .newest, filter: .updates, hidden: model.extras.hidden) : [] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let running = model.running { RunningCard(running: running) }
                    ForEach(model.uploads.filter { $0.phase != .waiting }) { UploadCard(upload: $0) }
                    if !model.queue.isEmpty || !model.waitingUploads.isEmpty { WaitingRow { sheet = .queue } }
                    if model.reading { HStack(spacing: 12) { ProgressView(); Text("Opening your file") }.padding(16).frame(maxWidth: .infinity, alignment: .leading).panel() }
                    if !model.inFolder.isEmpty && model.uploads.isEmpty {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("In your App Installer folder").font(.headline)
                                Text(model.inFolder.map(\.lastPathComponent).joined(separator: ", ")).font(.footnote).foregroundColor(Look.soft).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            Button("Install") { let f = model.inFolder; Task { await model.pick(f) } }.buttonStyle(Pill())
                        }
                        .padding(14).panel()
                    }
                    if let problem = model.problem { trouble(problem) }
                    if model.loaded { library } else if model.problem == nil { ProgressView("Getting your library").frame(maxWidth: .infinity).padding(.top, 120) }
                }
                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 32).frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
            .background(Look.night.ignoresSafeArea())
            .navigationTitle("Library")
            .toolbarBackground(Look.night, for: .navigationBar)
            .toolbar { bar }
            .searchable(text: $search, prompt: "Search your apps")
            .refreshable { await Task { await model.refresh(); await model.checkSources() }.value }
            .safeAreaInset(edge: .bottom) { if let ticked { chosenBar(ticked) } }
        }
        .sheet(item: $sheet, onDismiss: { if sheet == nil { model.dropReview() } }) { s in
            switch s {
            case .app(let id): DetailView(id: id)
            case .settings(let start): SettingsView(start: start)
            case .review: ReviewView()
            case .link: LinkView()
            case .sources: SourcesView()
            case .stats: StatsView()
            case .queue: QueueView()
            case .notes(let s): NotesView(source: s)
            }
        }
        .confirmationDialog("Delete \(going.count == 1 ? going[0].name : "\(Set(going.map(\.bundleID)).count) apps") from appdb?", isPresented: Binding { !going.isEmpty } set: { if !$0 { going = [] } }, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { let g = going; ticked = nil; Task { await model.delete(g) } }
        } message: { Text("Every upload goes, and this can't be undone. Apps on your iPhone aren't touched.") }
        .alert(model.note ?? "", isPresented: Binding { model.note != nil && sheet == nil } set: { if !$0 { model.note = nil } }) { Button("OK") {} }
        .onChange(of: model.review.isEmpty) { empty in if !empty { sheet = .review } else if sheet == .review { sheet = nil } }
        .onReceive(NotificationCenter.default.publisher(for: Hooks.arrived)) { _ in shortcut() }
        .task {
            if !model.live { pose(); return }
            if !model.review.isEmpty { sheet = .review }
            if !model.loaded { await model.refresh() }
            shortcut()
            await model.checkSources(ifOlderThan: 900)
        }
        .onAppear { model.lookInFolder() }
        .alert(renaming == nil ? "New collection" : "Rename collection", isPresented: $naming) {
            TextField("Name", text: $typed)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let r = renaming { if let i = model.extras.collections.firstIndex(where: { $0.id == r.id }), !typed.trimmingCharacters(in: .whitespaces).isEmpty { model.extras.collections[i].name = typed } }
                else { model.makeCollection(typed, with: forApp) }
            }
        }
        .onChange(of: phase) { if $0 == .active { model.lookInFolder(); model.cameBack() } }
        .onChange(of: phase) { if $0 == .active, model.loaded, model.running == nil, model.uploads.isEmpty, model.live { Task { await model.refresh(); await model.checkSources(ifOlderThan: 3600) } } }
    }

    // MARK: Bars

    @ToolbarContentBuilder private var bar: some ToolbarContent {
        if ticked != nil {
            ToolbarItem(placement: .navigationBarTrailing) { Button("Done") { ticked = nil } }
        } else {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Menu {
                    Button { model.pickFiles() } label: { Label("Install from Files", systemImage: "folder") }
                    Button { Task { await model.paste() } } label: { Label("Paste a copied .ipa", systemImage: "doc.on.clipboard") }
                    Button { sheet = .link } label: { Label("Add from a link", systemImage: "link") }
                    Button { sheet = .sources } label: { Label("GitHub releases", systemImage: "shippingbox") }
                    Divider()
                    Button { name(nil) } label: { Label("New collection", systemImage: "rectangle.stack.badge.plus") }
                    Button { ticked = [] } label: { Label("Select apps", systemImage: "checkmark.circle") }
                } label: { Image(systemName: "plus") }.accessibilityLabel("Add apps")
                Button { sheet = .stats } label: { Image(systemName: "chart.bar") }.accessibilityLabel("Statistics")
                Button { sheet = .settings(nil) } label: { Image(systemName: "gearshape") }.accessibilityLabel("Settings")
            }
        }
    }

    private func chosenBar(_ ids: Set<String>) -> some View {
        let chosen = model.apps.filter { ids.contains($0.id) }
        return HStack(spacing: 10) {
            Button("Install \(chosen.count)") { chosen.filter { $0.newest.ticket != nil }.forEach { model.install($0.newest) }; ticked = nil }.buttonStyle(Wide())
            Button("Delete \(chosen.count)") { going = chosen.flatMap(\.builds) }.buttonStyle(Wide(quiet: true))
        }
        .disabled(chosen.isEmpty).padding(.horizontal, 16).padding(.vertical, 10).background(Look.night)
    }

    // MARK: Library

    @ViewBuilder private var library: some View {
        if !model.news.isEmpty && ticked == nil {
            VStack(alignment: .leading, spacing: 10) {
                Text("New on GitHub").font(.title3.weight(.semibold))
                ForEach(model.news) { s in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.repo == model.me.repo ? "App Installer" : String(s.repo.split(separator: "/").last ?? "")).font(.body.weight(.semibold))
                            Text([s.latest?.tag ?? "", s.latest.map { Look.size($0.bytes) } ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")).font(.footnote).foregroundColor(Look.soft)
                            if s.latest?.notes != nil { Button("What's new") { sheet = .notes(s) }.font(.footnote).frame(minHeight: 32) }
                        }
                        Spacer()
                        Button("Update") { model.add(s) }.buttonStyle(Pill()).disabled(model.uploads.contains { !$0.isOver && $0.origin == s.latest.map { r in .release(s.repo, r) } })
                    }
                }
            }
        }
        if model.apps.isEmpty {
            blank("Your library is empty", "Add an .ipa from your iPhone's Files, a link or GitHub.")
            Button("Install from Files") { model.pickFiles() }.buttonStyle(Wide())
        } else {
            if !fresh.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("New since you installed").font(.title3.weight(.semibold))
                        Spacer()
                        if model.updatable.count > 1 { Button("Update all") { model.updatable.forEach { model.install($0.newest) } }.font(.subheadline.weight(.semibold)).frame(minHeight: 44) }
                    }
                    ForEach(fresh) { row($0) }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.extras.collections.first { $0.id == collection }?.name ?? (filter == .all ? "All apps" : filter.rawValue)).font(.title3.weight(.semibold))
                        Text(summary).font(.footnote).foregroundColor(Look.soft)
                    }
                    Spacer()
                    Picker("View", selection: $asList.animation(.easeInOut(duration: 0.2))) {
                        Image(systemName: "square.grid.2x2").accessibilityLabel("Shelf").tag(false)
                        Image(systemName: "list.bullet").accessibilityLabel("List").tag(true)
                    }
                    .pickerStyle(.segmented).frame(width: 112)
                }
                chips
                if all.isEmpty { nothing }
                else if asList {
                    VStack(spacing: 0) {
                        ForEach(all) { app in
                            row(app)
                            if app.id != all.last?.id { Divider().overlay(Look.raised).padding(.leading, 64) }
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 4).panel()
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 8, alignment: .top)], spacing: 20) { ForEach(all) { tile($0) } }.padding(.top, 6)
                }
            }
        }
    }

    @ViewBuilder private var nothing: some View {
        if !search.isEmpty { blank("No apps match", "Check the spelling or clear the search.") }
        else {
            switch filter {
            case .updates: blank("Everything is up to date", "New builds show up here.")
            case .missing: blank("Everything is installed", "Every app in your library has been installed.")
            case .pinned: blank("Nothing pinned", "Hold an app and tap Pin to keep it at the front.")
            default: collection == nil ? blank("Nothing here", "Hidden apps are under the Hidden filter.") : blank("Nothing in here yet", "Hold an app, then tap Collections to add it.")
            }
        }
    }

    private var summary: String {
        let n = all.count, size = Look.size(all.reduce(0) { $0 + $1.newest.bytes })
        return "\(n) \(n == 1 ? "app" : "apps")" + (size.isEmpty ? "" : ", \(size)")
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Sort by", selection: $order) { ForEach(ShelfOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                } label: {
                    Label(order.rawValue, systemImage: "arrow.up.arrow.down").font(.subheadline.weight(.medium)).padding(.horizontal, 14).padding(.vertical, 7)
                        .foregroundColor(.white).background(Look.raised, in: Capsule()).frame(minHeight: 44)
                }
                .accessibilityLabel("Sorted by \(order.rawValue)")
                ForEach(ShelfFilter.allCases, id: \.self) { f in
                    if f != .hidden || !model.extras.hidden.isEmpty { chip(f.rawValue, on: collection == nil && filter == f) { filter = f; collection = nil } }
                }
                ForEach(model.extras.collections) { c in
                    chip(c.name, on: collection == c.id) { collection = collection == c.id ? nil : c.id; filter = .all }
                        .contextMenu {
                            Button { renaming = c; forApp = nil; typed = c.name; naming = true } label: { Label("Rename", systemImage: "pencil") }
                            Button(role: .destructive) { if collection == c.id { collection = nil }; model.extras.collections.removeAll { $0.id == c.id } } label: { Label("Delete collection", systemImage: "trash") }
                        }
                }
            }
        }
    }

    private func chip(_ name: String, on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            Text(name).font(.subheadline.weight(.medium)).padding(.horizontal, 14).padding(.vertical, 7)
                .foregroundColor(on ? Look.night : .white).background(on ? Color.white : Look.card, in: Capsule()).frame(minHeight: 44)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func tap(_ app: ShelfApp) {
        if ticked == nil { sheet = .app(app.id) } else if ticked?.remove(app.id) == nil { ticked?.insert(app.id) }
    }

    @ViewBuilder private func menu(_ app: ShelfApp) -> some View {
        if app.newest.ticket != nil { Button { model.install(app.newest) } label: { Label(app.hasUpdate ? "Update" : app.installed == nil ? "Install" : "Reinstall", systemImage: "arrow.down.circle") } }
        Button { model.pin(app.id) } label: { let on = model.extras.pinned.contains(app.id); Label(on ? "Unpin" : "Pin", systemImage: on ? "pin.slash" : "pin") }
        Button { model.hide(app.id) } label: { let on = model.extras.hidden.contains(app.id); Label(on ? "Show" : "Hide", systemImage: on ? "eye" : "eye.slash") }
        Menu {
            ForEach(model.extras.collections) { c in Button { model.put(app.id, in: c) } label: { Label(c.name, systemImage: c.apps.contains(app.id) ? "checkmark" : "rectangle.stack") } }
            Button { name(app.id) } label: { Label("New collection", systemImage: "plus") }
        } label: { Label("Collections", systemImage: "rectangle.stack") }
        Button { ticked = [app.id] } label: { Label("Select", systemImage: "checkmark.circle") }
        Button(role: .destructive) { going = app.builds } label: { Label("Delete", systemImage: "trash") }
    }

    private func tick(_ app: ShelfApp) -> some View {
        let on = ticked?.contains(app.id) == true
        return Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundColor(on ? accent : Look.soft).background(Look.night, in: Circle())
    }

    private func tile(_ app: ShelfApp) -> some View {
        Button { tap(app) } label: {
            VStack(spacing: 7) {
                Icon(build: app.newest, side: 64)
                    .overlay(alignment: .topTrailing) {
                        if ticked != nil { tick(app).offset(x: 8, y: -8) }
                        else if app.hasUpdate { Circle().fill(accent).frame(width: 16, height: 16).overlay(Circle().stroke(Look.night, lineWidth: 3)).offset(x: 5, y: -5) }
                    }
                HStack(spacing: 3) {
                    if model.extras.pinned.contains(app.id) { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundColor(Look.soft) }
                    Text(app.newest.name).font(.caption).multilineTextAlignment(.center).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain).contextMenu { menu(app) }.accessibilityElement(children: .ignore)
        .accessibilityLabel(app.newest.name + (app.hasUpdate ? ", new version" : app.installed == nil ? ", not installed" : ", installed"))
        .accessibilityAddTraits(ticked?.contains(app.id) == true ? [.isButton, .isSelected] : .isButton)
    }

    private func row(_ app: ShelfApp) -> some View {
        let b = app.newest, lines = type.isAccessibilitySize ? 3 : 1
        return HStack(spacing: 12) {
            Button { tap(app) } label: {
                HStack(spacing: 12) {
                    if ticked != nil { tick(app) }
                    Icon(build: b, side: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(b.name).font(.body.weight(.semibold)).lineLimit(lines)
                            if model.extras.pinned.contains(app.id) { Image(systemName: "pin.fill").font(.caption2).foregroundColor(Look.soft).accessibilityLabel("Pinned") }
                        }
                        Text(facts(b)).font(.footnote).foregroundColor(Look.soft).lineLimit(lines)
                        Text(line(app)).font(.footnote).foregroundColor(app.hasUpdate ? accent : Look.soft).lineLimit(lines)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).contextMenu { menu(app) }.accessibilityAddTraits(ticked?.contains(app.id) == true ? .isSelected : [])
            if ticked == nil { InstallPill(app: app) }
        }
        .padding(.vertical, 8)
    }

    private func facts(_ b: Build) -> String { [b.version, Look.size(b.bytes), b.minimumIOS.map { "iOS \($0)+" } ?? ""].filter { !$0.isEmpty }.joined(separator: ", ") }

    private func line(_ app: ShelfApp) -> String {
        let when = app.newest.added.map { "added \(Look.day($0))" }, count = app.builds.count > 1 ? ", \(app.builds.count) uploads" : ""
        if case .update(let from) = app.state { return (from.isEmpty || from == app.newest.version ? "New build" : "You have \(from)") + (when.map { ", \($0)" } ?? "") }
        return (when?.opened ?? (app.installed == nil ? "Not installed" : "Installed")) + count
    }

    private func blank(_ title: String, _ words: String) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.title3.weight(.semibold))
            Text(words).font(.subheadline).foregroundColor(Look.soft).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 48).padding(.horizontal, 24)
    }

    private func trouble(_ words: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(words, systemImage: "wifi.exclamationmark").font(.subheadline)
            Button("Try again") { Task { await model.refresh() } }.buttonStyle(Pill(quiet: true)).disabled(model.loading)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func name(_ app: String?) { renaming = nil; forApp = app; typed = ""; naming = true }

    /// Runs whatever you picked by holding the Home Screen icon.
    private func shortcut() {
        guard let what = Hooks.waiting, model.signedIn else { return }
        Hooks.waiting = nil
        sheet = nil
        switch what {
        case "files": model.pickFiles()
        case "github": sheet = .sources
        case "stats": sheet = .stats
        case "update": if model.updatable.isEmpty { model.note = "Everything is up to date." } else { model.updatable.forEach { model.install($0.newest) } }
        default: break
        }
    }

    private func pose() {
        asList = ["list", "flow", "select", "missing", "nodates"].contains(picture); order = .newest
        switch picture {
        case "details", "detailslow": sheet = .app("uk.co.jzmxl.cookalong")
        case "refused": sheet = .app("sample.player")
        case "settings": sheet = .settings(nil)
        case "storage", "activity": sheet = .settings(picture)
        case "sources": sheet = .sources
        case "stats": sheet = .stats
        case "queue": sheet = .queue
        case "link": sheet = .link
        case "missing": filter = .missing
        case "select": ticked = ["uk.co.jzmxl.games", "sample.tickets"]
        case "review", "fileflow": if !model.review.isEmpty { sheet = .review }
        default: break
        }
    }
}

struct InstallPill: View {
    var app: ShelfApp
    @EnvironmentObject private var model: ShelfModel
    var body: some View {
        if app.newest.ticket == nil {
            Image(systemName: "exclamationmark.circle").foregroundColor(Look.coral).frame(width: 44, height: 44).accessibilityLabel("Can't be installed. Open for the reason.")
        } else if model.isBusy(app.newest) {
            ProgressView().frame(width: 60, height: 44).accessibilityLabel("Installing")
        } else {
            Button(app.hasUpdate ? "Update" : app.installed == nil ? "Install" : "Reinstall") { model.install(app.newest) }
                .buttonStyle(Pill(quiet: app.state == .installed)).accessibilityLabel("\(app.hasUpdate ? "Update" : app.installed == nil ? "Install" : "Reinstall") \(app.newest.name)")
        }
    }
}
