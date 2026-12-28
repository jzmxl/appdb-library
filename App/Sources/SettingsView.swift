import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.dismiss) private var close
    @State private var leaving = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row("iPhone on appdb", model.phone?.model)
                    row("Email", model.phone?.email)
                    row("Signing with", model.phone?.method)
                } header: { Text("Your appdb account") } footer: { Text("Installs go to the iPhone named here. If it's a different one, sign out and use a code from this iPhone.") }
                if let notices = model.phone?.notices, !notices.isEmpty {
                    Section("From appdb") { ForEach(notices, id: \.self) { Text($0).font(.subheadline).listRowBackground(Look.card) } }
                }
                Section {
                    Link("Open appdb devices page", destination: URL(string: "https://appdb.to/my/devices")!).listRowBackground(Look.card)
                    Button("Sign out", role: .destructive) { leaving = true }.listRowBackground(Look.card)
                }
                Section { row("App Shelf", Bundle.main.infoDictionary.map { "\($0["CFBundleShortVersionString"] ?? "") (\($0["CFBundleVersion"] ?? ""))" }) }
            }
            .scrollContentBackground(.hidden).background(Look.night.ignoresSafeArea())
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { close() } } }
            .confirmationDialog("Sign out of appdb?", isPresented: $leaving, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) { close(); model.signOut() }
            } message: { Text("Your library stays on appdb. You'll need a new code to sign back in here.") }
            .task { if !model.isPosed { await model.loadPhone() } }
        }
    }

    private func row(_ name: String, _ value: String?) -> some View {
        HStack { Text(name); Spacer(); Text(value ?? "Not known").foregroundColor(Look.soft).multilineTextAlignment(.trailing) }.listRowBackground(Look.card)
    }
}
