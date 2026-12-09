import SwiftUI
import SwiftData
import SiftCore

// Pieces of the recording page: summary tab, transcript tab, dots, check circle, crumb layout.

extension View {
    /// A mockup text box: font, letter spacing and the CSS line height, with the half-leading above the
    /// first line and below the last line (CSS puts it there; SwiftUI does not). lineHeight nil = the
    /// style's, else 1.5 (the mockup body line height every element inherits).
    func noteText(_ s: TextStyle, lineHeight: CGFloat? = nil) -> some View {
        let box = s.size * (lineHeight ?? s.lineHeight ?? 1.5)
        let extra = box - Typo.uiFont(s).lineHeight
        return font(Typo.font(s))
            .tracking(s.size * s.tracking)
            .lineSpacing(max(0, extra))
            .padding(.vertical, extra / 2)
    }
}

// MARK: - Summary

struct RecordingSummaryTab: View {
    let recording: Recording
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    /// nil until the tab appears (refreshed on every appear, e.g. back from Settings).
    @State private var hasKey: Bool?

    var body: some View {
        let summary = (recording.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let points = recording.keyPoints
        let items = recording.actionItems
        VStack(alignment: .leading, spacing: 0) {
            if summary.isEmpty, points.isEmpty, items.isEmpty {
                empty
            } else {
                if !summary.isEmpty {
                    Text(summary).noteText(.lead).foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 48)
                }
                if !points.isEmpty {
                    label("Key points")
                    keyPoints(points).padding(.bottom, 48)
                }
                if !items.isEmpty {
                    label("Action items")
                    todos(items)
                }
            }
        }
        .onAppear { hasKey = Keychain.hasAPIKey }
    }

    /// No summary: dots while one is being written; else the last error and one button.
    @ViewBuilder private var empty: some View {
        if SummaryService.isRunning(recording.id) || recording.status == .finishing {
            NoteDots().padding(.vertical, 8)
        } else {
            VStack(alignment: .leading, spacing: 16) {
                if let error = recording.summaryError, !error.isEmpty {
                    EmptyLine(error)
                }
                if hasKey ?? Keychain.hasAPIKey {
                    Cta("Write summary") {
                        let id = recording.id
                        Task { await SummaryService.run(recordingID: id, app: app) }
                    }
                } else {
                    Cta("Add API key") { app.path.append(.settings) }
                }
            }
        }
    }

    /// Mockup .h: 13/500 mute, 14 below.
    private func label(_ text: String) -> some View {
        Text(text).noteText(.label).foregroundStyle(Theme.mute)
            .padding(.bottom, 14)
            .accessibilityAddTraits(.isHeader)
    }

    /// Mockup .pts: gap 18; number 14 mute tabular, min width 8, padding-top 1; gap 18; text 16.
    private func keyPoints(_ points: [String]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(Array(points.enumerated()), id: \.offset) { i, text in
                HStack(alignment: .top, spacing: 18) {
                    Text(verbatim: String(i + 1)).noteText(.listNum).foregroundStyle(Theme.mute)
                        .frame(minWidth: 8, alignment: .leading)
                        .padding(.top, 1)
                    Text(text).noteText(.list).foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// Mockup .todos: gap 16; 20 pt circle (fill2, done = ink with a paper check); gap 16; text 16.
    private func todos(_ items: [ActionItem]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(items) { item in
                Button { toggle(item.id) } label: {
                    HStack(alignment: .top, spacing: 16) {
                        CheckCircle(done: item.done).padding(.top, 1)
                        Text(item.text).noteText(.list)
                            .foregroundStyle(item.done ? Theme.mute : Theme.ink)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainPressStyle())
                .accessibilityAddTraits(item.done ? .isSelected : [])
            }
        }
    }

    private func toggle(_ id: UUID) {
        var items = recording.actionItems
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].done.toggle()
        withAnimation(.easeOut(duration: 0.15)) { recording.actionItems = items }
        try? context.save()
    }
}

/// No press effect (the mockup todo has none).
private struct PlainPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// Mockup .ck: 20 pt circle, fill2; done = ink with a 7 x 3.5 paper L (stroke 1.6) turned -45 degrees.
private struct CheckCircle: View {
    let done: Bool

    var body: some View {
        ZStack {
            Circle().fill(done ? Theme.ink : Theme.fill2)
            if done {
                CheckL()
                    .stroke(Theme.paper, style: StrokeStyle(lineWidth: 1.6, lineCap: .butt, lineJoin: .miter))
                    .frame(width: 7, height: 3.5)
                    .offset(x: 0.5, y: -1)
                    .rotationEffect(.degrees(-45))
            }
        }
        .frame(width: 20, height: 20)
        .animation(.easeOut(duration: 0.15), value: done)
    }

    /// Left and bottom borders of a 7 x 3.5 box (CSS border-box: the stroke sits inside the box).
    private struct CheckL: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.minX + 0.8, y: r.minY))
            p.addLine(to: CGPoint(x: r.minX + 0.8, y: r.maxY - 0.8))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 0.8))
            return p
        }
    }
}

// MARK: - Transcript

struct RecordingTranscriptTab: View {
    let recording: Recording
    let segments: [Segment]
    let player: Player
    @Environment(AppState.self) private var app
    @State private var failed = false

    var body: some View {
        if segments.isEmpty {
            if RecordingJobs.shared.transcribing.contains(recording.id) || recording.status == .finishing {
                NoteDots().padding(.vertical, 8)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    if failed { EmptyLine("Transcription failed") }
                    Cta("Transcribe") { transcribe() }
                }
            }
        } else {
            TranscriptList(segments: segments, player: player, duration: recording.duration)
        }
    }

    private func transcribe() {
        let id = recording.id
        let jobs = RecordingJobs.shared
        guard !jobs.transcribing.contains(id) else { return }
        failed = false
        jobs.transcribing.insert(id)
        Task {
            let ok = await FileTranscriber.transcribe(recordingID: id, app: app)
            jobs.transcribing.remove(id)
            failed = !ok
        }
    }
}

/// Mockup .trs/.tr: gap 28; 48 pt stamp column (13 mute tabular, padding-top 1) + text 16.
/// While playing, every row except the current one is ink2.
private struct TranscriptList: View {
    let segments: [Segment]
    let player: Player
    let duration: Double

    var body: some View {
        let playing = player.isPlaying
        let current = player.currentIndex
        LazyVStack(alignment: .leading, spacing: 28) {
            ForEach(segments.indices, id: \.self) { i in
                TranscriptRow(segment: segments[i], dim: playing && i != current) {
                    player.seek(to: segments[i].start, duration: duration > 0 ? duration : nil)
                    player.play()
                }
            }
        }
    }
}

private struct TranscriptRow: View {
    let segment: Segment
    let dim: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 0) {
                Text(Format.stamp(segment.start)).noteText(.stamp).foregroundStyle(Theme.mute)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.top, 1)
                    .frame(width: 48, alignment: .leading)
                Text(segment.text).noteText(.list)
                    .foregroundStyle(dim ? Theme.ink2 : Theme.ink)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressRowStyle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Dots

/// Three 6 pt ink dots, gap 6, blinking to .2 (mockup .proc .ln, keyframes bl, 1 s, delays .15 / .3).
private struct NoteDots: View {
    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(Theme.ink)
                        .frame(width: 6, height: 6)
                        .opacity(Self.opacity(at: t - Double(i) * 0.15))
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Working")
    }

    /// 1 -> .2 at half the cycle -> 1, eased.
    static func opacity(at t: Double) -> Double {
        var p = t.truncatingRemainder(dividingBy: 1)
        if p < 0 { p += 1 }
        let x = p < 0.5 ? p / 0.5 : (1 - p) / 0.5
        let eased = x * x * (3 - 2 * x)
        return 1 - 0.8 * eased
    }
}

// MARK: - Crumb layout

/// Left-to-right items that wrap (CSS flex-wrap), each row centered on its tallest item.
struct CrumbFlow: Layout {
    var spacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height }
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(width: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for (index, size) in zip(row.indices, row.sizes) {
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height
        }
    }

    private struct Row {
        var indices: [Int] = []
        var sizes: [CGSize] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for (i, view) in subviews.enumerated() {
            var size = view.sizeThatFits(.unspecified)
            if size.width > maxWidth {
                size = view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            }
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if !row.indices.isEmpty, needed > maxWidth {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(i)
            row.sizes.append(size)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}
