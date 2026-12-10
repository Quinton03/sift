import SwiftUI

/// After stop (mockup .proc): three blinking dots and one line, over the whole app. Blocks taps.
struct ProcessingView: View {
    var body: some View {
        VStack(spacing: 20) {
            TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle()
                            .fill(Theme.ink)
                            .frame(width: 6, height: 6)
                            .opacity(RecBlink.opacity(timeline.date, period: 1, delay: Double(i) * 0.15))
                    }
                }
            }
            .frame(height: 6)
            Text(title).typo(.processing).foregroundStyle(Theme.ink2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture {}
        .accessibilityElement(children: .combine)
    }

    /// No summary route = no summary step.
    private var title: String {
        AISettings.route != .none || LaunchArgs.current.seed ? "Writing the summary" : "Saving"
    }
}

/// CSS `@keyframes bl {50% {opacity: .2}}`: 1 -> 0.2 -> 1 over one period, eased.
enum RecBlink {
    static func opacity(_ date: Date, period: Double, delay: Double = 0) -> Double {
        var t = (date.timeIntervalSinceReferenceDate - delay).truncatingRemainder(dividingBy: period) / period
        if t < 0 { t += 1 }
        let p = t < 0.5 ? t * 2 : (1 - t) * 2
        let eased = p * p * (3 - 2 * p)
        return 1 - 0.8 * eased
    }
}
