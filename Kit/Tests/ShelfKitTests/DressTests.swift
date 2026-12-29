import XCTest
@testable import ShelfKit

final class DressTests: XCTestCase {
    func fixture(_ n: String) -> URL { Bundle.module.url(forResource: n, withExtension: "ipa", subdirectory: "Fixtures")! }
    func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ipa") }
    var pictures: [String: Data] { Dictionary(uniqueKeysWithValues: Dress.sizes.map { ($0.name, Data("\($0.side)".utf8) + Data(repeating: 7, count: 900 + $0.side)) }) }
    func info(_ u: URL) throws -> [String: Any] {
        let z = try Zip(u)
        return try PropertyListSerialization.propertyList(from: Data(z.unpack(IpaFile.plist(in: z)!)), format: nil) as! [String: Any]
    }
    func contents(_ u: URL) throws -> [String: [UInt8]] { let z = try Zip(u); return Dictionary(uniqueKeysWithValues: try z.entries.map { ($0.name, try z.unpack($0)) }) }

    func testNewIconAndNothingElseChanges() throws {
        let from = fixture("Sample"), to = temp()
        try Dress.change(from, pictures: pictures, to: to)
        let read = try IpaFile.read(to)
        XCTAssertEqual(read.icon, pictures["ShelfIcon60x60@3x.png"])
        XCTAssertEqual([read.name, read.bundleID, read.version], ["Sample Notes", "sample.notes", "2.5"])
        var a = try contents(from), b = try contents(to)
        for s in Dress.sizes { XCTAssertEqual(b.removeValue(forKey: "Payload/Notes.app/" + s.name).map { Data($0) }, pictures[s.name]) }
        a["Payload/Notes.app/Info.plist"] = nil; b["Payload/Notes.app/Info.plist"] = nil
        XCTAssertEqual(a, b)
        let icons = try info(to)["CFBundleIcons"] as! [String: Any]
        XCTAssertNil((icons["CFBundlePrimaryIcon"] as! [String: Any])["CFBundleIconName"])
    }
    func testIconCanBeChangedAgainAndPutBack() throws {
        let from = fixture("Sample"), one = temp(), two = temp(), back = temp()
        try Dress.change(from, pictures: pictures, to: one)
        var other = pictures; other["ShelfIcon60x60@3x.png"] = Data("other".utf8)
        try Dress.change(one, pictures: other, to: two)
        XCTAssertEqual(try IpaFile.read(two).icon?.isEmpty, false)
        XCTAssertEqual(try Zip(two).entries.count, try Zip(from).entries.count + 4, "old pictures are replaced, not piled up")
        try Dress.change(two, pictures: nil, to: back)
        XCTAssertEqual(try IpaFile.read(back).icon, try IpaFile.read(from).icon)
        XCTAssertEqual(try info(back) as NSDictionary, try info(from) as NSDictionary)
        XCTAssertEqual(try contents(back).keys.sorted(), try contents(from).keys.sorted())
    }
    /// Another program has to agree the result is sound.
    func testOtherToolsCanOpenIt() throws {
        let to = temp()
        try Dress.change(fixture("Sample"), pictures: pictures, to: to)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip"); p.arguments = ["-tqq", to.path]
        try p.run(); p.waitUntilExit(); XCTAssertEqual(p.terminationStatus, 0)
    }
    func testDamagedFilesNeverCrash() throws {
        let good = [UInt8](try Data(contentsOf: fixture("Sample")))
        var g = SystemRandomNumberGenerator()
        for _ in 0..<3000 {
            var b = good
            for _ in 0..<Int.random(in: 1...6, using: &g) { b[Int.random(in: 0..<b.count, using: &g)] = UInt8.random(in: 0...255, using: &g) }
            let u = temp(), o = temp(); try Data(b).write(to: u); try? Dress.change(u, pictures: pictures, to: o)
            try? FileManager.default.removeItem(at: u); try? FileManager.default.removeItem(at: o)
        }
        XCTAssertThrowsError(try Dress.change(fixture("NotApp"), pictures: pictures, to: temp()))
        XCTAssertThrowsError(try Dress.change(fixture("Sample"), pictures: [:], to: temp()))
    }
    /// The build machine passes in a real app and installs what comes out on a simulated iPhone.
    func testRealApp() throws {
        let e = ProcessInfo.processInfo.environment
        guard let from = e["DRESS_IN"], let to = e["DRESS_OUT"], let art = e["DRESS_ART"] else { throw XCTSkip("only on the build machine") }
        let d = Dictionary(uniqueKeysWithValues: try Dress.sizes.map { ($0.name, try Data(contentsOf: URL(fileURLWithPath: art).appendingPathComponent("\($0.side).png"))) })
        try Dress.change(URL(fileURLWithPath: from), pictures: d, to: URL(fileURLWithPath: to))
    }

    func testWhichUploadsNeedTheIcon() throws {
        var x = Extras(); let b = Build(id: 4, name: "a", bundleID: "a", version: "1")
        XCTAssertFalse(x.needsDressing(b))
        x.icons["a"] = Data([1, 2]); XCTAssertTrue(x.needsDressing(b))
        x.dressed[4] = Extras.mark(Data([1, 2])); XCTAssertFalse(x.needsDressing(b))
        x.icons["a"] = Data([1, 3]); XCTAssertTrue(x.needsDressing(b))
        x.icons["a"] = nil; XCTAssertTrue(x.needsDressing(b), "the app's own icon has to be put back")
        x.icons["a"] = Data([9]); XCTAssertEqual(try JSONDecoder().decode(Extras.self, from: JSONEncoder().encode(x)), x)
    }

    // MARK: Getting a file back from appdb

    private func client(_ status: String, asked: @escaping @Sendable (String) -> Void = { _ in }) -> AppdbClient {
        AppdbClient(token: "t") { r in
            asked(String(decoding: r.httpBody ?? Data(), as: UTF8.self))
            let d = r.url!.path.contains("install") ? #"{"command_uuid":"U","installation_history_uuid":"H","installation_type":"itms-services"}"# : status
            return (Data("{\"success\":true,\"errors\":[],\"data\":\(d)}".utf8), 200)
        }
    }
    private let build = Build(id: 7, name: "a", bundleID: "a", version: "1", ticket: "tick")
    private func link(_ status: String, _ manifest: String = "") async throws -> URL {
        let c = client(status), s = try await c.requestFile(build)
        XCTAssertEqual(s.history, "H")
        return try await c.fileLink(s, open: { _ in Data(manifest.utf8) }, pause: { _ in })
    }
    func testFileLinkIsFound() async throws {
        let a = try await link(#"[{"uuid":"U","status":"ok","params":"{\"icon_uri\":\"https://x.to/i.png\",\"some_link\":\"https://x.to/a.ipa?k=1\"}"}]"#)
        XCTAssertEqual(a.absoluteString, "https://x.to/a.ipa?k=1")
        let b = try await link(#"[{"uuid":"U","status":"ok","params":{"manifest_uri":"https://x.to/m","ipa_uri":"https://x.to/get/9"}}]"#)
        XCTAssertEqual(b.absoluteString, "https://x.to/get/9")
        let m = "<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>items</key><array><dict><key>assets</key><array><dict><key>kind</key><string>display-image</string><key>url</key><string>https://x.to/i.png</string></dict><dict><key>kind</key><string>software-package</string><key>url</key><string>https://x.to/signed</string></dict></array></dict></array></dict></plist>"
        let c = try await link(#"[{"uuid":"U","status":"ok","params":"{\"manifest_uri\":\"https://x.to/m\"}"}]"#, m)
        XCTAssertEqual(c.absoluteString, "https://x.to/signed")
    }
    func testNoFileGivesAReason() async throws {
        do { _ = try await link(#"[{"uuid":"U","status":"ok","params":"{\"file\":\"http://x.to/a.ipa\"}"}]"#); XCTFail() } catch { XCTAssertEqual(error.localizedDescription, "appdb didn't give the file back.") }
        do { _ = try await link(#"[{"uuid":"U","status":"failed_fixable","params":"{\"error\":\"Certificate revoked\"}"}]"#); XCTFail() } catch { XCTAssertEqual(error.localizedDescription, "Certificate revoked") }
    }
    func testFileIsAskedForAsAFile() async throws {
        final class Box: @unchecked Sendable { var s = "" }
        let box = Box(); _ = try await client("[]") { box.s = $0 }.requestFile(build)
        XCTAssertTrue(box.s.contains("as_ipa_file=1")); XCTAssertTrue(box.s.contains("id=7"))
    }
}
