import SwiftUI

struct SignInView: View {
    @EnvironmentObject private var model: ShelfModel
    @State private var code = ""
    @State private var busy = false
    @FocusState private var typing: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("App Installer").font(.system(.largeTitle, design: .rounded).weight(.bold))
                    Text("Your appdb library, ready to install.").font(.title3).foregroundColor(Look.soft)
                }
                .padding(.top, 48)

                step(1, "Get your code", "Open your devices page on appdb with this iPhone. The code is under the part about linking a new device.") {
                    Link(destination: URL(string: "https://appdb.to/my/devices")!) { Label("Open appdb", systemImage: "safari") }.buttonStyle(Wide(quiet: true))
                }
                step(2, "Enter it here", "Capital and small letters matter.") {
                    HStack(spacing: 10) {
                        TextField("Link code", text: $code)
                            .font(.system(.title3, design: .monospaced)).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.go).focused($typing).onSubmit(go)
                            .padding(.horizontal, 14).frame(minHeight: 50).background(Look.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        PasteButton(payloadType: String.self) { found in Task { @MainActor in code = found.first ?? code } }
                            .labelStyle(.iconOnly).buttonBorderShape(.capsule).tint(Look.raised)
                    }
                    if let note = model.signInNote {
                        Label(note, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundColor(Look.coral)
                    }
                    Button(action: go) { if busy { ProgressView().tint(Look.ink) } else { Text("Sign in") } }
                        .buttonStyle(Wide()).disabled(busy || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Label("Your login is kept in this iPhone's Keychain and only ever sent to appdb.", systemImage: "lock.fill").font(.footnote).foregroundColor(Look.soft)
            }
            .padding(24).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Look.night.ignoresSafeArea())
    }

    private func step<C: View>(_ n: Int, _ title: String, _ words: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(n). \(title)").font(.headline)
            Text(words).font(.subheadline).foregroundColor(Look.soft)
            content()
        }
    }

    private func go() {
        guard !busy, !code.isEmpty else { return }
        busy = true; typing = false
        Task { await model.signIn(code); busy = false }
    }
}
