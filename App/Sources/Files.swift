import ShelfKit
import SwiftUI
import UniformTypeIdentifiers

extension UTType { static let ipa = UTType(importedAs: "com.apple.itunes.ipa") }

/// An .ipa you picked, waiting for you to say what to do with it.
struct Candidate: Identifiable, Equatable {
    var id = UUID()
    var file: URL
    var info: IpaInfo?
    var problem: String?
    /// Set when it came from App Installer's own folder, so it can be tidied away once appdb has it.
    var original: URL?
}

/// Private copies of files on their way to appdb. Emptied each time the app starts.
enum Inbox {
    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("inbox", isDirectory: true)
    static func empty() { try? FileManager.default.removeItem(at: folder) }
    static func place(_ name: String) throws -> URL {
        let d = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent(name.isEmpty ? "app.ipa" : name)
    }
    static func remove(_ file: URL?) { if let file, file.path.contains("/inbox/") { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } }

    /// Copies a picked file in. Works for iCloud Drive too, which downloads it first.
    static func take(_ url: URL) -> [Candidate] {
        let allowed = url.startAccessingSecurityScopedResource()
        defer { if allowed { url.stopAccessingSecurityScopedResource() } }
        do {
            let copy = try place(url.lastPathComponent)
            var fault: NSError?, failed: Error?
            NSFileCoordinator().coordinate(readingItemAt: url, error: &fault) { u in
                do { try FileManager.default.copyItem(at: u, to: copy) } catch { failed = error }
            }
            if let e = fault ?? failed { throw e }
            // "Open in App Installer" leaves a copy behind in Documents/Inbox.
            // The picker and paste leave one too.
            if url.path.contains("/Documents/Inbox/") || url.path.contains("-Inbox/") || url.path.contains("/tmp/inbox/") { try? FileManager.default.removeItem(at: url) }
            var found = open(copy)
            if found.count == 1, url.deletingLastPathComponent().standardizedFileURL == Folder.url.standardizedFileURL { found[0].original = url }
            return found
        } catch { return [Candidate(file: url, problem: "iOS wouldn't hand this file over. In Files, move it into On My iPhone, App Installer, then come back here.")] }
    }

    /// An .ipa as it is, or every .ipa inside a .zip.
    static func open(_ copy: URL) -> [Candidate] {
        if let info = try? IpaFile.read(copy) { return [Candidate(file: copy, info: info)] }
        defer { remove(copy) }
        do { return try IpaFile.unwrap(copy) { try place("x").deletingLastPathComponent() }.map(check) }
        catch { return [Candidate(file: copy, problem: copy.pathExtension.lowercased() == "zip" ? "There's no working .ipa inside this zip." : error.localizedDescription)] }
    }

    static func check(_ copy: URL) -> Candidate {
        do { return Candidate(file: copy, info: try IpaFile.read(copy)) } catch { remove(copy); return Candidate(file: copy, problem: error.localizedDescription) }
    }
}

/// Everything that goes over the network. The appdb login only ever goes to appdb, and never follows a redirect.
final class Line: NSObject, URLSessionTaskDelegate {
    static let shared = Line()
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpCookieStorage = nil
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()
    private let open = URLSession(configuration: .ephemeral)

    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, reply) = try await session.data(for: request)
        return (data, (reply as? HTTPURLResponse)?.statusCode ?? 0)
    }
    func upload(_ request: URLRequest, _ body: URL, _ report: @escaping @Sendable (Double) -> Void) async throws -> (Data, Int) {
        let (data, reply) = try await session.upload(for: request, fromFile: body, delegate: Sent(report))
        return (data, (reply as? HTTPURLResponse)?.statusCode ?? 0)
    }
    /// For GitHub, which holds nothing private and does redirect.
    func ask(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, reply) = try await open.data(for: request)
        return (data, (reply as? HTTPURLResponse)?.statusCode ?? 0)
    }
    func download(_ url: URL, to file: URL, _ report: @escaping @Sendable (Double) -> Void) async throws {
        let (temp, reply) = try await open.download(from: url, delegate: Got(report))
        guard (reply as? HTTPURLResponse)?.statusCode == 200 else { throw AppdbError.refused("GitHub didn't send the file. Try again later.") }
        try FileManager.default.moveItem(at: temp, to: file)
    }

    private final class Sent: NSObject, URLSessionTaskDelegate {
        let report: @Sendable (Double) -> Void
        init(_ r: @escaping @Sendable (Double) -> Void) { report = r }
        func urlSession(_ s: URLSession, task: URLSessionTask, didSendBodyData: Int64, totalBytesSent sent: Int64, totalBytesExpectedToSend all: Int64) { if all > 0 { report(Double(sent) / Double(all)) } }
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
    private final class Got: NSObject, URLSessionTaskDelegate {
        let report: @Sendable (Double) -> Void
        private var watch: NSKeyValueObservation?
        init(_ r: @escaping @Sendable (Double) -> Void) { report = r }
        func urlSession(_ s: URLSession, didCreateTask task: URLSessionTask) { watch = task.progress.observe(\.fractionCompleted) { [report] p, _ in report(p.fractionCompleted) } }
    }
}
