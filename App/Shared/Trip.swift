import ActivityKit
import Foundation

/// What the Dynamic Island and Lock Screen show about an install. Shared by the app and the part iOS runs for the island.
@available(iOS 16.2, *)
struct Trip: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Mood: String, Codable { case going, tap, done, failed }
        var name: String
        /// Short names of the steps, such as Upload and Sign, and which one it is on.
        var steps: [String]
        var at: Int
        /// The step's usual length. iOS moves the bar along by itself between these times, even while the app is asleep.
        var from: Date, until: Date
        /// Real progress, for steps that report it.
        var part: Double?
        var mood: Mood
        var waiting: Int
    }
}
