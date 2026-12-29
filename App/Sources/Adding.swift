import ShelfKit
import SwiftUI

/// Something on its way into your library.
struct Upload: Identifiable, Equatable {
    enum Origin: Equatable { case file(URL), link(URL), release(String, Release), library(Build)
        var library: Build? { if case .library(let b) = self { return b }; return nil }
    }
    enum Phase: Equatable { case waiting, fetching(Double), sending(Double), checking(String), done, failed(String) }
    var id = UUID().uuidString
    var name: String
    var info: IpaInfo?
    var origin: Origin
    var phase = Phase.waiting
    var installAfter: Bool
    var original: URL?
    var track = Track([], bytes: 0)
    /// Set while waiting to try again.
    var retrying: String?
    /// appdb's name for this upload. A new one is used for each try.
    var job = AppdbClient.newJob()
    var isOver: Bool { switch phase { case .done, .failed: return true; default: return false } }

    init(name: String, info: IpaInfo? = nil, origin: Origin, phase: Phase = .waiting, installAfter: Bool, original: URL? = nil) {
        self.name = name; self.info = info; self.origin = origin; self.phase = phase; self.installAfter = installAfter; self.original = original
        var kinds: [StepKind] = installAfter ? [.check, .sign, .install] : [.check]
        var bytes = info?.bytes ?? 0
        switch origin {
        case .file: kinds.insert(.upload, at: 0)
        case .release(_, let r): kinds.insert(contentsOf: [.download, .upload], at: 0); bytes = r.bytes
        case .library: kinds.insert(contentsOf: [.download, .upload], at: 0)
        case .link: break
        }
        track = Track(kinds, bytes: bytes)
    }
}

extension ShelfModel {
    /// Reads files you picked, then asks what to do with them.
    func pick(_ urls: [URL]) async {
        guard signedIn else { note = "Sign in first, then open the file again."; return }
        reading = true
        for u in urls { review += await Task.detached { Inbox.take(u) }.value }
        reading = false
    }

    func dropReview() { review.forEach { Inbox.remove($0.file) }; review = [] }

    func addReviewed(install: Bool) {
        uploads += review.compactMap { c in c.info.map { Upload(name: $0.name, info: $0, origin: .file(c.file), installAfter: install, original: c.original) } }
        review = []
        startSending()
    }

    func add(link: URL, install: Bool) {
        let name = link.deletingPathExtension().lastPathComponent
        uploads.append(Upload(name: name.isEmpty ? link.host ?? "App" : name, origin: .link(link), installAfter: install))
        startSending()
    }

    func add(_ source: Source) {
        guard let r = source.latest, !uploads.contains(where: { !$0.isOver && $0.origin == .release(source.repo, r) }) else { return }
        uploads.append(Upload(name: source.repo == me.repo ? "App Installer" : String(source.repo.split(separator: "/").last ?? ""), origin: .release(source.repo, r), installAfter: true))
        startSending()
    }

    func clear(_ u: Upload) {
        if !u.isOver, u.phase != .waiting { sending?.cancel(); sending = nil }
        if case .file(let f) = u.origin { Inbox.remove(f) }
        uploads.removeAll { $0.id == u.id }
        startSending()
    }

    func retry(_ u: Upload) {
        guard let i = uploads.firstIndex(where: { $0.id == u.id }) else { return }
        let old = uploads[i]
        uploads[i] = Upload(name: old.name, info: old.info, origin: old.origin, installAfter: old.installAfter, original: old.original)
        startSending()
    }

    var waitingUploads: [Upload] { uploads.filter { $0.phase == .waiting } }
    func moveUploads(_ from: IndexSet, _ to: Int) {
        var w = waitingUploads
        w.move(fromOffsets: from, toOffset: to)
        uploads = uploads.filter { $0.phase != .waiting } + w
    }

    func startSending() {
        defer { stayAwake() }
        guard sending == nil, !paused, let u = waitingUploads.first else { return }
        sending = Task {
            // Leaving the app gives an upload roughly another half a minute.
            let grace = Grace()
            await send(u)
            grace.end()
            guard !Task.isCancelled else { return }
            sending = nil
            startSending()
        }
    }

    private func change(_ id: String, _ how: (inout Upload) -> Void) { if let i = uploads.firstIndex(where: { $0.id == id }) { how(&uploads[i]) } }

    private func set(_ id: String, _ phase: Upload.Phase) {
        guard !Task.isCancelled else { return }
        change(id) { u in
            u.phase = phase; u.retrying = nil
            switch phase {
            case .fetching: u.track.begin(.download)
            case .sending: u.track.begin(.upload)
            case .checking: u.track.begin(.check)
            case .done: u.track.finish()
            default: break
            }
        }
    }

    /// Tries again by itself when the connection drops, waiting a little longer each time.
    private func steady<T>(_ id: String, _ work: () async throws -> T) async throws -> T {
        for wait in [5, 15, 45] {
            do { return try await work() }
            catch let e as URLError where e.code != .cancelled && !Task.isCancelled {
                change(id) { $0.retrying = "The connection dropped. Trying again in \(wait) seconds." }
                try await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000_000)
                change(id) { $0.retrying = nil; $0.track.restart(); $0.job = AppdbClient.newJob() }
            }
        }
        return try await work()
    }

    /// Progress comes from the network's own thread, sometimes late, so it may only move forward within its own step.
    private func progress(_ id: String, fetching: Bool) -> @Sendable (Double) -> Void {
        { [weak self] v in
            Task { @MainActor in
                guard let self, let i = self.uploads.firstIndex(where: { $0.id == id }) else { return }
                if fetching, case .fetching(let old) = self.uploads[i].phase, v > old { self.uploads[i].phase = .fetching(v); self.uploads[i].track.report(v) }
                if !fetching, case .sending(let old) = self.uploads[i].phase, v > old { self.uploads[i].phase = .sending(v); self.uploads[i].track.report(v) }
            }
        }
    }

    private func send(_ u: Upload) async {
        do {
            if !loaded { await refreshAnew() }
            let before = Set(builds.map(\.id))
            var bundle = u.info?.bundleID, mark: String?
            switch u.origin {
            case .link(let link):
                set(u.id, .checking("appdb is downloading it"))
                try await client.add(link: link, job: u.job)
            case .file(let file):
                mark = try await push(file, u, bundle)
            case .library(let b):
                let file = try Inbox.place("app.ipa")
                defer { Inbox.remove(file) }
                try await fetch(b, u, to: file)
                mark = try await push(file, u, bundle)
            case .release(let repo, let r):
                set(u.id, .fetching(0))
                let file = try Inbox.place(r.file)
                defer { Inbox.remove(file) }
                try await steady(u.id) { set(u.id, .fetching(0)); try await download(r.url, file, progress(u.id, fetching: true)) }
                let info = try await Task.detached { try IpaFile.read(file) }.value
                bundle = info.bundleID
                if let i = uploads.firstIndex(where: { $0.id == u.id }) { uploads[i].info = info; uploads[i].name = info.name; uploads[i].track.bytes = info.bytes }
                took(repo, r, info)
                mark = try await push(file, u, bundle)
            }
            set(u.id, .checking("appdb is checking it"))
            try await waitForCheck(u.id, uploads.first { $0.id == u.id }?.job ?? u.job)
            await refreshAnew()
            let new = builds.filter { !before.contains($0.id) && (bundle == nil || $0.bundleID == bundle) }.min { $0.place < $1.place }
            if case .release(let repo, let r) = u.origin { took(repo, r) }
            if let new, let mark { extras.dressed[new.id] = mark }
            if case .file(let f) = u.origin { Inbox.remove(f) }
            if let o = u.original { try? FileManager.default.removeItem(at: o); lookInFolder() }
            set(u.id, .done)
            if u.installAfter {
                if let new {
                    // One card for the whole trip: the install carries on from the upload's timings.
                    carried[new.id] = uploads.first { $0.id == u.id }?.track
                    uploads.removeAll { $0.id == u.id }
                    installAsItIs(new)
                    return
                } else { note = "\(u.name) was accepted, but hasn't appeared in your library yet. Pull down to refresh in a moment." }
            }
            if let new { tidy(Self.key(new)) }
            let id = u.id
            Task { try? await Task.sleep(nanoseconds: 4_000_000_000); uploads.removeAll { $0.id == id } }
        } catch is CancellationError {
        } catch AppdbError.signedOut(let why) { signOut(because: why)
        } catch {
            if Task.isCancelled { return }
            let why = error is URLError ? "The connection keeps dropping. Keep App Installer open and try again." : error.localizedDescription
            set(u.id, .failed(why))
            if u.installAfter, let f = uploads.first(where: { $0.id == u.id }) {
                log.append(LogEntry(name: f.name, bundleID: f.info?.bundleID ?? "", version: f.info?.version ?? "", bytes: f.track.bytes, took: f.track.took, error: why))
            }
        }
    }

    /// Gets a library app's file back: from GitHub if that is where it came from, otherwise appdb signs a copy and hands it over.
    private func fetch(_ b: Build, _ u: Upload, to file: URL) async throws {
        set(u.id, .fetching(0))
        if let r = extras.sources.first(where: { $0.holds == b.bundleID && $0.version == b.version && $0.latest?.tag == $0.taken })?.latest {
            try await steady(u.id) { set(u.id, .fetching(0)); try? FileManager.default.removeItem(at: file); try await download(r.url, file, progress(u.id, fetching: true)) }
        } else {
            // Tickets go stale, so ask for a new one.
            await refreshAnew()
            change(u.id) { $0.track.signsFirst = true }
            let c = client, get = download
            let started = try await c.requestFile(builds.first { $0.id == b.id } ?? b)
            // appdb lists this as an install, which it isn't.
            if let line = started.history { forget(line) }
            let link = try await c.fileLink(started) { m in
                let list = try Inbox.place("list")
                defer { Inbox.remove(list) }
                try await get(m, list) { _ in }
                return try Data(contentsOf: list)
            }
            change(u.id) { $0.track.signsFirst = false; $0.track.restart() }
            try await steady(u.id) { try? FileManager.default.removeItem(at: file); try await get(link, file, progress(u.id, fetching: true)) }
        }
        guard try await Task.detached(operation: { try IpaFile.read(file) }).value.bundleID == b.bundleID else { throw AppdbError.refused("appdb changed this app's ID when it signed the copy, so that copy can't be used.") }
    }

    /// Puts your icon in, then uploads. Gives back a mark for the icon it now has, or nil if it was left alone.
    private func push(_ plain: URL, _ u: Upload, _ bundle: String?) async throws -> String? {
        guard let bundle else { try await send(plain, u); return nil }
        let icon = extras.icons[bundle]
        var again = false
        if case .library = u.origin { again = true }
        guard icon != nil || again else { try await send(plain, u); return nil }
        let pictures = icon.flatMap(IconArt.pictures)
        let changed = try Inbox.place(plain.lastPathComponent)
        defer { Inbox.remove(changed) }
        do { try await Task.detached { try Dress.change(plain, pictures: pictures, to: changed) }.value }
        catch {
            if again { throw error }
            note = "\(u.name) kept its own icon. \(error.localizedDescription)"
            try await send(plain, u)
            return nil
        }
        if let i = uploads.firstIndex(where: { $0.id == u.id }), let icon { uploads[i].info?.icon = icon }
        try await send(changed, u)
        return Extras.mark(icon)
    }

    /// For when appdb won't give a file back: you pick the original yourself.
    func supply(_ u: Upload) {
        guard case .library(let b) = u.origin else { return }
        FilePicker.shared.show([.ipa, .zip, .data], many: false) { urls in
            Task {
                guard let url = urls.first else { return }
                self.reading = true
                let got = await Task.detached { Inbox.take(url) }.value
                self.reading = false
                guard let c = got.first(where: { $0.info?.bundleID == b.bundleID }), let i = self.uploads.firstIndex(where: { $0.id == u.id }) else {
                    got.forEach { Inbox.remove($0.file) }
                    self.note = "That isn't \(b.name). Pick the .ipa with the app ID \(b.bundleID)."
                    return
                }
                self.uploads[i] = Upload(name: b.name, info: c.info, origin: .file(c.file), installAfter: true, original: c.original)
                self.startSending()
            }
        }
    }

    private func send(_ file: URL, _ u: Upload) async throws {
        let c = client, id = u.id
        let (data, code) = try await steady(id) {
            set(id, .sending(0))
            let body = try Inbox.place("body"), job = uploads.first { $0.id == id }?.job ?? u.job
            defer { Inbox.remove(body) }
            let request = try await Task.detached { try c.prepareUpload(of: file, job: job, into: body) }.value
            return try await upload(request, body, progress(id, fetching: false))
        }
        try c.accept(data, code)
    }

    private func waitForCheck(_ id: String, _ job: String) async throws {
        var lost = 0
        for _ in 0..<600 {
            try await Task.sleep(nanoseconds: 1_500_000_000)
            do {
                guard let c = try await client.checks().first(where: { $0.id == job }) else { continue }
                lost = 0
                if c.failed { throw AppdbError.refused(c.words) }
                if c.finished { return }
                if !c.words.isEmpty { set(id, .checking(c.words)) }
            } catch AppdbError.offline { lost += 1; if lost > 40 { throw AppdbError.offline } }
        }
        throw AppdbError.refused("appdb is taking a long time to check this. It may still turn up in your library.")
    }

    // MARK: GitHub

    var myBuild: Int { Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0 }
    var selfUpdate: Source? { me.latest.flatMap { GitHub.buildNumber($0.tag) }.map { $0 > myBuild } == true ? me : nil }
    /// Releases you haven't fetched yet, App Installer's own first.
    var news: [Source] { [selfUpdate].compactMap { $0 } + extras.sources.filter { $0.hasNew && $0.taken != nil } }

    private func took(_ repo: String, _ r: Release, _ info: IpaInfo? = nil) {
        guard let i = extras.sources.firstIndex(where: { $0.repo == repo }) else { return }
        if let info { extras.sources[i].holds = info.bundleID; extras.sources[i].version = info.version } else { extras.sources[i].taken = r.tag }
    }

    func follow(_ text: String) async -> String? {
        guard let repo = GitHub.repo(from: text) else { return "Type it as owner/repo, or paste the repo's GitHub link." }
        if repo.lowercased() == me.id || extras.sources.contains(where: { $0.id == repo.lowercased() }) { return "That one is already here." }
        do {
            guard let r = try await latest(repo) else { return "That repo has no release with an .ipa in it." }
            extras.sources.append(Source(repo: repo, latest: r))
            return nil
        } catch { return error.localizedDescription }
    }

    private func latest(_ repo: String) async throws -> Release? {
        let data: Data, code: Int
        do { (data, code) = try await Line.shared.ask(GitHub.request(repo)) } catch { throw AppdbError.refused("Can't reach GitHub. Check your connection.") }
        return try GitHub.newest(data, code)
    }

    /// GitHub only allows 60 checks an hour, so the automatic ones are spaced out.
    func checkSources(ifOlderThan age: TimeInterval = 0) async {
        guard live, !checkingSources, Date.now.timeIntervalSince(sourcesCheckedAt) >= age else { return }
        checkingSources = true; sourcesCheckedAt = .now
        defer { checkingSources = false }
        if let r = try? await latest(me.repo) { me.latest = r }
        for repo in extras.sources.map(\.repo) {
            do {
                let r = try await latest(repo)
                sourceProblems[repo] = nil
                if let r, let i = extras.sources.firstIndex(where: { $0.repo == repo }) { extras.sources[i].latest = r }
            } catch { sourceProblems[repo] = error.localizedDescription }
        }
    }

    func checkInBackground() async {
        Alerts.scheduleCheck()
        await checkSources()
        for s in extras.sources where s.hasNew && s.taken != nil && s.told != s.latest?.tag {
            Alerts.say("New build of \(s.repo.split(separator: "/").last ?? "")", "\(s.latest?.tag ?? "") is out on GitHub. Open App Installer to install it.", id: s.id)
            if let i = extras.sources.firstIndex(where: { $0.repo == s.repo }) { extras.sources[i].told = s.latest?.tag }
        }
    }
}
