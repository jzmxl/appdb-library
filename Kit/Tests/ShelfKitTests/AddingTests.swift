import XCTest
@testable import ShelfKit

final class AddingTests: XCTestCase {
    func fixture(_ n: String) -> URL { Bundle.module.url(forResource: n, withExtension: "ipa", subdirectory: "Fixtures")! }
    func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

    func testReadsAnIpa() throws {
        let i = try IpaFile.read(fixture("Sample"))
        XCTAssertEqual([i.name, i.bundleID, i.version, i.build, i.minimumIOS], ["Sample Notes", "sample.notes", "2.5", "14", "16.4"])
        XCTAssertEqual(i.icon?.prefix(4), Data([0x89, 0x50, 0x4e, 0x47]))
        XCTAssertGreaterThan(i.icon!.count, 200); XCTAssertGreaterThan(i.bytes, 0)
    }
    func testWrongFilesAreRefused() throws {
        XCTAssertThrowsError(try IpaFile.read(fixture("NotApp")))
        let good = try Data(contentsOf: fixture("Sample"))
        for bad in [Data(), Data("hello".utf8), Data(repeating: 0x50, count: 5000), good.prefix(good.count / 2), good.dropFirst(300)] {
            let u = temp(); try Data(bad).write(to: u); XCTAssertThrowsError(try IpaFile.read(u)) { XCTAssertTrue($0 is NotAnApp) }
        }
    }
    func testDamagedFilesNeverCrash() throws {
        let good = [UInt8](try Data(contentsOf: fixture("Sample")))
        var g = SystemRandomNumberGenerator()
        for _ in 0..<1500 {
            var b = good
            for _ in 0..<Int.random(in: 1...8, using: &g) { b[Int.random(in: 0..<b.count, using: &g)] = UInt8.random(in: 0...255, using: &g) }
            let u = temp(); try Data(b).write(to: u); _ = try? IpaFile.read(u); try? FileManager.default.removeItem(at: u)
        }
    }
    func testNeedsNewer() {
        func i(_ m: String?) -> IpaInfo { IpaInfo(name: "", bundleID: "", version: "", minimumIOS: m) }
        XCTAssertTrue(i("26.0").needsNewer(than: "18.6")); XCTAssertFalse(i("9.0").needsNewer(than: "18.6")); XCTAssertFalse(i(nil).needsNewer(than: "16"))
        XCTAssertFalse(i("27.0").needsNewer(than: "27")); XCTAssertTrue(i("16.10").needsNewer(than: "16.9"))
    }
    func testUploadBody() throws {
        let c = AppdbClient(token: "TOK") { _ in throw URLError(.badURL) }, body = temp()
        let src = temp().appendingPathExtension("x"); try Data([1, 2, 3, 0, 255]).write(to: src)
        let odd = src.deletingLastPathComponent().appendingPathComponent("My \"app\" é.ipa"); try? FileManager.default.removeItem(at: odd); try FileManager.default.moveItem(at: src, to: odd)
        let r = try c.prepareUpload(of: odd, job: "J", into: body)
        XCTAssertEqual(r.url?.absoluteString, "https://api.dbservices.to/v1.7/add_ipa/")
        let d = try Data(contentsOf: body)
        let head = "--shelf-J\r\nContent-Disposition: form-data; name=\"lt\"\r\n\r\nTOK\r\n"
        XCTAssertEqual(d.prefix(head.utf8.count), Data(head.utf8))
        XCTAssertNotNil(d.range(of: Data("name=\"job_id\"\r\n\r\nJ\r\n".utf8))); XCTAssertNotNil(d.range(of: Data("filename=\"My__app___.ipa\"".utf8)))
        XCTAssertEqual(d.suffix(5 + 15), Data([1, 2, 3, 0, 255]) + Data("\r\n--shelf-J--\r\n".utf8))
        XCTAssertEqual(AppdbClient.newJob().count, 40); XCTAssertNotEqual(AppdbClient.newJob(), AppdbClient.newJob())
    }
    func testUploadAnswers() throws {
        let c = AppdbClient(token: "T") { _ in throw URLError(.badURL) }
        XCTAssertNoThrow(try c.accept(Data(ok("[]").utf8), 200))
        XCTAssertThrowsError(try c.accept(Data(no("E", "Too large").utf8), 200)) { XCTAssertEqual($0 as? AppdbError, .refused("Too large")) }
        XCTAssertThrowsError(try c.accept(Data("<html>".utf8), 413)) { XCTAssertEqual($0 as? AppdbError, .refused("appdb says this file is too big.")) }
    }
    func testChecks() async throws {
        let j = try await FakeAppdb(["get_ipa_analyze_jobs": [ok(#"[{"id":"a","status":"Processing","is_finished":0},{"id":"b","status":"Error: not signed","is_finished":"1"}]"#)]]).client.checks()
        XCTAssertEqual(j.map(\.failed), [false, true]); XCTAssertEqual(j.map(\.finished), [false, true])
    }
    func testOptionsAreSent() async throws {
        let fake = FakeAppdb(["install": [ok(#"{"command_uuid":"U"}"#)]])
        var o = InstallOptions(); XCTAssertTrue(o.isPlain); XCTAssertTrue(o.fields.isEmpty)
        o.name = " Games 2 "; o.copyID = "abcde"; o.proMotion = true; XCTAssertNil(o.problem)
        _ = try await fake.client.install(Build(id: 1, name: "", bundleID: "", version: "", ticket: "t"), options: o)
        let body = await fake.at(0).1
        for part in ["enable_features%5Bname%5D=Games%202", "enable_features%5Balongside%5D=abcde", "enable_features%5Benable_promotion%5D=true"] { XCTAssertTrue(body.contains(part), body) }
        XCTAssertFalse(body.contains("push"))
        for bad in ["abc", "abcdef", "ab1de"] { o.copyID = bad; XCTAssertNotNil(o.problem) }
    }
    func testMarkDeleted() async throws {
        let fake = FakeAppdb(["set_apps_removed": [ok("[]")]])
        try await fake.client.markDeleted([ActiveApp(id: "x", name: "", bundleID: ""), ActiveApp(id: "y", name: "", bundleID: "")])
        let body = await fake.at(0).1; XCTAssertTrue(body.contains("installation_history_uuids%5B0%5D=x&installation_history_uuids%5B1%5D=y"))
    }
    func testRepoNames() {
        for t in ["jzmxl/cooking", " https://github.com/jzmxl/cooking ", "https://github.com/jzmxl/cooking/releases/tag/v1", "github.com/jzmxl/cooking.git"] { XCTAssertEqual(GitHub.repo(from: t), "jzmxl/cooking", t) }
        for t in ["cooking", "", "https://example.com/a/b", "a b/c", "a/b?x"] { XCTAssertNil(GitHub.repo(from: t), t) }
    }
    func testNewestRelease() throws {
        let j = #"[{"tag_name":"v4","draft":true,"assets":[{"name":"a.ipa","browser_download_url":"https://github.com/x"}]},{"tag_name":"v3","draft":false,"assets":[{"name":"notes.txt","browser_download_url":"https://github.com/n"}]},{"tag_name":"v2-7","draft":false,"published_at":"2026-12-28T23:08:29Z","assets":[{"name":"App.IPA","size":12,"browser_download_url":"https://github.com/o/r/a.ipa"}]}]"#
        let r = try GitHub.newest(Data(j.utf8), 200)!
        XCTAssertEqual([r.tag, r.file], ["v2-7", "App.IPA"]); XCTAssertEqual(GitHub.buildNumber(r.tag), 7); XCTAssertGreaterThan(r.date, now)
        XCTAssertNil(try GitHub.newest(Data("[]".utf8), 200)); XCTAssertThrowsError(try GitHub.newest(Data(), 404)); XCTAssertThrowsError(try GitHub.newest(Data(), 403))
        XCTAssertNil(try GitHub.newest(Data(j.replacingOccurrences(of: "https://github.com/o/r", with: "https://evil.com").utf8), 200))
        var s = Source(repo: "A/B", latest: r); XCTAssertTrue(s.hasNew); s.taken = "v2-7"; XCTAssertFalse(s.hasNew)
    }
    func testExtras() throws {
        var a = Extras(); a.pinned = ["x"]; a.notes = ["x": "mine"]; a.sources = [Source(repo: "a/b")]
        XCTAssertEqual(try JSONDecoder().decode(Extras.self, from: JSONEncoder().encode(a)), a)
        var b = try JSONDecoder().decode(Extras.self, from: Data(#"{"notes":{"x":"theirs","y":"new"},"sources":[{"repo":"A/B"},{"repo":"c/d"}]}"#.utf8))
        XCTAssertTrue(b.pinned.isEmpty); a.merge(b); XCTAssertEqual(a.notes, ["x": "mine", "y": "new"]); XCTAssertEqual(a.sources.map(\.repo), ["a/b", "c/d"]); b = a
    }
    func testPinsAndHiding() {
        func app(_ id: String) -> ShelfApp { ShelfApp(id: id, builds: [Build(id: 1, name: id, bundleID: id, version: "1")], installed: nil) }
        let s = ["a", "b", "c"].map(app)
        XCTAssertEqual(Shelf.show(s, order: .name, pinned: ["c"], hidden: ["a"]).map(\.id), ["c", "b"])
        XCTAssertEqual(Shelf.show(s, order: .name, filter: .hidden, hidden: ["a"]).map(\.id), ["a"])
        XCTAssertEqual(Shelf.show(s, order: .name, filter: .pinned, pinned: ["c"]).map(\.id), ["c"])
    }
    func testAccount() async throws {
        let c = FakeAppdb(["get_customer_profile": [ok(#"{"usage":{"private_ipa_storage":{"used_bytes":"5","limit_bytes":10}}}"#), ok("[]")]]).client
        let u = try await c.usage(), none = try await c.usage(); XCTAssertEqual(u, Usage(used: 5, limit: 10)); XCTAssertNil(none)
        let p = try await FakeAppdb(["get_configuration": [ok(#"{"plus_till":1798400000,"free_signs_left":"2","p12_validation_error":"Revoked","signing_with":"<b>Mine<\/b>"}"#)]]).client.phone()
        XCTAssertEqual(p.plusUntil, now); XCTAssertEqual(p.freeInstallsLeft, 2); XCTAssertEqual(p.certificateProblem, "Revoked"); XCTAssertEqual(p.method, "Mine")
    }
}
