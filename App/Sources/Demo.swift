import ShelfKit
import SwiftUI

/// Made-up apps for the test pictures. Only used when launched with "-demo". Nothing is sent anywhere.
@MainActor enum Demo {
    /// Signs in and installs for real, against a pretend appdb inside the app.
    static func practice(file: Bool = false, dress: Bool = false, slow: Bool = false) -> ShelfModel {
        let asked = Counter(), sent = Counter(), looked = Counter()
        let m = ShelfModel(live: false, transport: { r in
            let data: String
            switch r.url!.lastPathComponent {
            case "link": data = #"{"link_token":"practice","profile_service":null}"#
            case "get_ipas": data = (await sent.n > 0 ? #"[{"id":77,"name":"Sample Notes","bundle_id":"sample.notes","bundle_version":"2.5","size":2308,"updated_at":1798500000,"min_ios_version":"16.4","installation_ticket":"t"},"# : "[") + #"{"id":"9","name":"Games","bundle_id":"uk.co.jzmxl.games","bundle_version":"1.0","size":"31000000","updated_at":1798400000,"min_ios_version":"16.0","installation_ticket":"t"},{"id":5,"name":"NAS Downloads","bundle_id":"uk.co.jzmxl.nas","bundle_version":"2.1","size":9800000,"updated_at":"1798200000","min_ios_version":"16.0","installation_ticket":"t"}"# + (dress ? #",{"id":6,"name":"Sample Notes","bundle_id":"sample.notes","bundle_version":"2.5","size":2308,"min_ios_version":"16.4","installation_ticket":"t"}]"# : "]")
            case "get_ipa_analyze_jobs":
                let n = await looked.next()
                data = "[{\"id\":\"\(await sent.word)\",\"status\":\"\(n < 4 ? "Checking the signature" : "Ready")\",\"is_finished\":\(n < 4 ? 0 : 1)}]"
            case "install": data = #"{"command_uuid":"U","installation_type":"itms-services","installation_history_uuid":"H"}"#
            case "get_status":
                let n = await asked.next()
                data = n < (slow ? 25 : 3) ? #"[{"uuid":"U","status":"pending","params":"{}"}]"# : #"[{"uuid":"U","status":"ok","params":"{\"manifest_uri\":\"https:\/\/example.com\/m\",\"is_installation_finished\":\#(n > (slow ? 40 : 7))}"}]"#
            default: data = "[]"
            }
            return (Data(#"{"success":true,"errors":[],"total":null,"data":\#(data)}"#.utf8), 200)
        }, upload: { _, body, report in
            // The job's name is read back out of the real upload file, so this checks what appdb would get.
            let text = String(decoding: try Data(contentsOf: body), as: UTF8.self)
            guard let at = text.range(of: "name=\"job_id\"\r\n\r\n") else { throw URLError(.cannotParseResponse) }
            // The changed icon has to be inside what is sent.
            if dress, text.range(of: "ShelfIcon60x60@3x.png") == nil { throw URLError(.cannotDecodeContentData) }
            for i in 1...10 { try await Task.sleep(nanoseconds: 350_000_000); report(Double(i) / 10) }
            await sent.keep(String(text[at.upperBound...].prefix(40)))
            return (Data(#"{"success":true,"errors":[],"data":""}"#.utf8), 200)
        })
        if dress {
            m.download = { from, to, report in
                try await Task.sleep(nanoseconds: 1_000_000_000)
                if from.path == "/m" { try Data(#"<plist version="1.0"><dict><key>items</key><array><dict><key>assets</key><array><dict><key>kind</key><string>software-package</string><key>url</key><string>https://example.com/a.ipa</string></dict></array></dict></array></dict></plist>"#.utf8).write(to: to); return }
                report(0.5)
                try Data(base64Encoded: tiny)!.write(to: to)
            }
            Task { await m.signIn("AbCd1234") }
            return m
        }
        if file {
            Task {
                await m.signIn("AbCd1234")
                await m.pick([sample()])
                try? await Task.sleep(nanoseconds: 9_000_000_000)
                m.addReviewed(install: true)
            }
            return m
        }
        Task { await m.signIn("AbCd1234"); m.apps.sorted { $0.id < $1.id }.forEach { m.install($0.newest) } }
        return m
    }
    private actor Counter { var n = 0, word = ""; func next() -> Int { n += 1; return n }; func keep(_ w: String) { word = w; n += 1 } }

    /// A tiny made-up .ipa.
    static func sample() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("Sample Notes.ipa")
        try? Data(base64Encoded: tiny)?.write(to: u)
        return u
    }
    private static let wrapped = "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"
    nonisolated private static let tiny = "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"

    static func model(_ picture: String) -> ShelfModel {
        let m = ShelfModel(live: false) { _ in throw URLError(.notConnectedToInternet) }
        if picture == "signin" { return m }
        if picture == "flow" { return practice() }
        if picture == "fileflow" { return practice(file: true) }
        if picture == "dress" { return practice(dress: true) }
        if picture == "island" { return practice(slow: true) }
        if picture == "wrongcode" { m.signInNote = "Invalid link code"; return m }
        func b(_ id: Int, _ name: String, _ bundle: String, _ v: String, _ mb: Double, _ daysAgo: Double, _ ios: String = "16.0", refusal: String? = nil) -> Build {
            Build(id: id, name: name, bundleID: bundle, version: v, bytes: Int64(mb * 1e6), added: .now - daysAgo * 86400, minimumIOS: ios, ticket: refusal == nil ? "t" : nil, refusal: refusal)
        }
        let games = b(9, "Games", "uk.co.jzmxl.games", "1.0", 31, 0.02), nas = b(5, "NAS Downloads", "uk.co.jzmxl.nas", "2.1", 9.8, 3)
        let builds = [games, b(8, "Cookalong", "uk.co.jzmxl.cookalong", "1.2", 18.4, 0.05, "26.0"), b(3, "Cookalong", "uk.co.jzmxl.cookalong", "1.1", 18.1, 1, "26.0"), nas,
                      b(4, "Player", "sample.player", "0.9", 44, 11, refusal: "This app needs an active appdb PLUS subscription to install."), b(2, "Lot Tickets", "sample.tickets", "1.4", 12, 20), b(1, "Home", "sample.home", "3.0", 6.2, 40)]
        func past(_ id: Int, _ n: String, _ v: String, _ daysAgo: Double) -> PastInstall { PastInstall(uuid: "\(id)", buildID: id, name: n, version: v, date: .now - daysAgo * 86400) }
        let history = [past(3, "Cookalong", "1.1", 0.9), past(5, "NAS Downloads", "2.1", 2), past(1, "Home", "3.0", 39), PastInstall(uuid: "f", buildID: 4, name: "Player", version: "0.9", date: .now - 5 * 86400, error: "This app needs an active appdb PLUS subscription to install.")]
        let phone = LinkedPhone(model: "iPhone", email: "you@example.com", method: "Your own certificate", plusUntil: .now + 211 * 86400)
        var running: Running?, queue: [Build] = []
        switch picture {
        case "signing": running = Running(build: games, stage: .signing(StartedInstall(uuid: "U", isPushed: false))); queue = [nas]
        case "ready": running = Running(build: games, stage: .ready(prompt: URL(string: "itms-services://")!))
        case "failed": running = Running(build: games, stage: .failed("Your signing certificate has been revoked. Add a new one on appdb to carry on."))
        default: break
        }
        func trip(_ kinds: [StepKind], _ mb: Double, _ took: [(StepKind, Double)], _ now: StepKind?, _ since: Double, _ part: Double? = nil) -> Track {
            var at = Date.now - took.reduce(since) { $0 + $1.1 }, t = Track(kinds, bytes: Int64(mb * 1e6), now: at)
            for (k, s) in took { t.begin(k, now: at); at += s }
            if let now { t.begin(now, now: at) } else { t.finish(now: at) }
            if let part { t.report(part) }
            return t
        }
        let whole: [StepKind] = [.upload, .check, .sign, .install]
        m.log = (0..<40).map { i in
            let names = ["Cookalong", "Cameras", "Cookalong", "Games", "NAS Downloads", "Cookalong", "Cameras"], bad = i % 13 == 7
            return LogEntry(name: names[i % 7], bundleID: "", version: "1", bytes: Int64(6 + i % 5 * 7) * 1_000_000, date: .now - Double(i * i) * 86400 * 0.045, took: [.upload: 9, .check: 6, .sign: Double(33 + i % 9), .install: 14], error: bad ? "Your signing certificate has been revoked." : nil)
        }
        running?.track = trip(whole, 31, [(.upload, 16), (.check, 6)], .sign, picture == "failed" ? 4 : 21)
        if ["shelf", "news", "queue"].contains(picture) { m.extras.collections = [AppSet(name: "Mine", apps: ["uk.co.jzmxl.games"]), AppSet(name: "PS5")] }
        if picture == "queue" { queue = [games, nas, builds[5]] }
        if picture == "nodates" {
            m.pose(builds: builds.map { b in var b = b; b.added = nil; return b }, history: history)
            return m
        }
        if picture == "files" { try? FileManager.default.copyItem(at: sample(), to: Folder.url.appendingPathComponent("Sample Notes.ipa")) }
        if picture == "empty" { m.pose(builds: [], history: []); return m }
        m.pose(builds: picture == "offline" ? [] : builds, history: history, running: running, queue: queue, problem: picture == "offline" ? AppdbError.offline.localizedDescription : nil, phone: phone)
        m.usage = Usage(used: 139_500_000, limit: 2_000_000_000)
        m.active = [ActiveApp(id: "1", name: "Cookalong", bundleID: "uk.co.jzmxl.cookalong"), ActiveApp(id: "2", name: "Home", bundleID: "sample.home")]
        func release(_ tag: String, _ mb: Double, _ daysAgo: Double) -> Release { Release(tag: tag, file: "a.ipa", url: URL(string: "https://github.com/a/b")!, bytes: Int64(mb * 1e6), date: .now - daysAgo * 86400, notes: "- Faster lists\n- Fixed a crash") }
        if ["sources", "news", "accent"].contains(picture) {
            m.me.latest = release("v2.0-0", 0.6, 0.1)
            m.extras.sources = [Source(repo: "jzmxl/nas-downloads", latest: release("v2.2-31", 9.9, 0.2), taken: "v2.1-30"), Source(repo: "jzmxl/cooking", latest: release("v1.2-9", 18.4, 1), taken: "v1.2-9")]
        }
        if ["news", "accent", "storage", "list"].contains(picture) { m.extras.pinned = ["sample.home"] }
        if picture == "details" { var o = InstallOptions(); o.copyID = "abcde"; m.extras.options["uk.co.jzmxl.cookalong"] = o; m.extras.notes["uk.co.jzmxl.cookalong"] = "Test the timers in this one"; m.extras.options["uk.co.jzmxl.cookalong"]?.name = "Recipes"; m.extras.icons["uk.co.jzmxl.cookalong"] = IconArt.symbol("fork.knife", on: Look.tiles[2]) }
        if picture == "review" { m.review = Inbox.open(copied()) + [ Candidate(file: URL(fileURLWithPath: "/Holiday photos.zip"), problem: NotAnApp().localizedDescription)] }
        if picture == "uploads" {
            let info = try? IpaFile.read(sample())
            var going = Upload(name: "Sample Notes", info: info, origin: .link(URL(string: "https://a.b")!), phase: .sending(0.63), installAfter: true)
            var broken = Upload(name: "Old Game", origin: .link(URL(string: "https://a.b")!), phase: .failed("Error: this .ipa is damaged"), installAfter: true)
            going.track = trip(whole, 18.4, [], .upload, 6, 0.63); broken.track = trip([.check, .sign, .install], 0, [], .check, 3)
            m.uploads = [going, broken, Upload(name: "Cameras", origin: .link(URL(string: "https://a.b")!), installAfter: true)]
        }
        return m
    }
    private static func copied() -> URL {
        // A zip with two files in it: a good .ipa and one that only looks like one.
        let to = (try? Inbox.place("Apps.zip")) ?? sample()
        try? Data(base64Encoded: wrapped)?.write(to: to)
        return to
    }
}
