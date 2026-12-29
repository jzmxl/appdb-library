import ShelfKit
import SwiftUI

/// Shows what is in the files you picked before anything is sent.
struct ReviewView: View {
    @EnvironmentObject private var model: ShelfModel
    private var good: Int { model.review.filter { $0.info != nil }.count }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(good == 0 ? "Can't use this" : good == 1 ? "Install this app?" : "Install these \(good) apps?").font(.title2.weight(.bold))
                ForEach(model.review) { c in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 14) {
                            FileIcon(info: c.info, side: 60)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(c.info?.name ?? c.file.lastPathComponent).font(.headline).lineLimit(2)
                                if let i = c.info {
                                    Text([i.version, Look.size(i.bytes), i.minimumIOS.map { "iOS \($0)+" } ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")).font(.subheadline).foregroundColor(Look.soft)
                                    Text(i.bundleID).font(.footnote).foregroundColor(Look.soft).lineLimit(1).truncationMode(.middle)
                                }
                            }
                        }
                        if let w = warning(c) { Label(w, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundColor(Look.coral) }
                        else if let h = hint(c) { Text(h).font(.subheadline).foregroundColor(Look.soft) }
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading).panel()
                }
                if good > 0 {
                    VStack(spacing: 10) {
                        Button("Install") { model.addReviewed(install: true) }.buttonStyle(Wide())
                        Button("Only add to my library") { model.addReviewed(install: false) }.buttonStyle(Wide(quiet: true))
                    }
                    Text("The file goes to your private appdb library, appdb signs it, then your iPhone asks to install it. Keep App Shelf open while it uploads.").font(.footnote).foregroundColor(Look.soft)
                } else { Button("Close") { model.dropReview() }.buttonStyle(Wide(quiet: true)) }
            }
            .padding(20).padding(.top, 14).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .background(Look.night.ignoresSafeArea()).presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }

    private func warning(_ c: Candidate) -> String? {
        if let p = c.problem { return p }
        guard let i = c.info, i.needsNewer(than: UIDevice.current.systemVersion) else { return nil }
        return "Needs iOS \(i.minimumIOS ?? "") or later. This iPhone has \(UIDevice.current.systemVersion)."
    }
    private func hint(_ c: Candidate) -> String? {
        guard let i = c.info, let mine = model.apps.first(where: { $0.id == i.bundleID }) else { return nil }
        return mine.builds.contains { $0.version == i.version } ? "Your library already has a \(i.version) build of this app." : "Your library has version \(mine.newest.version)."
    }
}

struct FileIcon: View {
    var info: IpaInfo?
    var side: CGFloat
    var body: some View {
        if let d = info?.icon, let i = UIImage(data: d) {
            Image(uiImage: i).resizable().scaledToFill().frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)).accessibilityHidden(true)
        } else { Icon(build: Build(id: 0, name: info?.name ?? "?", bundleID: "", version: ""), side: side) }
    }
}

struct UploadCard: View {
    var upload: Upload
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.accent) private var accent

    private var words: (String, Double?) {
        switch upload.phase {
        case .waiting: return ("Waiting its turn", 0)
        case .fetching(let v): return ("Downloading from GitHub, \(Int(v * 100))%", v * 0.4)
        case .sending(let v): return ("Sending to appdb, \(Int(v * 100))%", v * 0.85)
        case .checking(let w): return (w, 0.92)
        case .done: return ("In your library", 1)
        case .failed(let w): return (w, nil)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                FileIcon(info: upload.info ?? IpaInfo(name: upload.name, bundleID: "", version: ""), side: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(upload.name).font(.headline).lineLimit(1)
                    Text(words.0).font(.footnote).monospacedDigit().foregroundColor(words.1 == nil ? Look.coral : Look.soft).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button { model.clear(upload) } label: { Image(systemName: "xmark").font(.subheadline.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundColor(Look.soft).accessibilityLabel(upload.isOver ? "Close" : "Stop adding \(upload.name)").padding(-8)
            }
            if let v = words.1 { Bar(value: v) } else { Button("Try again") { model.retry(upload) }.buttonStyle(Pill()) }
        }
        .padding(14).panel()
    }
}

struct LinkView: View {
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.dismiss) private var close
    @State private var text = ""
    @State private var install = true

    private var link: URL? {
        guard let u = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), u.scheme?.lowercased() == "https", u.host?.contains(".") == true else { return nil }
        return u
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Add from a link").font(.title2.weight(.bold))
                Text("Paste a direct link to an .ipa file. appdb downloads it itself, so it doesn't use your data. The link must work without signing in.").font(.subheadline).foregroundColor(Look.soft)
                TextField("https://", text: $text).keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 14).frame(minHeight: 50).background(Look.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Toggle("Install when it's ready", isOn: $install)
                Button("Add") { if let link { model.add(link: link, install: install); close() } }.buttonStyle(Wide()).disabled(link == nil)
            }
            .padding(20).padding(.top, 14).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .background(Look.night.ignoresSafeArea()).presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
}

struct SourcesView: View {
    @EnvironmentObject private var model: ShelfModel
    @Environment(\.dismiss) private var close
    @State private var text = ""
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("owner/repo", text: $text).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done).onSubmit(add)
                        if busy { ProgressView() } else { Button("Add", action: add).disabled(text.isEmpty) }
                    }
                    if let problem { Text(problem).font(.footnote).foregroundColor(Look.coral) }
                } header: { Text("Follow a repo") } footer: { Text("App Shelf looks for new releases that include an .ipa. The repo has to be public.") }
                    .listRowBackground(Look.card)
                Section("App Shelf") { line(model.me, isMe: true) }.listRowBackground(Look.card)
                if !model.extras.sources.isEmpty {
                    Section("Your repos") {
                        ForEach(model.extras.sources) { line($0) }.onDelete { model.extras.sources.remove(atOffsets: $0) }
                    }
                    .listRowBackground(Look.card)
                }
            }
            .scrollContentBackground(.hidden).background(Look.night.ignoresSafeArea())
            .navigationTitle("GitHub releases").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { close() } } }
            .refreshable { await Task { await model.checkSources() }.value }
            .task { await model.checkSources() }
        }
    }

    private func add() {
        guard !busy, !text.isEmpty else { return }
        busy = true
        Task { problem = await model.follow(text); if problem == nil { text = "" }; busy = false }
    }

    private func line(_ s: Source, isMe: Bool = false) -> some View {
        let new = isMe ? model.selfUpdate != nil : s.hasNew
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(isMe ? "App Shelf" : s.repo).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                if let p = model.sourceProblems[s.repo] { Text(p).font(.footnote).foregroundColor(Look.coral) }
                else if let r = s.latest { Text([r.tag, r.date > .distantPast ? Look.day(r.date) : "", Look.size(r.bytes)].filter { !$0.isEmpty }.joined(separator: ", ")).font(.footnote).foregroundColor(Look.soft) }
                else { Text(model.checkingSources ? "Checking" : "Not checked yet").font(.footnote).foregroundColor(Look.soft) }
            }
            Spacer(minLength: 0)
            if new { Button(isMe ? "Update" : s.taken == nil ? "Install" : "Update") { model.add(s); close() }.buttonStyle(Pill()) }
            else if s.latest != nil { Text("Up to date").font(.footnote).foregroundColor(Look.soft) }
        }
    }
}
