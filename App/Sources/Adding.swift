import ShelfKit
import SwiftUI

/// Something on its way into your library.
struct Upload: Identifiable, Equatable {
    enum Origin: Equatable { case file(URL), link(URL), release(String, Release) }
    enum Phase: Equatable { case waiting, fetching(Double), sending(Double), checking(String), done, failed(String) }
    var id = AppdbClient.newJob()
    var name: String
    var info: IpaInfo?
    var origin: Origin
    var phase = Phase.waiting
    var installAfter: Bool
    var original: URL?
    var isOver: Bool { switch phase { case .done, .failed: return true; default: return false } }
}

extension ShelfModel {
    /// Reads files you picked, then asks what to do with them.
    func pick(_ urls: [URL]) async {
        guard signedIn else { note = "Sign in first, then open the file again."; return }
        reading = true
        for u in urls { review.append(await Task.detached { Inbox.take(u) }.value) }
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
        uploads.append(Upload(name: source.repo == me.repo ? "App Shelf" : String(source.repo.split(separator: "/").last ?? ""), origin: .release(source.repo, r), installAfter: true))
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
        uploads[i].id = AppdbClient.newJob(); uploads[i].phase = .waiting
        startSending()
    }

    private func startSending() {
        guard sending == nil, let u = uploads.first(where: { $0.phase == .waiting }) else { UIApplication.shared.isIdleTimerDisabled = false; return }
        UIApplication.shared.isIdleTimerDisabled = true
        sending = Task {
            // Leaving the app gives an upload roughly another half a minute.
            let extra = UIApplication.shared.beginBackgroundTask()
            await send(u)
            UIApplication.shared.endBackgroundTask(extra)
            guard !Task.isCancelled else { return }
            sending = nil
            startSending()
        }
    }

    private func set(_ id: String, _ phase: Upload.Phase) { if !Task.isCancelled, let i = uploads.firstIndex(where: { $0.id == id }) { uploads[i].phase = phase } }

    /// Progress comes from the network's own thread, sometimes late, so it may only move forward within its own step.
    private func progress(_ id: String, fetching: Bool) -> @Sendable (Double) -> Void {
        { [weak self] v in
            Task { @MainActor in
                guard let self, let i = self.uploads.firstIndex(where: { $0.id == id }) else { return }
                if fetching, case .fetching(let old) = self.uploads[i].phase, v > old { self.uploads[i].phase = .fetching(v) }
                if !fetching, case .sending(let old) = self.uploads[i].phase, v > old { self.uploads[i].phase = .sending(v) }
            }
        }
    }

    private func send(_ u: Upload) async {
        do {
            if !loaded { await refreshAnew() }
            let before = Set(builds.map(\.id))
            var bundle = u.info?.bundleID
            switch u.origin {
            case .link(let link):
                set(u.id, .checking("appdb is downloading it"))
                try await client.add(link: link, job: u.id)
            case .file(let file):
                try await push(file, u)
            case .release(_, let r):
                set(u.id, .fetching(0))
                let file = try Inbox.place(r.file)
                defer { Inbox.remove(file) }
                try await Line.shared.download(r.url, to: file, progress(u.id, fetching: true))
                let info = try await Task.detached { try IpaFile.read(file) }.value
                bundle = info.bundleID
                if let i = uploads.firstIndex(where: { $0.id == u.id }) { uploads[i].info = info; uploads[i].name = info.name }
                try await push(file, u)
            }
            set(u.id, .checking("appdb is checking it"))
            try await waitForCheck(u.id)
            await refreshAnew()
            let new = builds.filter { !before.contains($0.id) && (bundle == nil || $0.bundleID == bundle) }.min { $0.place < $1.place }
            if case .release(let repo, let r) = u.origin { took(repo, r) }
            if case .file(let f) = u.origin { Inbox.remove(f) }
            if let o = u.original { try? FileManager.default.removeItem(at: o); lookInFolder() }
            set(u.id, .done)
            if u.installAfter {
                if let new { install(new) } else { note = "\(u.name) was accepted, but hasn't appeared in your library yet. Pull down to refresh in a moment." }
            }
            let id = u.id
            Task { try? await Task.sleep(nanoseconds: 4_000_000_000); uploads.removeAll { $0.id == id } }
        } catch is CancellationError {
        } catch AppdbError.signedOut(let why) { signOut(because: why)
        } catch {
            if Task.isCancelled { return }
            let known = error is AppdbError || error is NotAnApp
            set(u.id, .failed(known ? error.localizedDescription : (error as? URLError) != nil ? "The connection dropped. Keep App Shelf open and try again." : error.localizedDescription))
        }
    }

    private func push(_ file: URL, _ u: Upload) async throws {
        set(u.id, .sending(0))
        let body = try Inbox.place("body")
        defer { Inbox.remove(body) }
        let c = client, id = u.id
        let request = try await Task.detached { try c.prepareUpload(of: file, job: id, into: body) }.value
        let (data, code) = try await upload(request, body, progress(id, fetching: false))
        try c.accept(data, code)
    }

    private func waitForCheck(_ id: String) async throws {
        var lost = 0
        for _ in 0..<600 {
            try await Task.sleep(nanoseconds: 1_500_000_000)
            do {
                guard let c = try await client.checks().first(where: { $0.id == id }) else { continue }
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
    /// Releases you haven't fetched yet, App Shelf's own first.
    var news: [Source] { [selfUpdate].compactMap { $0 } + extras.sources.filter { $0.hasNew && $0.taken != nil } }

    private func took(_ repo: String, _ r: Release) { if let i = extras.sources.firstIndex(where: { $0.repo == repo }) { extras.sources[i].taken = r.tag } }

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
            Alerts.say("New build of \(s.repo.split(separator: "/").last ?? "")", "\(s.latest?.tag ?? "") is out on GitHub. Open App Shelf to install it.", id: s.id)
            if let i = extras.sources.firstIndex(where: { $0.repo == s.repo }) { extras.sources[i].told = s.latest?.tag }
        }
    }
}
