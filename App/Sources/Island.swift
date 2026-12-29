import ActivityKit
import ShelfKit
import SwiftUI

/// Keeps the Dynamic Island and Lock Screen up to date. Does nothing in a build without the island part.
@MainActor enum Island {
    static let built = Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool == true
    static var on: Bool { built && UserDefaults.standard.object(forKey: "island") as? Bool != false }
    private static var showing: Any?
    private static var last: AnyHashable?

    /// Leftovers from the last time the app was open.
    static func clear() {
        guard built, #available(iOS 16.2, *) else { return }
        for a in Activity<Trip>.activities { Task { await a.end(nil, dismissalPolicy: .immediate) } }
    }

    @available(iOS 16.2, *)
    static func show(_ s: Trip.ContentState?) {
        guard last != s.map(AnyHashable.init) || (s != nil && showing == nil) else { return }
        last = s.map(AnyHashable.init)
        let a = showing as? Activity<Trip>
        guard let s, on else {
            showing = nil
            if let a { Task { await a.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        // Past this time the app has been asleep too long to know, and the island says so.
        let content = ActivityContent(state: s, staleDate: s.mood == .going ? s.until + 20 : nil)
        if let a { Task { await a.update(content) } }
        else if ActivityAuthorizationInfo().areActivitiesEnabled { showing = try? Activity.request(attributes: Trip(), content: content) }
    }
}

extension ShelfModel {
    /// Several changes often land together, so this waits for them to settle and then shows the result once.
    func island() {
        guard Island.built, !islandDue else { return }
        islandDue = true
        Task { islandDue = false; if #available(iOS 16.2, *) { Island.show(trip) } }
    }

    @available(iOS 16.2, *)
    private var trip: Trip.ContentState? {
        let up = uploads.first { u in switch u.phase { case .waiting, .done, .failed: return false; default: return true } }
        let name: String, t: Track, mood: Trip.ContentState.Mood
        if let r = running, up == nil || !r.stage.isOver {
            name = r.build.name; t = r.track
            switch r.stage {
            case .ready: mood = .tap
            case .done, .pushed: mood = .done
            case .failed: mood = .failed
            default: mood = .going
            }
        } else if let u = up ?? uploads.first(where: { $0.phase != .waiting }) {
            name = u.name; t = u.track
            switch u.phase { case .done: mood = .done; case .failed: mood = .failed; default: mood = .going }
        } else { return nil }
        let at = t.current.flatMap { t.kinds.firstIndex(of: $0) } ?? t.kinds.firstIndex { t.took[$0] == nil } ?? max(0, t.kinds.count - 1)
        let usual = t.kinds.indices.contains(at) ? guess.seconds(t.kinds[at], t.bytes) : 5
        return Trip.ContentState(name: name, steps: t.kinds.map { $0.rawValue.opened }, at: at, from: t.since, until: t.since + max(3, usual),
                                 part: mood == .going ? t.fraction.map { ($0 * 20).rounded() / 20 } : nil, mood: mood, waiting: queue.count + waitingUploads.count)
    }
}
