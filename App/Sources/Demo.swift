import ShelfKit
import SwiftUI

/// Made-up apps for the test pictures. Only used when launched with "-demo". Nothing is sent anywhere.
@MainActor enum Demo {
    /// Signs in and installs for real, against a pretend appdb inside the app.
    static func practice() -> ShelfModel {
        let asked = Counter()
        let m = ShelfModel(live: false) { r in
            let data: String
            switch r.url!.lastPathComponent {
            case "link": data = #"{"link_token":"practice","profile_service":null}"#
            case "get_ipas": data = #"[{"id":"9","name":"Games","bundle_id":"uk.co.jzmxl.games","bundle_version":"1.0","size":"31000000","updated_at":1798400000,"min_ios_version":"16.0","installation_ticket":"t"},{"id":5,"name":"NAS Downloads","bundle_id":"uk.co.jzmxl.nas","bundle_version":"2.1","size":9800000,"updated_at":"1798200000","min_ios_version":"16.0","installation_ticket":"t"}]"#
            case "install": data = #"{"command_uuid":"U","installation_type":"itms-services","installation_history_uuid":"H"}"#
            case "get_status":
                let n = await asked.next()
                data = n < 3 ? #"[{"uuid":"U","status":"pending","params":"{}"}]"# : #"[{"uuid":"U","status":"ok","params":"{\"manifest_uri\":\"https:\/\/example.com\/m\",\"is_installation_finished\":\#(n > 7)}"}]"#
            default: data = "[]"
            }
            return (Data(#"{"success":true,"errors":[],"total":null,"data":\#(data)}"#.utf8), 200)
        }
        Task { await m.signIn("AbCd1234"); m.apps.sorted { $0.id < $1.id }.forEach { m.install($0.newest) } }
        return m
    }
    private actor Counter { var n = 0; func next() -> Int { n += 1; return n } }

    static func model(_ picture: String) -> ShelfModel {
        let m = ShelfModel(live: false) { _ in throw URLError(.notConnectedToInternet) }
        if picture == "signin" { return m }
        if picture == "flow" { return practice() }
        if picture == "wrongcode" { m.signInNote = "Invalid link code"; return m }
        func b(_ id: Int, _ name: String, _ bundle: String, _ v: String, _ mb: Double, _ daysAgo: Double, _ ios: String = "16.0", refusal: String? = nil) -> Build {
            Build(id: id, name: name, bundleID: bundle, version: v, bytes: Int64(mb * 1e6), added: .now - daysAgo * 86400, minimumIOS: ios, ticket: refusal == nil ? "t" : nil, refusal: refusal)
        }
        let games = b(9, "Games", "uk.co.jzmxl.games", "1.0", 31, 0.02), nas = b(5, "NAS Downloads", "uk.co.jzmxl.nas", "2.1", 9.8, 3)
        let builds = [games, b(8, "Cookalong", "uk.co.jzmxl.cookalong", "1.2", 18.4, 0.05, "26.0"), b(3, "Cookalong", "uk.co.jzmxl.cookalong", "1.1", 18.1, 1, "26.0"), nas,
                      b(4, "Player", "sample.player", "0.9", 44, 11, refusal: "This app needs an active appdb PLUS subscription to install."), b(2, "Lot Tickets", "sample.tickets", "1.4", 12, 20), b(1, "Home", "sample.home", "3.0", 6.2, 40)]
        func past(_ id: Int, _ n: String, _ v: String, _ daysAgo: Double) -> PastInstall { PastInstall(uuid: "\(id)", buildID: id, name: n, version: v, date: .now - daysAgo * 86400) }
        let history = [past(3, "Cookalong", "1.1", 0.9), past(5, "NAS Downloads", "2.1", 2), past(1, "Home", "3.0", 39)]
        let phone = LinkedPhone(model: "iPhone", email: "you@example.com", method: "Your own certificate", notices: ["Your certificate is valid for another 211 days."])
        var running: Running?, queue: [Build] = []
        switch picture {
        case "signing": running = Running(build: games, stage: .signing(history: nil)); queue = [nas]
        case "ready": running = Running(build: games, stage: .ready(prompt: URL(string: "itms-services://")!))
        case "failed": running = Running(build: games, stage: .failed("Your signing certificate has been revoked. Add a new one on appdb to carry on."))
        default: break
        }
        if picture == "empty" { m.pose(builds: [], history: []); return m }
        m.pose(builds: picture == "offline" ? [] : builds, history: history, running: running, queue: queue, problem: picture == "offline" ? AppdbError.offline.localizedDescription : nil, phone: phone)
        return m
    }
}
