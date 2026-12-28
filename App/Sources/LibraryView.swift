import ShelfKit
import SwiftUI

struct LibraryView: View {
    var picture: String?
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @AppStorage("asList") private var asList = false
    @AppStorage("order") private var order = ShelfOrder.newest
    @State private var onlyMissing = false
    @State private var search = ""
    @State private var open: Chosen?
    @State private var settings = false

    private struct Chosen: Identifiable { var id: String }

    private var all: [ShelfApp] { Shelf.show(model.apps, order: order, search: search, onlyMissing: onlyMissing) }
    private var fresh: [ShelfApp] { search.isEmpty && !onlyMissing ? Shelf.show(model.apps, order: .newest).filter(\.hasUpdate) : [] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let running = model.running { ProgressCard(running: running, waiting: model.queue) }
                    if let problem = model.problem { trouble(problem) }
                    if model.loaded { library } else if model.problem == nil { ProgressView("Getting your library").frame(maxWidth: .infinity).padding(.top, 120) }
                }
                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 32).frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
            .background(Look.night.ignoresSafeArea())
            .navigationTitle("Library")
            .toolbarBackground(Look.night, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button { settings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Settings") } }
            .searchable(text: $search, prompt: "Search your apps")
            .refreshable { await Task { await model.refresh() }.value }
        }
        .sheet(item: $open) { DetailView(id: $0.id) }
        .sheet(isPresented: $settings) { SettingsView() }
        .task { if model.isPosed { pose() } else if !model.loaded { await model.refresh() } }
        .onChange(of: phase) { if $0 == .active, model.loaded, model.running == nil, !model.isPosed { Task { await model.refresh() } } }
    }

    @ViewBuilder private var library: some View {
        if model.apps.isEmpty {
            blank("Your library is empty", "Upload an .ipa on appdb.to under My apps, then pull down here to refresh.")
        } else {
            if !fresh.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("New since you installed").font(.title3.weight(.semibold))
                    ForEach(fresh) { row($0) }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("All apps").font(.title3.weight(.semibold))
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
                if all.isEmpty {
                    blank(search.isEmpty ? "Everything is installed" : "No apps match", search.isEmpty ? "Every app in your library has been installed." : "Check the spelling or clear the search.")
                } else if asList {
                    VStack(spacing: 0) {
                        ForEach(all) { app in
                            row(app)
                            if app.id != all.last?.id { Divider().overlay(Look.raised).padding(.leading, 64) }
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 4).background(Look.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 8, alignment: .top)], spacing: 20) { ForEach(all) { tile($0) } }.padding(.top, 6)
                }
            }
        }
    }

    private var summary: String {
        let n = model.apps.count, size = Look.size(model.apps.reduce(0) { $0 + $1.newest.bytes })
        return "\(n) \(n == 1 ? "app" : "apps")" + (size.isEmpty ? "" : ", \(size)")
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ShelfOrder.allCases, id: \.self) { o in chip(o.rawValue, on: order == o) { order = o } }
                chip("Not installed", on: onlyMissing) { onlyMissing.toggle() }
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

    private func tile(_ app: ShelfApp) -> some View {
        Button { open = Chosen(id: app.id) } label: {
            VStack(spacing: 7) {
                Icon(build: app.newest, side: 64)
                    .overlay(alignment: .topTrailing) { if app.hasUpdate { Circle().fill(Look.mint).frame(width: 16, height: 16).overlay(Circle().stroke(Look.night, lineWidth: 3)).offset(x: 5, y: -5) } }
                Text(app.newest.name).font(.caption).multilineTextAlignment(.center).lineLimit(2)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain).accessibilityElement(children: .ignore)
        .accessibilityLabel(app.newest.name + (app.hasUpdate ? ", new version" : app.installed == nil ? ", not installed" : ", installed")).accessibilityAddTraits(.isButton)
    }

    private func row(_ app: ShelfApp) -> some View {
        let b = app.newest
        return HStack(spacing: 12) {
            Button { open = Chosen(id: app.id) } label: {
                HStack(spacing: 12) {
                    Icon(build: b, side: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(b.name).font(.body.weight(.semibold)).lineLimit(type.isAccessibilitySize ? 3 : 1)
                        Text(facts(b)).font(.footnote).foregroundColor(Look.soft).lineLimit(type.isAccessibilitySize ? 3 : 1)
                        Text(line(app)).font(.footnote).foregroundColor(app.hasUpdate ? Look.mint : Look.soft).lineLimit(type.isAccessibilitySize ? 3 : 1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            InstallPill(app: app)
        }
        .padding(.vertical, 8)
    }

    private func facts(_ b: Build) -> String { [b.version, Look.size(b.bytes), b.minimumIOS.map { "iOS \($0)+" } ?? ""].filter { !$0.isEmpty }.joined(separator: ", ") }

    private func line(_ app: ShelfApp) -> String {
        let when = app.newest.added.map { "added \(Look.day($0))" }
        if case .update(let from) = app.state { return (from.isEmpty || from == app.newest.version ? "New build" : "You have \(from)") + (when.map { ", \($0)" } ?? "") }
        return when?.opened ?? app.id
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
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Look.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func pose() {
        asList = picture == "list" || picture == "flow"; order = .newest
        if picture == "details" { open = Chosen(id: "uk.co.jzmxl.cookalong") }
        if picture == "refused" { open = Chosen(id: "sample.player") }
        if picture == "settings" { settings = true }
        if picture == "missing" { onlyMissing = true; asList = true }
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

struct ProgressCard: View {
    var running: Running
    var waiting: [Build]
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.accessibilityReduceMotion) private var still

    private var words: (String, String, Double) {
        switch running.stage {
        case .asking: return ("Asking appdb", "Step 1 of 3", 0.12)
        case .signing: return ("appdb is signing it", "Step 2 of 3. Big apps can take a few minutes.", 0.5)
        case .ready: return ("Tap Install when iPhone asks", "Step 3 of 3. It then appears on your Home Screen.", 0.85)
        case .pushed: return ("Sent to your iPhone", "appdb is installing it for you.", 1)
        case .done: return ("Installed", "It's on your Home Screen.", 1)
        case .failed(let why): return ("Didn't install", why, 0)
        }
    }
    private var failed: Bool { if case .failed = running.stage { return true }; return false }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Icon(build: running.build, side: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(running.build.name).font(.headline).lineLimit(1)
                    Text(words.0).font(.subheadline.weight(.medium)).foregroundColor(failed ? Look.coral : Look.mint)
                    Text(words.1).font(.footnote).foregroundColor(Look.soft).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button { model.dismiss() } label: { Image(systemName: "xmark").font(.subheadline.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundColor(Look.soft).accessibilityLabel(running.stage.isOver ? "Close" : "Cancel install").padding(-8)
            }
            if !failed {
                GeometryReader { g in
                    Capsule().fill(Look.raised).overlay(alignment: .leading) { Capsule().fill(Look.mint).frame(width: g.size.width * words.2) }
                }
                .frame(height: 6).animation(still ? nil : .easeOut(duration: 0.5), value: words.2).accessibilityHidden(true)
            }
            if failed { Button("Try again") { model.tryAgain() }.buttonStyle(Pill()) }
            if case .ready = running.stage {
                HStack(spacing: 8) {
                    Button("Ask again") { model.showPrompt() }.buttonStyle(Pill())
                    Button("It installed") { model.itInstalled() }.buttonStyle(Pill(quiet: true))
                }
            }
            ForEach(waiting) { b in
                HStack(spacing: 10) {
                    Icon(build: b, side: 28)
                    Text("Next: \(b.name)").font(.footnote).foregroundColor(Look.soft).lineLimit(1)
                    Spacer()
                    Button("Remove") { model.unqueue(b) }.font(.footnote).frame(minHeight: 44)
                }
            }
        }
        .padding(16).background(failed ? Look.card : Look.pine, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
