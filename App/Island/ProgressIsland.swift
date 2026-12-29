import SwiftUI
import WidgetKit

@main struct ProgressIsland: WidgetBundle { var body: some Widget { TripWidget() } }

private let sky = Color(red: 0.424, green: 0.690, blue: 1.0), soft = Color(white: 0.72), track = Color(red: 0.173, green: 0.227, blue: 0.333), coral = Color(red: 1.0, green: 0.62, blue: 0.53)

struct TripWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: Trip.self) { c in
            Panel(s: c.state, stale: c.isStale).padding(16).activityBackgroundTint(Color(red: 0.063, green: 0.075, blue: 0.110)).activitySystemActionForegroundColor(.white)
        } dynamicIsland: { c in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Text(c.state.name).font(.headline).lineLimit(1).padding(.leading, 4) }
                DynamicIslandExpandedRegion(.trailing) { Side(s: c.state, stale: c.isStale).padding(.trailing, 4) }
                DynamicIslandExpandedRegion(.bottom) { Steps(s: c.state, stale: c.isStale).padding(.horizontal, 4).padding(.top, 4) }
            } compactLeading: {
                Mark(s: c.state).foregroundColor(c.state.mood == .failed ? coral : sky).padding(.leading, 2)
            } compactTrailing: {
                Group {
                    switch c.state.mood {
                    case .going: Text(c.isStale ? "Open" : "\(c.state.at + 1) of \(c.state.steps.count)")
                    case .tap: Text("Install")
                    case .done: Text("Done")
                    case .failed: Text("Failed").foregroundColor(coral)
                    }
                }
                .font(.footnote.weight(.semibold)).monospacedDigit()
            } minimal: { Mark(s: c.state).foregroundColor(c.state.mood == .failed ? coral : sky) }
            .keylineTint(sky)
        }
    }
}

struct Panel: View {
    var s: Trip.ContentState, stale: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text(s.name).font(.headline).foregroundColor(.white).lineLimit(1); Spacer(); Side(s: s, stale: stale) }
            Steps(s: s, stale: stale)
        }
    }
}

/// The step it is on, as a picture.
struct Mark: View {
    var s: Trip.ContentState
    private var image: String {
        switch s.mood {
        case .done: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .tap: return "arrow.down.circle.fill"
        case .going: return ["Download": "arrow.down", "Upload": "arrow.up", "Check": "magnifyingglass", "Sign": "signature", "Install": "iphone"][s.steps.indices.contains(s.at) ? s.steps[s.at] : ""] ?? "gearshape"
        }
    }
    var body: some View { Image(systemName: image).font(.body.weight(.semibold)).accessibilityLabel(s.steps.indices.contains(s.at) ? s.steps[s.at] : "Finished") }
}

/// A real percentage where there is one, otherwise the time that is usually left.
struct Side: View {
    var s: Trip.ContentState, stale: Bool
    var body: some View {
        Group {
            if s.mood == .going, !stale {
                if let p = s.part { Text("\(Int((p * 100).rounded()))%") }
                else { Text(timerInterval: s.from...max(s.from, s.until), countsDown: true).multilineTextAlignment(.trailing).frame(width: 52, alignment: .trailing) }
            } else if s.waiting > 0 { Text("\(s.waiting) more").foregroundColor(soft) }
        }
        .font(.headline).monospacedDigit().foregroundColor(sky)
    }
}

struct Steps: View {
    var s: Trip.ContentState, stale: Bool
    private var words: String? {
        switch s.mood {
        case .tap: return "Open App Installer, then tap Install"
        case .failed: return "It didn't install. Open App Installer to see why"
        case .done: return "Installed"
        case .going: return stale ? "Open App Installer to carry on" : nil
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                ForEach(s.steps.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 5) {
                        bar(i).frame(height: 6).clipShape(Capsule())
                        Text(s.steps[i]).font(.caption2).foregroundColor(i == s.at && s.mood != .done ? .white : soft).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if let words { Text(words).font(.footnote).foregroundColor(s.mood == .failed ? coral : .white) }
        }
    }
    @ViewBuilder private func bar(_ i: Int) -> some View {
        if i < s.at || s.mood == .done { sky }
        else if i > s.at { track }
        else if s.mood == .failed { coral }
        else if s.mood == .tap || stale { sky.opacity(0.6) }
        else if let p = s.part { GeometryReader { g in track.overlay(alignment: .leading) { sky.frame(width: g.size.width * p) } } }
        else {
            ProgressView(timerInterval: s.from...max(s.from, s.until), countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                .progressViewStyle(.linear).tint(sky).scaleEffect(x: 1, y: 2.5).background(track)
        }
    }
}
