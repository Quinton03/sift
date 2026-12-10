import SwiftUI
import SwiftData
import UIKit
import SiftCore

/// One recording (mockup note()): nav, folder crumb, editable title, Summary / Transcript tabs, player.
struct RecordingView: View {
    let recordingID: UUID

    @Environment(AppState.self) private var app
    @Query private var matches: [Recording]
    @State private var player = Player()
    @State private var tab: NoteTab = .summary
    @State private var bars: [Double] = Array(repeating: 0.18, count: PlayerBar.barCount)
    @State private var segments: [Segment] = []
    @State private var didSetup = false

    enum NoteTab: Hashable { case summary, transcript }

    init(recordingID: UUID) {
        self.recordingID = recordingID
        let id = recordingID
        _matches = Query(filter: #Predicate<Recording> { $0.id == id })
    }

    /// nil once deleted.
    private var recording: Recording? {
        guard let r = matches.first, !r.isDeleted, r.modelContext != nil else { return nil }
        return r
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if let rec = recording {
                ScreenScroll {
                    NavRow {
                        // iPad split layout: the page fills the detail column; no Back.
                        if !app.isSplit {
                            IconButton(.back, label: "Back") { pop() }
                        }
                    } trailing: {
                        IconButton(.more, label: "More") { app.menu = .recording(recordingID) }
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                                app.moreButtonFrame = $0
                            }
                    }
                    RecordingCrumb(recording: rec) { app.sheet = .moveRecording(recordingID) }
                        .padding(.top, 20)
                    RecordingTitleField(recording: rec)
                        .padding(.top, 6)
                        .padding(.bottom, 34)
                    tabs
                        .padding(.horizontal, -14)
                        .padding(.bottom, 36)
                    switch tab {
                    case .summary:
                        RecordingSummaryTab(recording: rec)
                    case .transcript:
                        RecordingTranscriptTab(recording: rec, segments: segments, player: player)
                    }
                }
                PlayerBar(player: player, bars: bars, duration: rec.duration > 0 ? rec.duration : player.fileDuration)
            } else {
                Theme.paper.ignoresSafeArea()
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear(perform: setup)
        .onDisappear { player.stop() }
        .onChange(of: recording == nil) { _, gone in
            if gone {
                player.stop()
                popIfShowing()
            }
        }
        .onChange(of: recording?.segmentsData) { _, _ in
            segments = recording?.segments ?? []
            player.setSegments(segments)
        }
        .onChange(of: recording?.levelsData) { _, _ in
            bars = PlayerBar.bars(for: recording?.levels ?? [])
        }
        .onChange(of: recording?.audioFileName) { _, _ in
            loadAudio()
        }
        .onChange(of: recording?.audio?.byteCount) { _, _ in
            loadAudio() // the synced audio can arrive after the row
        }
    }

    // MARK: - Tabs (mockup .tabs: gap 6, margin 0 -14 36; pill 7/14, radius 18, 15/500)

    private var tabs: some View {
        HStack(spacing: 6) {
            tabButton("Summary", .summary)
            tabButton("Transcript", .transcript)
        }
        .animation(.easeOut(duration: 0.15), value: tab)
    }

    private func tabButton(_ title: String, _ value: NoteTab) -> some View {
        let on = tab == value
        return Button { tab = value } label: {
            Text(title).noteText(.tab)
                .foregroundStyle(on ? Theme.ink : Theme.mute)
                .padding(.vertical, 7)
                .padding(.horizontal, 14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.fill).opacity(on ? 1 : 0))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: - Lifecycle

    private func loadAudio() {
        player.load(url: recording.flatMap { AudioSync.ensureLocal($0) })
    }

    private func setup() {
        guard let rec = recording else {
            popIfShowing()
            return
        }
        loadAudio()
        segments = rec.segments
        player.setSegments(segments)
        bars = PlayerBar.bars(for: rec.levels)
        guard !didSetup else { return }
        didSetup = true
        if app.debugTab == "transcript" {
            tab = .transcript
            #if DEBUG
            player.demo(time: 31, playing: true)
            #endif
        }
    }

    private func pop() {
        player.stop()
        if !app.path.isEmpty { app.path.removeLast() }
    }

    /// Deleted (or never found): leave the page, unless something else already did.
    private func popIfShowing() {
        if app.path.last == .recording(recordingID) { app.path.removeLast() }
    }
}

// MARK: - Crumb

/// Mockup .crumb: 7 pt dot in the folder color, then the folder path with "/" (opacity .6). 14 mute, gap 7.
/// Inbox when the recording has no folder. Tap = Move.
private struct RecordingCrumb: View {
    let recording: Recording
    let action: () -> Void

    var body: some View {
        let path = Self.path(of: recording.folder)
        Button(action: action) {
            CrumbFlow(spacing: 7) {
                Circle().fill(Theme.folder(path.color)).frame(width: 7, height: 7)
                ForEach(Array(path.names.enumerated()), id: \.offset) { i, name in
                    if i > 0 {
                        Text(verbatim: "/").noteText(.crumb).opacity(0.6)
                    }
                    Text(name).noteText(.crumb)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(CrumbStyle())
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(path.names.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }

    /// Folder names from the top level down, and the effective color (nil = Inbox gray).
    static func path(of folder: Folder?) -> (names: [String], color: String?) {
        guard let folder else { return (["Inbox"], nil) }
        var chain: [Folder] = []
        var seen = Set<UUID>()
        var next: Folder? = folder
        while let f = next, !seen.contains(f.id) {
            chain.append(f)
            seen.insert(f.id)
            next = f.parent
        }
        let tree = FolderTree(nodes: chain.map(\.node))
        let names = tree.path(to: folder.id).map(\.name)
        return (names.isEmpty ? [folder.name] : names, tree.effectiveColor(of: folder.id))
    }
}

/// .crumb button:active{color:ink}
private struct CrumbStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(configuration.isPressed ? Theme.ink : Theme.mute)
    }
}

// MARK: - Title

/// Mockup .ntitle: 30/600, -0.03em, line height 1.15, editable in place. Commits on return or focus loss.
private struct RecordingTitleField: View {
    let recording: Recording

    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $draft, axis: .vertical)
            .textFieldStyle(.plain)
            .noteText(.noteTitle)
            .foregroundStyle(Theme.ink)
            .focused($focused)
            .submitLabel(.done)
            .textInputAutocapitalization(.sentences)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("Title")
            .onAppear {
                draft = recording.title
                checkRename()
            }
            .onChange(of: recording.title) { _, title in
                if !focused { draft = title }
            }
            .onChange(of: draft) { _, text in
                // Return ends editing (a vertical TextField would insert a new line).
                if text.contains("\n") {
                    draft = text.replacingOccurrences(of: "\n", with: " ")
                    focused = false
                }
            }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { commit() }
            }
            .onChange(of: app.renameRecordingID) { _, _ in checkRename() }
            .onSubmit(commit)
            .onDisappear(perform: commit)
    }

    /// The menu's Rename: focus the title and select it.
    private func checkRename() {
        guard app.renameRecordingID == recording.id else { return }
        app.renameRecordingID = nil
        focused = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
        }
    }

    private func commit() {
        guard recording.modelContext != nil, !recording.isDeleted else { return }
        let text = draft.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            draft = recording.title
            return
        }
        guard text != recording.title else { return }
        recording.title = text
        recording.titleEdited = true
        recording.refreshSearchText()
        try? context.save()
    }
}
