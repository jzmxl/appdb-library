import ShelfKit
import SwiftUI

struct Running: Equatable {
    var build: Build
    var stage: InstallStage
    var started: StartedInstall?
}

@MainActor final class ShelfModel: ObservableObject {
    // Library
    @Published var signedIn = false
    @Published var apps: [ShelfApp] = []
    @Published var loaded = false
    @Published var loading = false
    /// Why the last refresh didn't work.
    @Published var problem: String?
    @Published var signInNote: String?
    /// Something to tell you in a pop-up.
    @Published var note: String?
    // Account
    @Published var phone: LinkedPhone?
    @Published var usage: Usage?
    @Published var active: [ActiveApp] = []
    // Installing
    @Published var running: Running?
    @Published var queue: [Build] = []
    // Adding
    @Published var review: [Candidate] = []
    @Published var uploads: [Upload] = []
    @Published var reading = false
    /// .ipa files sitting in App Shelf's own folder.
    @Published var inFolder: [URL] = []
    // Yours
    @Published var extras = Extras() { didSet { if live, extras != oldValue { UserDefaults.standard.set(try? JSONEncoder().encode(extras), forKey: "extras") } } }
    /// App Shelf's own releases.
    @Published var me = Source(repo: "jzmxl/appdb-library")
    @Published var checkingSources = false
    @Published var sourceProblems: [String: String] = [:]

    var client: AppdbClient
    var history: [PastInstall] = [], builds: [Build] = []
    var sending: Task<Void, Never>?
    var sourcesCheckedAt = Date.distantPast
    let live: Bool
    let upload: @Sendable (URLRequest, URL, @escaping @Sendable (Double) -> Void) async throws -> (Data, Int)
    private let transport: AppdbClient.Transport
    private var loadedAt = Date.distantPast
    private var own: [String: InstallRecord] = [:], ignoring: Set<String> = []
    private var job: Task<Void, Never>?

    init(live: Bool = true, transport: @escaping AppdbClient.Transport = { try await Line.shared.send($0) },
         upload: @escaping @Sendable (URLRequest, URL, @escaping @Sendable (Double) -> Void) async throws -> (Data, Int) = { try await Line.shared.upload($0, $1, $2) }) {
        self.live = live; self.transport = transport; self.upload = upload
        client = AppdbClient(token: live ? Keychain.read() : nil, transport: transport)
        signedIn = client.token != nil
        Inbox.empty()
        Folder.prepare()
        if live {
            let d = UserDefaults.standard
            func saved<T: Decodable>(_ key: String) -> T? { d.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
            own = saved("own") ?? [:]
            extras = saved("extras") ?? Extras()
            ignoring = Set(d.stringArray(forKey: "ignoring") ?? [])
        }
    }

    // MARK: Login

    func signIn(_ raw: String) async {
        signInNote = nil
        do {
            let token = try await AppdbClient.signIn(code: tidyCode(raw), transport: transport)
            if live { Keychain.write(token) }
            client.token = token
            signedIn = true
            await refresh()
        } catch { signInNote = error.localizedDescription }
    }

    /// Pins, notes and GitHub repos are yours, so they stay for next time.
    func signOut(because note: String? = nil) {
        job?.cancel(); job = nil; sending?.cancel(); sending = nil
        if live { Keychain.write(nil) }
        client.token = nil
        signedIn = false; signInNote = note; loaded = false; problem = nil; phone = nil; usage = nil; active = []; running = nil; queue = []; uploads = []; review = []
        apps = []; builds = []; history = []; own = [:]; ignoring = []; loadedAt = .distantPast
        save()
    }

    // MARK: Library

    func refresh() async {
        guard signedIn, !loading else { return }
        loading = true
        defer { loading = false }
        let asking = client
        do {
            async let past = try? asking.history()
            let found = try await asking.library()
            let seen = await past
            guard asking.token == client.token else { return }
            builds = found
            if let seen { history = seen }
            loadedAt = .now; loaded = true; problem = nil
            arrange()
        } catch is CancellationError {
        } catch AppdbError.signedOut(let why) {
            if asking.token == client.token { signOut(because: why) }
        } catch { problem = error.localizedDescription }
    }

    /// Waits for a refresh that is already running, then does its own, so the answer is never an old one.
    func refreshAnew() async {
        while loading, !Task.isCancelled { try? await Task.sleep(nanoseconds: 200_000_000) }
        await refresh()
    }

    func loadAccount() async {
        guard live else { return }
        async let p = try? client.phone(); async let u = try? client.usage(); async let a = try? client.active()
        if let p = await p { phone = p; Alerts.remind(plusUntil: p.plusUntil) }
        if let u = await u { usage = u }
        if let a = await a { active = a }
    }

    func arrange() { apps = Shelf.arrange(builds, history: history, own: own, ignoring: ignoring) }

    private func save() {
        guard live else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(own), forKey: "own")
        UserDefaults.standard.set(Array(ignoring), forKey: "ignoring")
    }

    private func record(_ build: Build, removed: Bool = false) {
        own[Self.key(build)] = InstallRecord(buildID: build.id, version: build.version, date: .now, removed: removed)
        save(); arrange()
    }
    static func key(_ b: Build) -> String { b.bundleID.isEmpty ? "id-\(b.id)" : b.bundleID }

    /// You deleted it from the phone. appdb is told too, which frees its slot on a free account.
    func markRemoved(_ app: ShelfApp) {
        record(app.newest, removed: true)
        guard live else { return }
        Task {
            let there = (try? await client.active()) ?? []
            try? await client.markDeleted(there.filter { $0.bundleID == app.id })
        }
    }

    func free(_ app: ActiveApp) async {
        do { try await client.markDeleted([app]); active.removeAll { $0.id == app.id } } catch { note = error.localizedDescription }
        if let mine = apps.first(where: { $0.id == app.bundleID }) { record(mine.newest, removed: true) }
    }

    func delete(_ gone: [Build]) async {
        var failed: String?
        for b in gone where !isBusy(b) {
            do { if live { try await client.delete(b) }; builds.removeAll { $0.id == b.id } } catch { failed = "Couldn't delete \(b.name). \(error.localizedDescription)" }
        }
        arrange()
        if let failed { note = failed }
        if live { await refresh(); usage = (try? await client.usage()) ?? usage }
    }

    func clearStuck() async {
        do { try await client.clearQueue(); note = "Done. Anything stuck at appdb has been cleared." } catch { note = error.localizedDescription }
    }

    // MARK: Yours

    func pin(_ id: String) { if extras.pinned.remove(id) == nil { extras.pinned.insert(id) } }
    func hide(_ id: String) { if extras.hidden.remove(id) == nil { extras.hidden.insert(id) } }

    // MARK: Installing, one at a time

    func isBusy(_ build: Build) -> Bool { (running?.build.id == build.id && running?.stage.isOver == false) || queue.contains { $0.id == build.id } }

    func install(_ build: Build) {
        guard !isBusy(build) else { return }
        queue.append(build)
        if running == nil || running?.stage.isOver == true { next() }
    }

    func unqueue(_ build: Build) { queue.removeAll { $0.id == build.id } }

    private func next() {
        job?.cancel()
        guard !queue.isEmpty else { running = nil; return }
        let wanted = queue.removeFirst()
        running = Running(build: wanted, stage: .asking)
        job = Task { [weak self] in await self?.run(wanted) }
    }

    private func run(_ wanted: Build) async {
        // Install tickets go stale, so ask for new ones if the library has been open a while.
        if Date.now.timeIntervalSince(loadedAt) > 240 { await refresh() }
        guard signedIn, !Task.isCancelled else { return }
        let build = builds.first { $0.id == wanted.id } ?? wanted
        try? await Installer(client: client).run(build, options: extras.options[Self.key(build)] ?? InstallOptions()) { [weak self] stage in await self?.reached(stage, build) }
    }

    private func reached(_ stage: InstallStage, _ build: Build) {
        guard !Task.isCancelled, running?.build.id == build.id else { return }
        if case .signing(let started) = stage { running?.started = started }
        running?.build = build
        running?.stage = stage
        switch stage {
        case .ready: showPrompt()
        case .pushed, .done:
            record(build)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            job = Task { try? await Task.sleep(nanoseconds: 3_000_000_000); if !Task.isCancelled { next() } }
        case .failed:
            leaveOut()
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        default: break
        }
    }

    func showPrompt() {
        guard live, case .ready(let prompt) = running?.stage else { return }
        UIApplication.shared.open(prompt)
    }

    /// iOS doesn't always report back, so you can say it worked.
    func itInstalled() { if let b = running?.build { record(b) }; next() }

    /// Stops the current install, or clears a finished one, and moves on.
    func dismiss() {
        if running?.stage.isOver == false {
            leaveOut()
            if case .signing = running?.stage, let uuid = running?.started?.uuid { let c = client; Task { try? await c.cancel(uuid) } }
        }
        next()
    }

    func tryAgain() {
        guard let b = running?.build else { return }
        queue.insert(b, at: 0); loadedAt = .distantPast
        next()
    }

    /// appdb's history lists an install as soon as it is asked for. This one didn't happen.
    private func leaveOut() {
        guard let line = running?.started?.history else { return }
        ignoring.insert(line); save(); arrange()
    }

    // MARK: Pictures

    func pose(builds: [Build], history: [PastInstall], running: Running? = nil, queue: [Build] = [], problem: String? = nil, phone: LinkedPhone? = nil) {
        signedIn = true; loaded = problem == nil; loadedAt = .now
        self.builds = builds.enumerated().map { i, b in var b = b; b.place = i; return b }; self.history = history; self.running = running; self.queue = queue; self.problem = problem; self.phone = phone
        arrange()
    }
}
