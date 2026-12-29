import Foundation

public enum InstallStage: Equatable, Sendable {
    case asking, signing(StartedInstall)
    /// iOS is showing, or can show, its own prompt.
    case ready(prompt: URL)
    case pushed
    case done
    case failed(String)

    public var isOver: Bool { switch self { case .pushed, .done, .failed: return true; default: return false } }
}

/// The steps of one install, the same ones appdb.to follows.
public struct Installer: Sendable {
    public var client: AppdbClient
    public var pause: @Sendable (Double) async throws -> Void
    /// Two seconds apart: about ten minutes to sign, then five for you to tap Install and iOS to finish.
    var signingTries = 300, finishTries = 150

    public init(client: AppdbClient, pause: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1e9)) }) {
        self.client = client; self.pause = pause
    }

    /// Reports each new stage. Ends after `.done` or `.failed`, or quietly at `.ready` if iOS never reports back.
    public func run(_ build: Build, options: InstallOptions = InstallOptions(), report: @Sendable (InstallStage) async -> Void) async throws {
        await report(.asking)
        let started: StartedInstall
        var asked = 0
        while true {
            do { started = try await client.install(build, options: options); break }
            catch AppdbError.offline where asked < 3 { asked += 1; try await pause(Double(asked) * 4) }
            catch let e as AppdbError { return await report(.failed(e.localizedDescription)) }
        }
        await report(.signing(started))

        var ready = false, lost = 0, tries = 0
        while tries < (ready ? finishTries : signingTries) {
            tries += 1
            try await pause(2)
            let commands: [Command]
            do { commands = try await client.status(since: started.uuid); lost = 0 }
            catch AppdbError.offline {
                lost += 1
                if lost >= 60 { return await report(.failed("Lost contact with appdb. Check your connection and try again.")) }
                continue
            }
            catch let e as AppdbError { return await report(.failed(e.localizedDescription)) }
            let mine = commands.filter { $0.uuid == started.uuid }
            let look = mine.isEmpty ? commands : mine

            if let bad = look.first(where: { $0.status.contains("failed") }) {
                return await report(.failed(bad.error ?? "appdb couldn't sign this app and didn't say why."))
            }
            if look.contains(where: { $0.status == "ok" && $0.finished }) { return await report(.done) }
            if started.isPushed {
                if !ready, look.contains(where: { $0.status == "ok" }) { ready = true; await report(.pushed); return }
            } else if !ready, let manifest = look.first(where: { $0.status == "ok" && $0.manifest != nil })?.manifest, let prompt = installPrompt(for: manifest) {
                ready = true; tries = 0
                await report(.ready(prompt: prompt))
            }
        }
        if !ready { await report(.failed("appdb is taking too long to sign this app. Try again later.")) }
    }
}
