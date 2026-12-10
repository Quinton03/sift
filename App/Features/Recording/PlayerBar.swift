import SwiftUI
import SiftCore

/// Bottom player (mockup .pdock + .player): fade, then a fill card with the play button, the waveform
/// and the time. Sits over the page, under the home indicator area.
struct PlayerBar: View {
    let player: Player
    /// 46 bar heights, 0...1.
    let bars: [Double]
    /// Seconds.
    let duration: Double

    static let barCount = 46

    var body: some View {
        ZStack(alignment: .bottom) {
            FadeDock(height: 150, solidFrom: 0.72)
            HStack(spacing: 14) {
                PlayButton(player: player)
                HStack(spacing: 12) {
                    PlayerWaveform(player: player, bars: bars, duration: duration)
                    PlayerTime(player: player, duration: duration)
                }
            }
            .padding(.top, 12).padding(.bottom, 12).padding(.leading, 12).padding(.trailing, 18)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Theme.fill))
            // Wide windows (iPad): as wide as the reading column, centered.
            .frame(maxWidth: Metrics.readingWidth - 28)
            .padding(.horizontal, 14)
            .padding(.bottom, 30)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea(edges: .bottom)
    }

    /// Bar heights from the saved levels (one per 0.1 s). Lowest bar 18% like the mockup.
    static func bars(for levels: [UInt8]) -> [Double] {
        Waveform.bars(levels, count: barCount).map { max(0.18, min(1, $0)) }
    }
}

/// 44 pt ink circle, 14 pt paper play/pause icon (mockup .pp).
private struct PlayButton: View {
    let player: Player

    var body: some View {
        Button { player.toggle() } label: {
            Group {
                if player.isPlaying {
                    IconView(.pause, size: 14)
                } else {
                    // .pp svg{margin-left:2px}: the play triangle sits a little right of center.
                    IconView(.play, size: 14).padding(.leading, 2)
                }
            }
            .foregroundStyle(Theme.paper)
            .frame(width: 44, height: 44)
            .background(Circle().fill(Theme.ink))
            .contentShape(Circle())
        }
        .buttonStyle(ScaleStyle())
        .disabled(!player.canPlay)
        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
    }
}

/// 46 bars, gap 2, 26 high, radius 1. Played bars ink, the rest mute at .45. Tap or drag to seek.
private struct PlayerWaveform: View {
    let player: Player
    let bars: [Double]
    let duration: Double

    var body: some View {
        let played = Int((player.progress(duration: duration) * Double(bars.count)).rounded())
        HStack(spacing: 2) {
            ForEach(bars.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(i < played ? Theme.ink : Theme.mute.opacity(0.45))
                    .frame(maxWidth: .infinity)
                    .frame(height: max(1, bars[i] * 26))
            }
        }
        .frame(height: 26)
        .frame(maxWidth: .infinity)
        // A taller touch area than the bars (still inside the 44 pt row).
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .overlay {
            GeometryReader { geo in
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in seek(x: value.location.x, width: geo.size.width) }
                            .onEnded { value in seek(x: value.location.x, width: geo.size.width) }
                    )
            }
        }
        .padding(.vertical, -9)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue(Format.duration(player.currentTime))
        .accessibilityAdjustableAction { direction in
            let step = max(5, duration / 20)
            switch direction {
            case .increment: player.seek(to: player.currentTime + step, duration: duration)
            case .decrement: player.seek(to: player.currentTime - step, duration: duration)
            @unknown default: break
            }
        }
    }

    private func seek(x: CGFloat, width: CGFloat) {
        guard width > 0, duration > 0 else { return }
        let fraction = min(1, max(0, x / width))
        player.seek(to: fraction * duration, duration: duration)
    }
}

/// 13 ink2 tabular: the length when idle at 0, else the current time.
private struct PlayerTime: View {
    let player: Player
    let duration: Double

    var body: some View {
        Text(Format.duration(player.hasPosition ? player.currentTime : duration))
            .noteText(.playerTime)
            .foregroundStyle(Theme.ink2)
            .lineLimit(1)
            .fixedSize()
    }
}
