import ShelfKit
import SwiftUI

struct SettingsView: View {
    var start: String?
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.dismiss) private var close
    @AppStorage("accent") private var accent = Accent.mint
    @AppStorage("lock") private var lock = false
    @AppStorage("alerts") private var alerts = false
    @State private var path: [String] = []
    @State private var leaving = false
    @State private var saving = false
    @State private var loading = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    row("iPhone on appdb", model.phone?.model)
                    row("Email", model.phone?.email)
                    row("Signing with", model.phone?.method)
                    if let d = model.phone?.plusUntil { row(d > .now ? "PLUS until" : "PLUS ended", d.formatted(date: .abbreviated, time: .omitted)) }
                    if let n = model.phone?.freeInstallsLeft, (model.phone?.plusUntil ?? .distantPast) < .now { row("Free installs left", "\(n)") }
                    if let p = model.phone?.certificateProblem { Label(p, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundColor(Look.coral) }
                    ForEach(model.phone?.notices ?? [], id: \.self) { Text($0).font(.subheadline) }
                } header: { Text("Your appdb account") } footer: { Text("Installs go to the iPhone named here. If it's a different one, sign out and use a code from this iPhone.") }
                    .listRowBackground(Look.card)
                Section {
                    NavigationLink("Storage", value: "storage")
                    NavigationLink("Activity", value: "activity")
                }
                .listRowBackground(Look.card)
                Section {
                    HStack {
                        Text("Colour")
                        Spacer()
                        ForEach(Accent.allCases, id: \.self) { a in
                            Button { accent = a } label: {
                                Circle().fill(a.color).frame(width: 24, height: 24).overlay { if a == accent { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundColor(Look.ink) } }.frame(width: 38, height: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityLabel(a.rawValue).accessibilityAddTraits(a == accent ? .isSelected : [])
                        }
                    }
                    Toggle("Ask for Face ID", isOn: Binding { lock } set: { on in Task { if await Locked<EmptyView>.check(on ? "Turn on the lock" : "Turn off the lock") { lock = on } } })
                    Toggle("Notifications", isOn: Binding { alerts } set: { on in
                        Task {
                            alerts = on ? await Alerts.allow() : false
                            if on && !alerts { model.note = "Notifications are off for App Shelf. Turn them on in the iPhone's Settings app." }
                            Alerts.remind(plusUntil: model.phone?.plusUntil)
                        }
                    })
                } header: { Text("App Shelf") } footer: { Text("Notifications tell you about new GitHub releases, and when PLUS has a week left. iOS decides how often App Shelf can check.") }
                    .listRowBackground(Look.card)
                Section {
                    Button("Save a backup") { saving = true }
                    Button("Load a backup") { loading = true }
                } footer: { Text("Holds your pins, notes, hidden apps, install options and GitHub repos. Your login is never in it.") }
                    .listRowBackground(Look.card)
                Section {
                    Button("Clear stuck installs") { Task { await model.clearStuck() } }
                    Link("Open appdb devices page", destination: URL(string: "https://appdb.to/my/devices")!)
                    Button("Sign out", role: .destructive) { leaving = true }
                }
                .listRowBackground(Look.card)
                Section { row("Version", Bundle.main.infoDictionary.map { "\($0["CFBundleShortVersionString"] ?? "") (\($0["CFBundleVersion"] ?? ""))" }) }.listRowBackground(Look.card)
            }
            .scrollContentBackground(.hidden).background(Look.night.ignoresSafeArea())
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { if $0 == "storage" { StorageView() } else { ActivityView() } }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { close() } } }
            .confirmationDialog("Sign out of appdb?", isPresented: $leaving, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) { close(); model.signOut() }
            } message: { Text("Your library stays on appdb. You'll need a new code to sign back in here.") }
            .fileExporter(isPresented: $saving, document: BackupFile(model.extras), contentType: .json, defaultFilename: "App Shelf backup") { _ in }
            .background { Color.clear.fileImporter(isPresented: $loading, allowedContentTypes: [.json]) { load($0) } }
            .alert(model.note ?? "", isPresented: Binding { model.note != nil } set: { if !$0 { model.note = nil } }) { Button("OK") {} }
            .onAppear { if let start, path.isEmpty { path = [start] } }
            .task { await model.loadAccount() }
        }
    }

    private func load(_ picked: Result<URL, Error>) {
        guard case .success(let url) = picked else { return }
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: url), let e = try? JSONDecoder().decode(Extras.self, from: d) else { model.note = "That isn't an App Shelf backup."; return }
        model.extras.merge(e)
        model.note = "Backup loaded."
    }

    private func row(_ name: String, _ value: String?) -> some View {
        HStack { Text(name); Spacer(); Text(value ?? "Not known").foregroundColor(Look.soft).multilineTextAlignment(.trailing) }
    }
}
