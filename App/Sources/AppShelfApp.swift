import SwiftUI

@main struct AppShelfApp: App {
    @StateObject private var model: ShelfModel
    private let picture: String?

    init() {
        let args = ProcessInfo.processInfo.arguments
        let i = args.firstIndex(of: "-demo")
        picture = i.map { args.count > $0 + 1 ? args[$0 + 1] : "shelf" }
        _model = StateObject(wrappedValue: i == nil ? ShelfModel() : Demo.model(args.last ?? ""))
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if model.signedIn { LibraryView(picture: picture) } else { SignInView() }
            }
            .environmentObject(model)
            .preferredColorScheme(.dark)
            .tint(Look.mint)
        }
    }
}
