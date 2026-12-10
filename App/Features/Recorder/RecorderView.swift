import SwiftUI
import SiftCore

/// The live recorder (mockup .rec). Always dark. Padding 54/28/44 from the screen edges.
struct RecorderView: View {
    let model: RecorderModel
    @Environment(AppState.self) private var app
    @State private var armed: Armed?
    @State private var disarm: Task<Void, Never>?

    enum Armed { case close, trash }

    var body: some View {
        VStack(spacing: 0) {
            top
            if let blocker = model.blocker {
                blocked(blocker)
            } else {
                RecorderTimer(model: model).padding(.top, 56)
                RecorderWave(model: model).padding(.top, 30)
                RecorderLiveText(model: model).padding(.top, 24)
                controls.padding(.top, 28)
            }
        }
        .padding(EdgeInsets(top: 54, leading: 28, bottom: 44, trailing: 28))
        // Wide windows (iPad): a centered column; the dark background still fills the window.
        .frame(maxWidth: Metrics.recorderWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Rec.bg)
        .ignoresSafeArea()
    }

    // MARK: top row

    private var top: some View {
        HStack(spacing: 0) {
            IconButton(.x, label: armed == .close ? "Discard recording" : "Close",
                       tint: armed == .close ? Theme.rec : Theme.Rec.text, pressed: Theme.Rec.pressed) {
                destructiveTap(.close)
            }
            Spacer(minLength: 8)
            destination
            Spacer(minLength: 8)
            Color.clear.frame(width: 40, height: 40)
        }
        .frame(height: 40)
        .padding(.horizontal, -10)
    }

    private var destination: some View {
        let folder = RecordingLookup.folder(model.folderID, in: app.context)
        return Button {
            app.sheet = .recorderDestination
        } label: {
            HStack(spacing: 8) {
                Circle().fill(folder == nil ? Theme.Rec.inboxDot : Self.color(of: folder)).frame(width: 7, height: 7)
                Text(folder?.name ?? "Inbox").typo(.chip).foregroundStyle(Theme.Rec.chipText).lineLimit(1)
            }
            .frame(height: 21)
            .padding(.vertical, 7)
            .padding(.horizontal, 14)
            .background(Capsule().fill(Theme.Rec.chip))
            .contentShape(Capsule())
        }
        .buttonStyle(PressRowStyle())
        .accessibilityLabel("Folder, \(folder?.name ?? "Inbox")")
    }

    /// Only top-level folders carry a color; subfolders inherit it.
    private static func color(of folder: Folder?) -> Color {
        var f = folder
        while let current = f, current.colorHex == nil { f = current.parent }
        return Theme.folder(f?.colorHex)
    }

    // MARK: controls

    private var controls: some View {
        HStack(spacing: 0) {
            sideButton(model.phase == .paused ? .play : .pause, label: model.phase == .paused ? "Resume" : "Pause",
                       tint: Theme.Rec.text) {
                model.togglePause()
            }
            .disabled(!model.isActive)
            Spacer(minLength: 0)
            Button(action: model.stop) {
                Circle().fill(Theme.Rec.text).frame(width: 80, height: 80)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.rec).frame(width: 24, height: 24))
                    .contentShape(Circle())
            }
            .buttonStyle(ScaleStyle(scale: 0.95))
            .accessibilityLabel("Stop")
            Spacer(minLength: 0)
            sideButton(.trash, label: armed == .trash ? "Discard recording" : "Discard",
                       tint: armed == .trash ? Theme.rec : Theme.Rec.text) {
                destructiveTap(.trash)
            }
        }
        .frame(height: 80)
    }

    private func sideButton(_ icon: Icon, label: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            IconView(icon, size: 18).foregroundStyle(tint)
                .frame(width: 56, height: 56)
                .background(Circle().fill(Theme.Rec.chip))
                .contentShape(Circle())
        }
        .buttonStyle(ScaleStyle())
        .accessibilityLabel(label)
    }

    /// Close and trash lose audio, so a live recording needs a second tap within 3 s (the icon turns red).
    private func destructiveTap(_ kind: Armed) {
        guard model.isActive, !model.demo else {
            model.discard()
            return
        }
        disarm?.cancel()
        if armed == kind {
            armed = nil
            model.discard()
            return
        }
        armed = kind
        disarm = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            armed = nil
        }
    }

    // MARK: blocked (no microphone, no storage, failed start)

    private func blocked(_ blocker: RecorderModel.Blocker) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            IconView(.mic, size: 44).foregroundStyle(Theme.Rec.text)
            Spacer(minLength: 0)
            Group {
                switch blocker {
                case .microphone:
                    Cta("Allow microphone") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                case .storage:
                    Cta("Not enough storage") { model.close() }
                case .failed:
                    Cta("Try again") { model.start() }
                }
            }
            .environment(\.colorScheme, .dark)
        }
    }
}

// MARK: parts (separate views so each one only redraws for what it reads)

private struct RecorderTimer: View {
    let model: RecorderModel

    var body: some View {
        let running = model.phase == .recording
        HStack(alignment: .center, spacing: 18) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !running)) { timeline in
                Circle()
                    .fill(running ? Theme.rec : Theme.Rec.pausedDot)
                    .frame(width: 10, height: 10)
                    .opacity(running ? RecBlink.opacity(timeline.date, period: 1.4) : 1)
            }
            .frame(width: 10, height: 10)
            .padding(.top, 6)
            Text(Format.timer(model.elapsed))
                .typo(.timer)
                .foregroundStyle(Theme.Rec.text)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                // CSS line-height 1: trim Inter's taller natural line box to 84 pt.
                // (A fixed 84 pt frame made the scale factor shrink the digits to about 80%.)
                .lineBox(.timer)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct RecorderWave: View {
    let model: RecorderModel

    var body: some View {
        let heights = barHeights
        Canvas { ctx, size in
            let n = heights.count
            guard n > 1 else { return }
            let step = (size.width - 2) / CGFloat(n - 1)
            for i in 0..<n {
                let h = min(size.height, heights[i])
                let rect = CGRect(x: CGFloat(i) * step, y: (size.height - h) / 2, width: 2, height: h)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(Theme.Rec.text.opacity(i >= RecorderModel.liveBars ? 0.2 : 1)))
            }
        }
        .frame(height: 40)
        .accessibilityHidden(true)
    }

    private var barHeights: [CGFloat] {
        let n = RecorderModel.waveBars
        if model.demo { return model.demoBars.count == n ? model.demoBars : Array(repeating: 2, count: n) }
        guard model.phase == .recording else { return Array(repeating: 2, count: n) }
        let levels = model.recentLevels
        let live = RecorderModel.liveBars
        return (0..<n).map { i in
            guard i < live else { return 2 }
            let k = levels.count - live + i
            guard k >= 0 else { return 2 }
            return max(2, (CGFloat(levels[k]) / 255 * 40).rounded())
        }
    }
}

private struct RecorderLiveText: View {
    let model: RecorderModel

    var body: some View {
        Text(attributed)
            .typo(.live)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .clipped()
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.5),
                                       .init(color: .black, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .accessibilityLabel(model.finalizedText)
    }

    /// Earlier sentences dim, the current sentence bright (mockup .old).
    private var attributed: AttributedString {
        var full = model.finalizedText
        if !model.volatileText.isEmpty { full += (full.isEmpty ? "" : " ") + model.volatileText }
        full = Self.tail(full, max: 600)
        let split = Self.lastSentenceStart(full)
        var old = AttributedString(String(full[..<split]))
        old.foregroundColor = Theme.Rec.old
        var now = AttributedString(String(full[split...]))
        now.foregroundColor = Theme.Rec.text
        return old + now
    }

    /// The last `max` characters, cut at a word boundary.
    private static func tail(_ s: String, max: Int) -> String {
        guard s.count > max else { return s }
        let end = s.suffix(max)
        guard let space = end.firstIndex(where: \.isWhitespace) else { return String(end) }
        return String(end[end.index(after: space)...])
    }

    /// Where the last sentence starts (after ". ", "? ", "! ", with an optional closing quote or bracket).
    static func lastSentenceStart(_ s: String) -> String.Index {
        let chars = Array(s)
        var i = chars.count - 1
        while i > 0 {
            guard chars[i].isWhitespace else {
                i -= 1
                continue
            }
            var j = i - 1
            while j >= 0, chars[j].isWhitespace { j -= 1 }
            var k = j
            if k >= 0, "\"')]\u{201D}\u{2019}".contains(chars[k]) { k -= 1 }
            if k >= 0, ".?!".contains(chars[k]), i + 1 < chars.count {
                return s.index(s.startIndex, offsetBy: i + 1)
            }
            i = j
        }
        return s.startIndex
    }
}
