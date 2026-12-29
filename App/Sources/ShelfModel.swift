import ShelfKit
import SwiftUI

struct Running: Equatable {
    var build: Build
    var stage: InstallStage
    var started: StartedInstall?
    var track = Track([.sign, .install], bytes: 0)
}

/// Asks iOS for a little time to finish after you leave the app, and hands it back before iOS loses patience.
@MainActor final class Grace {
    private var id = UIBackgroundTaskIdentifier.invalid
    init() { id = UIApplication.shared.beginBackgroundTask { [weak self] in self?.end() } }
    func end() { if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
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
    @Published var running: Running? { didSet { island() } }
    @Published var queue: [Build] = [] { didSet { island() } }
    var islandDue = false
    @Published var paused = false
    /// Every install timed on this phone. Used for statistics and time estimates.
    @Published var log: [LogEntry] = [] { didSet { guess = Guess(log); if live, log != oldValue { Self.saveLog(log) } } }
    private(set) var guess = Guess()
    @Published var longHistory: [PastInstall]?
    /// Timings of an upload, handed on to the install that follows it.
    var carried: [Int: Track] = [:]
    private var prompted = false
    // Adding
    @Published var review: [Candidate] = []
    @Published var uploads: [Upload] = [] { didSet { island() } }
    @Published var reading = false
    /// .ipa files sitting in App Installer's own folder.
    @Published var inFolder: [URL] = []
    // Yours
    @Published var extras = Extras() { didSet { if live, extras != oldValue { Self.keep(extras, in: Self.extrasFile) } } }
    /// App Installer's own releases.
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
    /// For files that need no login. Swapped for a pretend one in practice runs.
    var download: @Sendable (URL, URL, @escaping @Sendable (Double) -> Void) async throws -> Void = { try await Line.shared.download($0, to: $1, $2) }
    private var loadedAt = Date.distantPast
    private var own: [String: InstallRecord] = [:]
    private(set) var ignoring: Set<String> = []
    private var job: Task<Void, Never>?

    init(live: Bool = true, transport: @escaping AppdbClient.Transport = { try await Line.shared.send($0) },
         upload: @escaping @Sendable (URLRequest, URL, @escaping @Sendable (Double) -> Void) async throws -> (Data, Int) = { try await Line.shared.upload($0, $1, $2) }) {
        self.live = live; self.transport = transport; self.upload = upload
        client = AppdbClient(token: live ? Keychain.read() : nil, transport: transport)
        signedIn = client.token != nil
        Inbox.empty()
        Folder.prepare()
        Island.clear()
        if live {
            let d = UserDefaults.standard
            func saved<T: Decodable>(_ key: String) -> T? { d.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
            own = saved("own") ?? [:]
            // Icons made this too big for the settings store it used to live in.
            extras = (try? JSONDecoder().decode(Extras.self, from: Data(contentsOf: Self.extrasFile))) ?? saved("extras") ?? Extras()
            ignoring = Set(d.stringArray(forKey: "ignoring") ?? [])
            log = (try? JSONDecoder().decode([LogEntry].self, from: Data(contentsOf: Self.logFile))) ?? []
            guess = Guess(log)
        }
    }

    // MARK: Statistics

    private static let logFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("installs.json")
    private static let extrasFile = logFile.deletingLastPathComponent().appendingPathComponent("extras.json")
    private static func keep<T: Encodable>(_ what: T, in file: URL) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(what).write(to: file, options: .atomic)
    }
    private static func saveLog(_ log: [LogEntry]) { keep(Array(log.suffix(2000)), in: logFile) }
    var deeds: [LogEntry] { Stats.deeds(history: longHistory ?? history, log: log, ignoring: ignoring) }
    func loadLongHistory() async { if live, let all = try? await client.longHistory() { longHistory = all } }

    private func note(_ r: Running, error: String? = nil) {
        log.append(LogEntry(history: r.started?.history, name: r.build.name, bundleID: r.build.bundleID, version: r.build.version, bytes: r.build.bytes, took: r.track.took, error: error))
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
        signedIn = false; signInNote = note; loaded = false; problem = nil; phone = nil; usage = nil; active = []; running = nil; queue = []; uploads = []; review = []; carried = [:]; longHistory = nil; paused = false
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

    /// Deletes uploads past the number you chose to keep. Off unless you turn it on.
    func tidy(_ id: String) {
        guard let app = apps.first(where: { $0.id == id }) else { return }
        let extra = Shelf.surplus(app, keep: extras.keep)
        if !extra.isEmpty { Task { await delete(extra) } }
    }

    // MARK: Yours

    func put(_ id: String, in set: AppSet) { if let i = extras.collections.firstIndex(where: { $0.id == set.id }), extras.collections[i].apps.remove(id) == nil { extras.collections[i].apps.insert(id) } }
    func makeCollection(_ name: String, with id: String? = nil) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        if let i = extras.collections.firstIndex(where: { $0.name.lowercased() == n.lowercased() }) { if let id { extras.collections[i].apps.insert(id) } }
        else { extras.collections.append(AppSet(name: n, apps: id.map { [$0] } ?? [])) }
    }
    func pin(_ id: String) { if extras.pinned.remove(id) == nil { extras.pinned.insert(id) } }
    func hide(_ id: String) { if extras.hidden.remove(id) == nil { extras.hidden.insert(id) } }

    // MARK: Installing, one at a time

    func isBusy(_ build: Build) -> Bool { uploads.contains { !$0.isOver && $0.origin.library?.id == build.id } || (running?.build.id == build.id && running?.stage.isOver == false) || queue.contains { $0.id == build.id } }

    /// An app you gave its own icon is changed first, unless this upload already has it.
    func install(_ build: Build) {
        guard !isBusy(build) else { return }
        guard extras.needsDressing(build) else { return installAsItIs(build) }
        uploads.removeAll { $0.origin.library?.id == build.id }
        uploads.append(Upload(name: build.name, info: IpaInfo(name: build.name, bundleID: build.bundleID, version: build.version, bytes: build.bytes, icon: extras.icons[build.bundleID]), origin: .library(build), installAfter: true))
        startSending()
    }

    func installAsItIs(_ build: Build) {
        guard !isBusy(build) else { return }
        queue.append(build)
        if !paused, running == nil || running?.stage.isOver == true { next() }
    }

    var updatable: [ShelfApp] { apps.filter { $0.hasUpdate && $0.newest.ticket != nil && !extras.hidden.contains($0.id) && !isBusy($0.newest) } }

    /// The app being installed finishes. Nothing new starts until you resume.
    func setPaused(_ on: Bool) {
        paused = on
        guard !on else { return }
        startSending()
        if running == nil || running?.stage.isOver == true { next() }
    }

    var waitingSeconds: Double {
        queue.reduce(0) { $0 + guess.seconds(.sign, $1.bytes) + guess.seconds(.install, $1.bytes) }
            + waitingUploads.reduce(0) { t, u in u.track.kinds.reduce(t) { $0 + guess.seconds($1, u.track.bytes) } }
    }

    func stayAwake() { UIApplication.shared.isIdleTimerDisabled = sending != nil || running?.stage.isOver == false }

    private func next() {
        job?.cancel()
        defer { stayAwake() }
        guard !queue.isEmpty, !paused else { running = nil; return }
        let wanted = queue.removeFirst()
        var track = carried.removeValue(forKey: wanted.id) ?? Track([.sign, .install], bytes: wanted.bytes)
        track.begin(.sign)
        prompted = false
        running = Running(build: wanted, stage: .asking, track: track)
        job = Task { [weak self] in
            let grace = Grace()
            await self?.run(wanted)
            grace.end()
        }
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
        case .ready:
            running?.track.begin(.install)
            if UIApplication.shared.applicationState == .background { tell("\(build.name) is ready", "Open App Installer to install it.") } else { showPrompt() }
        case .pushed, .done:
            running?.track.finish()
            if let r = running { note(r) }
            record(build)
            tidy(Self.key(build))
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            job = Task { try? await Task.sleep(nanoseconds: 3_000_000_000); if !Task.isCancelled { next() } }
        case .failed(let why):
            if let r = running { note(r, error: why) }
            leaveOut()
            tell("\(build.name) didn't install", why)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        default: break
        }
        stayAwake()
    }

    private func tell(_ title: String, _ words: String) { if live, Alerts.on, UIApplication.shared.applicationState == .background { Alerts.say(title, words, id: "install") } }

    /// iOS can only ask you to install while the app is open.
    func cameBack() { island(); if !prompted { showPrompt() } }

    func showPrompt() {
        guard live, case .ready(let prompt) = running?.stage else { return }
        prompted = true
        UIApplication.shared.open(prompt)
    }

    /// iOS doesn't always report back, so you can say it worked.
    func itInstalled() {
        running?.track.finish()
        if let r = running { note(r); record(r.build); tidy(Self.key(r.build)) }
        next()
    }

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
        if let line = running?.started?.history { forget(line) }
    }
    func forget(_ line: String) {
        ignoring.insert(line); save(); arrange()
    }

    // MARK: Pictures

    func pose(builds: [Build], history: [PastInstall], running: Running? = nil, queue: [Build] = [], problem: String? = nil, phone: LinkedPhone? = nil) {
        signedIn = true; loaded = problem == nil; loadedAt = .now
        self.builds = builds.enumerated().map { i, b in var b = b; b.place = i; return b }; self.history = history; self.running = running; self.queue = queue; self.problem = problem; self.phone = phone
        arrange()
    }
}
