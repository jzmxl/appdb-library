import ShelfKit
import SwiftUI

/// Talks to appdb without saving anything to disk, and never follows a redirect, so the login only ever goes to appdb.
final class Line: NSObject, URLSessionTaskDelegate {
    static let shared = Line()
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpCookieStorage = nil
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()
    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, reply) = try await session.data(for: request)
        return (data, (reply as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

struct Running: Equatable {
    var build: Build
    var stage: InstallStage
    var history: String?
}

@MainActor final class ShelfModel: ObservableObject {
    @Published private(set) var signedIn = false
    @Published private(set) var apps: [ShelfApp] = []
    @Published private(set) var loaded = false
    @Published private(set) var loading = false
    /// Why the last refresh didn't work.
    @Published private(set) var problem: String?
    @Published var signInNote: String?
    @Published private(set) var phone: LinkedPhone?
    @Published private(set) var running: Running?
    @Published private(set) var queue: [Build] = []

    private var client: AppdbClient
    private let transport: AppdbClient.Transport
    private let live: Bool
    private var builds: [Build] = [], history: [PastInstall] = [], loadedAt = Date.distantPast
    private var own: [String: InstallRecord] = [:], ignoring: Set<String> = []
    private var job: Task<Void, Never>?

    init(live: Bool = true, transport: @escaping AppdbClient.Transport = { try await Line.shared.send($0) }) {
        self.live = live; self.transport = transport
        client = AppdbClient(token: live ? Keychain.read() : nil, transport: transport)
        signedIn = client.token != nil
        if live {
            let d = UserDefaults.standard
            own = d.data(forKey: "own").flatMap { try? JSONDecoder().decode([String: InstallRecord].self, from: $0) } ?? [:]
            ignoring = Set(d.stringArray(forKey: "ignoring") ?? [])
        }
    }

    // MARK: Login

    func signIn(_ raw: String) async {
        signInNote = nil
        do {
            let token = try await AppdbClient.signIn(code: tidyCode(raw), transport: transport)
            Keychain.write(token)
            client.token = token
            signedIn = true
            await refresh()
        } catch { signInNote = error.localizedDescription }
    }

    func signOut(because note: String? = nil) {
        job?.cancel(); job = nil
        Keychain.write(nil)
        client.token = nil
        signedIn = false; signInNote = note; loaded = false; problem = nil; phone = nil; running = nil; queue = []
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

    func loadPhone() async {
        if let p = try? await client.phone() { phone = p }
    }

    private func arrange() { apps = Shelf.arrange(builds, history: history, own: own, ignoring: ignoring) }

    private func save() {
        guard live else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(own), forKey: "own")
        UserDefaults.standard.set(Array(ignoring), forKey: "ignoring")
    }

    private func record(_ build: Build, removed: Bool = false) {
        own[build.bundleID.isEmpty ? "id-\(build.id)" : build.bundleID] = InstallRecord(buildID: build.id, version: build.version, date: .now, removed: removed)
        save(); arrange()
    }

    func markRemoved(_ app: ShelfApp) { record(app.newest, removed: true) }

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
        try? await Installer(client: client).run(build) { [weak self] stage in await self?.reached(stage, build) }
    }

    private func reached(_ stage: InstallStage, _ build: Build) {
        guard !Task.isCancelled, running?.build.id == build.id else { return }
        if case .signing(let line) = stage { running?.history = line }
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
        if running?.stage.isOver == false { leaveOut() }
        next()
    }

    func tryAgain() {
        guard let b = running?.build else { return }
        queue.insert(b, at: 0); loadedAt = .distantPast
        next()
    }

    /// appdb's history lists an install as soon as it is asked for. This one didn't happen.
    private func leaveOut() {
        guard let line = running?.history else { return }
        ignoring.insert(line); save(); arrange()
    }

    // MARK: Pictures

    func pose(builds: [Build], history: [PastInstall], running: Running? = nil, queue: [Build] = [], problem: String? = nil, phone: LinkedPhone? = nil) {
        signedIn = true; loaded = problem == nil; loadedAt = .now
        self.builds = builds; self.history = history; self.running = running; self.queue = queue; self.problem = problem; self.phone = phone
        arrange()
    }
    var isPosed: Bool { !live }
}
