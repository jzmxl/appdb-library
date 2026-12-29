import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ShelfKit

/// Plays appdb: hands out the replies lined up for each action and keeps what was sent.
actor FakeAppdb {
    var replies: [String: [String]], sent: [(String, String, URL)] = []
    init(_ replies: [String: [String]]) { self.replies = replies }
    func answer(_ r: URLRequest) throws -> (Data, Int) {
        let action = r.url!.lastPathComponent
        sent.append((action, String(decoding: r.httpBody ?? Data(), as: UTF8.self), r.url!))
        var line = replies[action] ?? []
        guard let next = line.first else { throw URLError(.badURL) }
        if line.count > 1 { line.removeFirst(); replies[action] = line }
        if next == "offline" { throw URLError(.notConnectedToInternet) }
        if next == "<html>" { return (Data("<html>502</html>".utf8), 502) }
        return (Data(next.utf8), 200)
    }
    func at(_ i: Int) -> (String, String, URL) { sent[i] }
    func calls() -> Int { sent.count }
    nonisolated var client: AppdbClient { AppdbClient(token: "tok+en/1") { try await self.answer($0) } }
}
actor Log { var stages: [InstallStage] = []; func add(_ s: InstallStage) { stages.append(s) } }

func ok(_ data: String, total: String = "null") -> String { #"{"success":true,"errors":[],"data":\#(data),"total":\#(total)}"# }
func no(_ code: String, _ words: String) -> String { #"{"success":false,"errors":[{"code":"\#(code)","translated":"\#(words)"}],"data":[],"total":null}"# }
func ipa(_ id: Int, _ bundle: String = "a.b") -> String {
    #"{"id":"\#(id)","name":"Games","bundle_id":"\#(bundle)","bundle_version":"1.0","size":"32505856","updated_at":1798400000,"min_ios_version":16,"icon_uri":"https://x.to/i.png","installation_ticket":"T\#(id)"}"#
}
let day: TimeInterval = 86400
let now = Date(timeIntervalSince1970: 1_798_400_000)

final class ShelfKitTests: XCTestCase {
    func run(_ fake: FakeAppdb, _ build: Build = Build(id: 7, name: "G", bundleID: "a", version: "1", ticket: "T")) async throws -> [InstallStage] {
        let log = Log()
        try await Installer(client: fake.client, pause: { _ in }).run(build) { await log.add($0) }
        return await log.stages
    }

    // Reading
    func testMixedTypes() async throws {
        let odd = #"{"id":9,"name":null,"bundle_id":"c.d","bundle_version":2.1,"size":null,"updated_at":"0","icon_uri":"http://x.to/i.png","installation_ticket":"","no_installation_ticket_failure_reason":{"code":"E","translated":"Buy <a href='/x'>PLUS<\/a> &amp; retry"}}"#
        let apps = try await FakeAppdb(["get_ipas": [ok("[\(ipa(7)),\(odd)]")]]).client.library()
        XCTAssertEqual(apps[0], Build(id: 7, name: "Games", bundleID: "a.b", version: "1.0", bytes: 32505856, added: now, minimumIOS: "16", icon: URL(string: "https://x.to/i.png"), ticket: "T7", place: 0))
        XCTAssertEqual(apps[1].name, "c.d"); XCTAssertEqual(apps[1].version, "2.1")
        XCTAssertNil(apps[1].added); XCTAssertNil(apps[1].icon); XCTAssertNil(apps[1].ticket)
        XCTAssertEqual(apps[1].refusal, "Buy PLUS & retry")
    }
    func testPages() async throws {
        let a = "[" + (1...25).map { ipa($0) }.joined(separator: ",") + "]", b = "[" + (26...30).map { ipa($0) }.joined(separator: ",") + "]"
        let fake = FakeAppdb(["get_ipas": [ok(a, total: "\"30\""), ok(b, total: "30")]])
        let n = try await fake.client.library().count; XCTAssertEqual(n, 30)
        let second = await fake.at(1).1; XCTAssertTrue(second.contains("start=25"))
    }
    func testRepeatedPageStops() async throws {
        let a = "[" + (1...25).map { ipa($0) }.joined(separator: ",") + "]"
        let fake = FakeAppdb(["get_ipas": [ok(a, total: "99")]])
        let n = try await fake.client.library().count; XCTAssertEqual(n, 25)
        let calls = await fake.calls(); XCTAssertEqual(calls, 2)
    }
    func testEmptyLibrary() async throws {
        let l = try await FakeAppdb(["get_ipas": [ok("[]", total: "0")]]).client.library(); XCTAssertTrue(l.isEmpty)
    }

    // Login
    func testLoginStaysOutOfTheAddress() async throws {
        let fake = FakeAppdb(["get_ipas": [ok("[]")]]); _ = try await fake.client.library()
        let (_, body, url) = await fake.at(0)
        XCTAssertEqual(url.absoluteString, "https://api.dbservices.to/v1.7/get_ipas/")
        XCTAssertTrue(body.contains("lt=tok%2Ben%2F1"))
    }
    func testSignIn() async throws {
        let fake = FakeAppdb(["link": [ok(#"{"link_token":"abc","profile_service":null}"#)]])
        let t = try await AppdbClient.signIn(code: tidyCode(" aB3d E6gH\n")) { try await fake.answer($0) }
        XCTAssertEqual(t, "abc")
        let body = await fake.at(0).1; XCTAssertTrue(body.contains("link_code=aB3dE6gH&type=control")); XCTAssertFalse(body.contains("lt="))
    }
    func testErrors() async throws {
        for (reply, want) in [(no("ERROR_BROKEN_LINK_TOKEN", "x"), AppdbError.signedOut("appdb no longer accepts this sign-in. Get a new code to carry on.")),
                              (no("ERROR_X", "Nope <b>here<\\/b>"), .refused("Nope here")), ("offline", .offline), ("<html>", .offline), ("[]", .unreadable)] {
            do { _ = try await FakeAppdb(["get_ipas": [reply]]).client.library(); XCTFail("no error for \(reply)") }
            catch { XCTAssertEqual(error as? AppdbError, want) }
        }
    }

    // Installing
    func testInstallToTheEnd() async throws {
        let fake = FakeAppdb(["install": [ok(#"{"command_uuid":"U","installation_type":"itms-services","installation_history_uuid":"H"}"#)], "get_status": [
            ok(#"[{"uuid":"U","status":"pending","params":"{}"}]"#), "offline", "<html>",
            ok(#"[{"uuid":"U","status":"ok","params":"{\"manifest_uri\":\"https:\\/\\/m.to\\/a?x=1&y=2\"}"}]"#),
            ok(#"[{"uuid":"U","status":"ok","params":{"manifest_uri":"https://m.to/a","is_installation_finished":1}}]"#)]])
        let s = try await run(fake)
        XCTAssertEqual(s, [.asking, .signing(StartedInstall(uuid: "U", isPushed: false, history: "H")), .ready(prompt: URL(string: "itms-services://?action=download-manifest&url=https%3A%2F%2Fm.to%2Fa%3Fx%3D1%26y%3D2")!), .done])
        let body = await fake.at(0).1
        XCTAssertTrue(body.contains("id=7") && body.contains("installation_ticket=T") && body.contains("type=universal"))
    }
    func testInstallRefusedAndFailed() async throws {
        var s = try await run(FakeAppdb(["install": [no("ERROR_ALL_APPLE_BUNDLE_IDS_ARE_BUSY", "All slots are in use")]]))
        XCTAssertEqual(s, [.asking, .failed("All slots are in use")])
        s = try await run(FakeAppdb(["install": [ok(#"{"command_uuid":"U","installation_type":"itms-services"}"#)], "get_status": [
            ok(#"[{"uuid":"other","status":"failed","params":"{\"error\":\"old\"}"},{"uuid":"U","status":"failed","params":"{\"error\":\"Certificate revoked\"}"}]"#)]]))
        XCTAssertEqual(s.last, .failed("Certificate revoked"))
        s = try await run(FakeAppdb([:]), Build(id: 1, name: "n", bundleID: "b", version: "1", refusal: "Needs PLUS"))
        XCTAssertEqual(s.last, .failed("Needs PLUS"))
    }
    func testPromptIgnoredEndsQuietly() async throws {
        let s = try await run(FakeAppdb(["install": [ok(#"{"command_uuid":"U"}"#)], "get_status": [ok(#"[{"uuid":"U","status":"ok","params":{"manifest_uri":"https://m.to/a"}}]"#)]]))
        XCTAssertEqual(s.count, 3); if case .ready = s[2] {} else { XCTFail() }
    }
    func testUnsafeManifestIsNotOpened() async throws {
        let s = try await run(FakeAppdb(["install": [ok(#"{"command_uuid":"U"}"#)], "get_status": [ok(#"[{"uuid":"U","status":"ok","params":{"manifest_uri":"javascript:alert(1)"}}]"#)]]))
        XCTAssertEqual(s.last, .failed("appdb is taking too long to sign this app. Try again later."))
    }
    func testLongLossOfSignalFails() async throws {
        let s = try await run(FakeAppdb(["install": [ok(#"{"command_uuid":"U"}"#)], "get_status": ["offline"]]))
        XCTAssertEqual(s.last, .failed("Lost contact with appdb. Check your connection and try again."))
    }

    // Shelf rules
    func build(_ id: Int, _ v: String, _ days: Double, _ bundle: String = "a", _ name: String = "Games") -> Build {
        Build(id: id, name: name, bundleID: bundle, version: v, bytes: Int64(id), added: now + days * day, place: 100 - Int(days))
    }
    func testSameAppIsOneEntry() {
        let s = Shelf.arrange([build(1, "1.0", 0), build(3, "1.2", 2), build(2, "1.1", 1), build(4, "9", 0, "", "X"), build(5, "9", 0, "", "Y")], history: [], own: [:])
        XCTAssertEqual(s.count, 3)
        XCTAssertEqual(s.first { $0.id == "a" }!.builds.map(\.id), [3, 2, 1])
    }
    func testStates() {
        func state(_ h: [PastInstall], _ own: [String: InstallRecord] = [:]) -> ShelfApp.State { Shelf.arrange([build(1, "1.0", 0), build(2, "1.0", 2)], history: h, own: own)[0].state }
        let old = PastInstall(buildID: 1, name: "Games", version: "1.0", date: now + day)
        XCTAssertEqual(state([]), .notInstalled)
        XCTAssertEqual(state([old]), .update(from: "1.0"), "a rebuild with the same version still counts as new")
        XCTAssertEqual(state([old, PastInstall(buildID: 2, name: "Games", version: "1.0", date: now + 3 * day)]), .installed)
        XCTAssertEqual(state([PastInstall(buildID: 0, name: "games", version: "1.0", date: now + 3 * day)]), .installed)
        XCTAssertEqual(state([old], ["a": InstallRecord(buildID: 2, version: "1.0", date: now + 3 * day)]), .installed)
        XCTAssertEqual(state([old], ["a": InstallRecord(buildID: 1, version: "1.0", date: now + 3 * day, removed: true)]), .notInstalled)
        XCTAssertEqual(state([PastInstall(buildID: 2, name: "Games", version: "1.0", date: now + 5 * day)], ["a": InstallRecord(buildID: 1, version: "1.0", date: now + 3 * day, removed: true)]), .installed, "installed again later")
    }
    /// What the real library looks like: no dates at all, newest first.
    func testNewestFirstWithoutDates() async throws {
        func row(_ id: Int, _ name: String, _ bundle: String, _ v: String) -> String { #"{"id":\#(id),"name":"\#(name)","bundle_id":"\#(bundle)","bundle_version":"\#(v)","installation_ticket":"t"}"# }
        let list = [row(5, "App Shelf", "shelf", "2.0"), row(90, "Cameras", "cam", "1.0"), row(4, "App Shelf", "shelf", "1.0"), row(3, "Cookalong", "cook", "1.2.1"), row(91, "Cameras", "cam", "1.0"), row(1, "Apollo", "ap", "1")]
        let l = try await FakeAppdb(["get_ipas": [ok("[" + list.joined(separator: ",") + "]")]]).client.library()
        let s = Shelf.arrange(l, history: [PastInstall(buildID: 91, name: "Cameras", version: "1.0", date: now)], own: [:])
        XCTAssertEqual(Shelf.show(s, order: .newest).map(\.newest.name), ["App Shelf", "Cameras", "Cookalong", "Apollo"])
        XCTAssertEqual(s.first { $0.id == "shelf" }!.builds.map(\.version), ["2.0", "1.0"])
        XCTAssertEqual(s.first { $0.id == "cam" }!.state, .update(from: "1.0"), "a rebuild with the same number")
    }
    func testOrderHoldsAcrossPages() async throws {
        let a = "[" + (1...25).map { ipa($0, "b\($0)") }.joined(separator: ",") + "]", b = "[" + (26...30).map { ipa($0, "b\($0)") }.joined(separator: ",") + "]"
        let l = try await FakeAppdb(["get_ipas": [ok(a, total: "30"), ok(b, total: "30")]]).client.library()
        XCTAssertEqual(Shelf.show(Shelf.arrange(l, history: [], own: [:]), order: .newest).map(\.newest.id), Array(1...30))
    }
    func testOlderUploadIsNotAnUpdate() {
        let b = Build(id: 9, name: "PS5Upload", bundleID: "p", version: "5.41.0")
        func state(_ v: String) -> ShelfApp.State { Shelf.arrange([b], history: [PastInstall(buildID: 0, name: "PS5Upload", version: v, date: now)], own: [:])[0].state }
        XCTAssertEqual(state("13.1.18"), .installed); XCTAssertEqual(state("5.40.9"), .update(from: "5.40.9")); XCTAssertEqual(state("5.41.0"), .installed)
    }
    func testDatesInAnyShape() throws {
        func d(_ j: String) -> Date? { (try! JSONDecoder().decode([Loose].self, from: Data("[\(j)]".utf8)))[0].date }
        for j in ["1798400000", "\"1798400000\"", "1798400000000"] { XCTAssertEqual(d(j), now, j) }
        XCTAssertEqual(d("\"2026-12-29 08:55:00\""), d("\"2026-12-29T08:55:00Z\"")); XCTAssertNotNil(d("\"2026-12-29\"")); XCTAssertNil(d("\"\"")); XCTAssertNil(d("null"))
    }
    func testShapeHidesValues() async throws {
        let l = try await FakeAppdb(["get_ipas": [ok("[" + ipa(7) + "]")]]).client.shape()
        XCTAssertTrue(l.contains("updated_at: number 1798400000")); XCTAssertTrue(l.contains("installation_ticket: text")); XCTAssertFalse(l.joined().contains("T7"))
    }
    func testCancelledInstallIsLeftOut() {
        let h = [PastInstall(uuid: "x", buildID: 1, name: "Games", version: "1.0", date: now + day), PastInstall(uuid: "y", buildID: 2, name: "Games", version: "1.0", date: now + 3 * day)]
        XCTAssertEqual(Shelf.arrange([build(1, "1.0", 0), build(2, "1.0", 2)], history: h, own: [:], ignoring: ["y"])[0].state, .update(from: "1.0"))
    }
    func testShowing() {
        let s = Shelf.arrange([build(1, "1", 0, "a", "Beta"), build(2, "1", 5, "b", "alpha"), build(3, "1", 1, "c", "Café")], history: [PastInstall(buildID: 1, name: "Beta", version: "1", date: now + day)], own: [:])
        func ids(_ o: ShelfOrder, _ q: String = "", _ m: Bool = false) -> [String] { Shelf.show(s, order: o, search: q, filter: m ? .missing : .all).map(\.id) }
        XCTAssertEqual(ids(.newest), ["b", "c", "a"]); XCTAssertEqual(ids(.name), ["b", "a", "c"]); XCTAssertEqual(ids(.size), ["c", "b", "a"])
        XCTAssertEqual(ids(.name, " cafe "), ["c"]); XCTAssertEqual(ids(.name, "", true), ["b", "c"])
    }
    func testFailedHistoryIsNotAnInstall() async throws {
        let h = try await FakeAppdb(["get_installation_history": [ok(#"[{"uuid":"1","queued_at":"1798400000","error":"bad","object":{"id":1,"name":"G","version":"1"}},{"uuid":"2","queued_at":1798400000,"error":null,"object":{"id":"2","name":"G","version":"1"}}]"#)]]).client.history()
        XCTAssertEqual(h, [PastInstall(uuid: "1", buildID: 1, name: "G", version: "1", date: now, error: "bad"), PastInstall(uuid: "2", buildID: 2, name: "G", version: "1", date: now)])
        XCTAssertNil(Shelf.arrange([build(1, "1", -2, "g", "G")], history: [h[0]], own: [:])[0].installed)
    }
    func testPhone() async throws {
        let p = try await FakeAppdb(["get_configuration": [ok(#"{"nice_idevice_model":"iPhone","email":"a@b.c","app_installation_method":"certificate","p12_password":"secret","important_messages":[{"message":"<p>Hi<\/p>"}]}"#)]]).client.phone()
        XCTAssertEqual(p, LinkedPhone(model: "iPhone", email: "a@b.c", method: "Your own certificate", notices: ["Hi"]))
    }
}
