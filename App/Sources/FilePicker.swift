import ShelfKit
import SwiftUI
import UniformTypeIdentifiers

/// The ID this app was really signed with. Re-signing can make it differ from the one in the app's own Info file.
enum Signing {
    static let identifier: String? = {
        typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
        typealias Copy = @convention(c) (CFTypeRef, CFString, UnsafeMutableRawPointer?) -> Unmanaged<CFTypeRef>?
        guard let me = dlopen(nil, RTLD_NOW), let a = dlsym(me, "SecTaskCreateFromSelf"), let b = dlsym(me, "SecTaskCopyValueForEntitlement"),
              let task = unsafeBitCast(a, to: Create.self)(nil)?.takeRetainedValue(),
              let value = unsafeBitCast(b, to: Copy.self)(task, "application-identifier" as CFString, nil)?.takeRetainedValue() as? String,
              let dot = value.firstIndex(of: ".") else { return nil }
        return String(value[value.index(after: dot)...])
    }()

    private static var done = false
    /// iOS's file picker finds the app by ID to hand the file over. When re-signing changed the ID it finds nothing,
    /// and Open does nothing. This gives the picker the ID that was really signed.
    static func fixPicker() {
        NSLog("SHELF signed as %@, app id %@", identifier ?? "nil", Bundle.main.bundleIdentifier ?? "nil")
        let force = ProcessInfo.processInfo.arguments.contains("-forcefix")
        guard !done, let real = force ? Bundle.main.bundleIdentifier : identifier, !real.contains("*"), force || real != Bundle.main.bundleIdentifier else { return }
        done = true
        dlopen("/System/Library/PrivateFrameworks/DocumentManager.framework/DocumentManager", RTLD_NOW)
        let name = NSSelectorFromString("setHostIdentifier:")
        guard let kind = NSClassFromString("DOCConfiguration"), let method = class_getInstanceMethod(kind, name) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, NSString?) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Setter.self)
        let fixed: @convention(block) (AnyObject, NSString?) -> Void = { me, was in NSLog("SHELF host was %@", was ?? "nil"); original(me, name, real as NSString) }
        NSLog("SHELF picker fixed")
        method_setImplementation(method, imp_implementationWithBlock(fixed))
    }
}

/// iOS's file picker, asked for a copy of the file, which needs the fewest permissions.
@MainActor final class FilePicker: NSObject, UIDocumentPickerDelegate {
    static let shared = FilePicker()
    private var done: (([URL]) -> Void)?

    func show(_ types: [UTType], many: Bool, done: @escaping ([URL]) -> Void) {
        Signing.fixPicker()
        self.done = done
        let p = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        p.allowsMultipleSelection = many
        p.shouldShowFileExtensions = true
        p.delegate = self
        Task {
            // Lets the menu that was tapped finish closing first.
            try? await Task.sleep(nanoseconds: 150_000_000)
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            var top = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.windows.first { $0.isKeyWindow }?.rootViewController
            while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
            top?.present(p, animated: true)
        }
    }

    func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { let d = done; done = nil; if !urls.isEmpty { d?(urls) } }
    func documentPickerWasCancelled(_ c: UIDocumentPickerViewController) { done = nil }
}

/// App Shelf's own folder in the Files app. Anything put there can be installed without the picker.
enum Folder {
    static let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    static func prepare() {
        // Files only shows the folder once there is something in it.
        let note = url.appendingPathComponent("Put ipa files here.txt")
        if !FileManager.default.fileExists(atPath: note.path) { try? Data("Move or copy .ipa files into this folder, then open App Shelf to install them.\n".utf8).write(to: note) }
    }

    static func waiting() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension.lowercased() == "ipa" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

extension ShelfModel {
    func pickFiles() { FilePicker.shared.show([.ipa, .zip, .data], many: true) { urls in Task { await self.pick(urls) } } }

    func lookInFolder() { inFolder = Folder.waiting() }

    /// Takes .ipa files you copied in the Files app.
    func paste() async {
        let items = UIPasteboard.general.itemProviders.filter { $0.hasItemConformingToTypeIdentifier(UTType.data.identifier) || $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        reading = true
        var got: [URL] = []
        for item in items { if let u = await Self.file(from: item) { got.append(u) } }
        reading = false
        if got.isEmpty { note = "There's no file to paste. In Files, hold the .ipa, tap Copy, then come back." } else { await pick(got) }
    }

    private static func file(from item: NSItemProvider) async -> URL? {
        let kind = item.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .data) == true || $0 == UTType.ipa.identifier } ?? UTType.data.identifier
        let name = item.suggestedName ?? "app"
        return await withCheckedContinuation { done in
            item.loadFileRepresentation(forTypeIdentifier: kind) { url, _ in
                // The file is only there until this returns.
                guard let url, let to = try? Inbox.place(name.lowercased().hasSuffix(".ipa") ? name : name + ".ipa"), (try? FileManager.default.copyItem(at: url, to: to)) != nil else { return done.resume(returning: nil) }
                done.resume(returning: to)
            }
        }
    }

    /// Facts that help find a fault. No login, email or app names.
    func faultFinding() async -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        var lines = ["App Shelf \(info["CFBundleShortVersionString"] ?? "") (\(info["CFBundleVersion"] ?? ""))", "iOS \(UIDevice.current.systemVersion)",
                     "App ID: \(Bundle.main.bundleIdentifier ?? "none")", "Signed as: \(Signing.identifier ?? "unknown")", "Apps: \(apps.count), uploads: \(builds.count), with a date: \(builds.filter { $0.added != nil }.count)"]
        if live { lines += ["Library fields:"] + ((try? await client.shape()) ?? ["couldn't ask appdb"]) }
        return lines.joined(separator: "\n")
    }
}
