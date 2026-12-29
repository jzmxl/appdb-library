import XCTest
@testable import ShelfKit

final class TrackTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_798_400_000)
    var gmt: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; c.firstWeekday = 2; return c }
    func log(_ mb: Double, _ took: [StepKind: Double], error: String? = nil, name: String = "A", daysAgo: Double = 0, history: String? = nil) -> LogEntry {
        LogEntry(history: history, name: name, bundleID: "a", version: "1", bytes: Int64(mb * 1e6), date: t0 - daysAgo * 86400, took: took, error: error)
    }
    func fixture(_ n: String, _ e: String) -> URL { Bundle.module.url(forResource: n, withExtension: e, subdirectory: "Fixtures")! }
    func folder() throws -> URL { let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }

    func testTimesEachStep() {
        var t = Track([.upload, .check, .sign, .install], bytes: 10_000_000, now: t0)
        t.begin(.upload, now: t0); t.report(0.5); t.report(0.3)
        XCTAssertEqual(t.fraction, 0.5, "never backwards"); XCTAssertEqual(t.speed(now: t0 + 5), 1_000_000)
        t.begin(.check, now: t0 + 10); t.begin(.check, now: t0 + 12); t.begin(.sign, now: t0 + 16); t.begin(.install, now: t0 + 40); t.finish(now: t0 + 50)
        XCTAssertEqual(t.took, [.upload: 10, .check: 6, .sign: 24, .install: 10]); XCTAssertTrue(t.isFinished)
        XCTAssertEqual(t.progress(Guess(), now: t0 + 60).done, 1, accuracy: 0.0001)
    }
    func testProgressOnlyGoesForward() {
        var t = Track([.upload, .check, .sign, .install], bytes: 20_000_000, now: t0), last = 0.0, now = t0
        func look() { let p = t.progress(Guess(), now: now); XCTAssertGreaterThanOrEqual(p.done, last - 1e-9); XCTAssertLessThan(p.done, 1); last = p.done; if let l = p.left { XCTAssertGreaterThanOrEqual(l, 0) } }
        t.begin(.upload, now: now)
        for i in 0...20 { now += 1; t.report(Double(i) / 20); look() }
        for k in [StepKind.check, .sign, .install] { t.begin(k, now: now); look(); for _ in 0..<200 { now += 1; look() } }
        XCTAssertGreaterThan(last, 0.9); XCTAssertNil(t.progress(Guess(), now: now).left, "running late has no countdown")
    }
    func testExtraStepSlotsIn() {
        var t = Track([.sign, .install], bytes: 0, now: t0); t.begin(.check, now: t0)
        XCTAssertEqual(t.kinds, [.check, .sign, .install]); XCTAssertNil(t.speed(now: t0 + 9))
        XCTAssertEqual(Track([], bytes: 0).progress(Guess()).done, 0)
    }
    func testGuessLearns() {
        XCTAssertFalse(Guess().isLearned(.sign)); XCTAssertGreaterThan(Guess().seconds(.sign, 100_000_000), Guess().seconds(.sign, 1_000_000))
        let g = Guess([log(10, [.sign: 40, .upload: 10]), log(11, [.sign: 44, .upload: 11]), log(9, [.sign: 36, .upload: 9]), log(10, [.sign: 900], error: "x")])
        XCTAssertTrue(g.isLearned(.sign)); XCTAssertEqual(g.seconds(.sign, 10_000_000), 40, accuracy: 0.01)
        XCTAssertEqual(g.seconds(.upload, 50_000_000), 50, accuracy: 0.01)
    }
    func testNothingCountsTwice() {
        let h = [PastInstall(uuid: "a", buildID: 1, name: "Games", version: "1", date: t0, bytes: 5), PastInstall(uuid: "b", buildID: 2, name: "Games", version: "1", date: t0), PastInstall(uuid: "c", buildID: 2, name: "X", version: "1", date: t0, error: "bad")]
        let d = Stats.deeds(history: h, log: [log(3, [.sign: 5], history: "a")], ignoring: ["b", "c"])
        XCTAssertEqual(d.count, 2, "a once, b was cancelled, c really failed"); XCTAssertEqual(d.filter { $0.error != nil }.count, 1)
    }
    func testWeeks() {
        let d = [log(10, [.sign: 30], name: "Cook"), log(10, [.sign: 50], name: "cook", daysAgo: 1), log(5, [:], name: "Cams", daysAgo: 8), log(1, [:], error: "Revoked", daysAgo: 8), log(1, [:], daysAgo: 60)]
        let s = Stats(d, .weeks, now: t0 + 60, calendar: gmt)
        XCTAssertEqual(s.buckets.count, 5); XCTAssertEqual(s.buckets.map(\.worked).reduce(0, +), s.worked); XCTAssertEqual([s.worked, s.failed], [3, 1])
        XCTAssertEqual(s.rate, 0.75); XCTAssertEqual(s.signing, 40); XCTAssertEqual(s.bytes, 25_000_000)
        XCTAssertEqual(s.top, [.init(name: "Cook", count: 2), .init(name: "Cams", count: 1)]); XCTAssertEqual(s.reasons, [.init(name: "Revoked", count: 1)])
        XCTAssertEqual(Stats(d, .year, now: t0 + 60, calendar: gmt).buckets.count, 12); XCTAssertEqual(Stats(d, .year, now: t0 + 60, calendar: gmt).worked, 4)
    }
    func testAllTimeAndEmpty() {
        XCTAssertEqual(Stats([log(1, [:], daysAgo: 200)], .all, now: t0 + 1, calendar: gmt).worked, 1)
        let long = Stats([log(1, [:], daysAgo: 1500), log(1, [:])], .all, now: t0 + 1, calendar: gmt)
        XCTAssertEqual(long.worked, 2); XCTAssertEqual(long.unit, .year)
        for p in Period.allCases { let e = Stats([], p, now: t0, calendar: gmt); XCTAssertNil(e.rate); XCTAssertNil(e.signing); XCTAssertFalse(e.buckets.isEmpty) }
    }
    func testCsv() {
        let c = Stats.csv([log(18.4, [.sign: 38.2], name: "=SUM(1)"), log(0, [:], error: "Said \"no\", twice", name: "B")])
        let l = c.components(separatedBy: "\r\n")
        XCTAssertTrue(l[0].hasSuffix("\"Install seconds\"")); XCTAssertTrue(l[1].contains("\"'=SUM(1)\",\"1\",18.4,\"Installed\",\"\",,,,38,")); XCTAssertTrue(l[2].contains("\"Failed\",\"Said \"\"no\"\", twice\""))
    }
    func testWaitingForASignedCopyIsCounted() {
        var t = Track([.download], bytes: 2_000_000, now: t0); t.begin(.download, now: t0)
        let plain = t.usual(.download, Guess()); t.signsFirst = true
        XCTAssertGreaterThan(t.usual(.download, Guess()), plain + 20); XCTAssertNotNil(t.progress(Guess(), now: t0 + 10).left)
    }
    func testIpaInsideAZip() throws {
        let d = try folder(), out = try IpaFile.unwrap(fixture("Wrapped", "zip")) { d }
        XCTAssertEqual(out.map(\.lastPathComponent).sorted(), ["Evil.ipa", "Sample.ipa"])
        XCTAssertTrue(out.allSatisfy { $0.path.hasPrefix(d.path) })
        XCTAssertEqual(try IpaFile.read(out.first { $0.lastPathComponent == "Sample.ipa" }!).bundleID, "sample.notes")
        XCTAssertEqual(try Data(contentsOf: out.first { $0.lastPathComponent == "Sample.ipa" }!), try Data(contentsOf: fixture("Sample", "ipa")))
        XCTAssertThrowsError(try IpaFile.unwrap(fixture("NotApp", "ipa")) { d })
    }
    func testDamagedZipIsRefused() throws {
        var b = [UInt8](try Data(contentsOf: fixture("Wrapped", "zip"))); b[200] ^= 0xff
        let u = try folder().appendingPathComponent("x.zip"); try Data(b).write(to: u); let d = try folder()
        XCTAssertThrowsError(try IpaFile.unwrap(u) { d }); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: d.path), [])
    }
    func testSurplusKeepsWhatIsInstalled() {
        let b = (1...5).map { Build(id: $0, name: "a", bundleID: "a", version: "\($0)", place: $0) }
        let a = ShelfApp(id: "a", builds: b, installed: InstallRecord(buildID: 4, version: "4", date: t0))
        XCTAssertEqual(Shelf.surplus(a, keep: 2).map(\.id), [3, 5]); XCTAssertEqual(Shelf.surplus(a, keep: 0), [])
    }
    func testCollections() throws {
        var a = Extras(); a.collections = [AppSet(name: "Mine", apps: ["x"])]; var b = Extras(); b.collections = [AppSet(name: "mine", apps: ["y"]), AppSet(name: "PS5")]
        a.merge(b); XCTAssertEqual(a.collections.map(\.name), ["Mine", "PS5"]); XCTAssertEqual(a.collections[0].apps, ["x", "y"])
        XCTAssertEqual(try JSONDecoder().decode(Extras.self, from: JSONEncoder().encode(a)), a)
        XCTAssertEqual(try JSONDecoder().decode(Extras.self, from: Data(#"{"pinned":["q"]}"#.utf8)).keep, 0, "a version 2 backup still loads")
        let s = ["x", "z"].map { ShelfApp(id: $0, builds: [Build(id: 1, name: $0, bundleID: $0, version: "1")], installed: nil) }
        XCTAssertEqual(Shelf.show(s, order: .name, in: ["x"]).map(\.id), ["x"])
    }
    func testInstallKeepsTryingWhenOffline() async throws {
        let fake = FakeAppdb(["install": ["offline", "offline", ok(#"{"command_uuid":"U"}"#)], "get_status": [ok(#"[{"uuid":"U","status":"ok","params":{"manifest_uri":"https://m.to/a","is_installation_finished":1}}]"#)]])
        let l = Log(); try await Installer(client: fake.client, pause: { _ in }).run(Build(id: 1, name: "n", bundleID: "b", version: "1", ticket: "t")) { await l.add($0) }
        let s = await l.stages; XCTAssertEqual(s.last, .done)
        let m = Log(); try await Installer(client: FakeAppdb(["install": ["offline"]]).client, pause: { _ in }).run(Build(id: 1, name: "n", bundleID: "b", version: "1", ticket: "t")) { await m.add($0) }
        let e = await m.stages; XCTAssertEqual(e.last, .failed(AppdbError.offline.localizedDescription))
    }
    func testReleaseNotes() throws {
        let r = try GitHub.newest(Data(#"[{"tag_name":"v1","body":"Fixed things","assets":[{"name":"a.ipa","browser_download_url":"https://github.com/a"}]}]"#.utf8), 200)
        XCTAssertEqual(r?.notes, "Fixed things")
        XCTAssertNoThrow(try JSONDecoder().decode(Release.self, from: Data(#"{"tag":"v","file":"a","url":"https://github.com/a","bytes":1,"date":0}"#.utf8)), "saved by version 2")
    }
}
