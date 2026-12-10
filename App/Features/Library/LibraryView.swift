import SwiftUI
import SwiftData
import SiftCore

/// Library home (mockup home()): settings, search, new folder; the folder tree; recent recordings.
/// iPad (split layout): the sidebar column. Rows open their folder in the content column and recordings or
/// Settings in the detail column; the rows on screen there keep a fill.
struct LibraryView: View {
    @Environment(AppState.self) private var app
    @Query(sort: [SortDescriptor(\Folder.sortIndex), SortDescriptor(\Folder.createdAt)]) private var folders: [Folder]
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]
    @State private var searching = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var showsSearch: Bool { searching || app.debugSearch }

    var body: some View {
        let listed = recordings.filter(LibraryStore.isListed)
        let tree = FolderTree(nodes: folders.map(\.node), recordings: listed.map(\.ref))
        let terms = showsSearch ? Search.terms(query) : []
        ScreenScroll {
            NavRow {
                IconButton(.gear, label: "Settings") { app.openSettings() }
            } trailing: {
                IconButton(.search, label: "Search") { toggleSearch() }
                IconButton(.folder, label: "New folder") { app.sheet = .newFolder(parent: nil) }
            }
            Headline("Library")
            if showsSearch { searchField }
            if terms.isEmpty {
                browse(tree: tree, listed: listed)
            } else {
                results(terms: terms, tree: tree, listed: listed)
            }
        }
        .onChange(of: app.searchRequest) { _, _ in openSearch() }
        .onChange(of: app.searchCloseRequest) { _, _ in if showsSearch { toggleSearch() } }
        .onAppear { if app.searchPending { openSearch() } }
    }

    /// Split layout: the content and detail columns this row opens.
    private func isShown(_ route: Route) -> Bool {
        app.isSplit && (app.contentRoute == route || app.detailRoute == route)
    }

    // MARK: - Search field (mockup .srch)

    private var searchField: some View {
        HStack(spacing: 10) {
            IconView(.search, size: 17).foregroundStyle(Theme.mute)
            TextField("", text: $query, prompt: Text("Search transcripts").foregroundStyle(Theme.mute))
                .typo(.search)
                .foregroundStyle(Theme.ink)
                .tint(Theme.ink)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .frame(height: TextStyle.search.size * 1.5)
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.fill))
        .contentShape(Rectangle())
        .onTapGesture { searchFocused = true }
        .padding(.top, -24)
        .padding(.bottom, 40)
    }

    /// Cmd-F: open the field (or keep it) and focus it once the Library is on screen.
    private func openSearch() {
        app.searchPending = false
        searching = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(app.isSplit ? 50 : 400))
            searchFocused = true
        }
    }

    private func toggleSearch() {
        if showsSearch {
            searching = false
            app.debugSearch = false
            query = ""
            searchFocused = false
        } else {
            searching = true
            Task { @MainActor in searchFocused = true }
        }
    }

    // MARK: - Browse

    @ViewBuilder
    private func browse(tree: FolderTree, listed: [Recording]) -> some View {
        let inboxCount = tree.directCount(of: nil)
        let rows = tree.visibleRows(open: app.openFolders)
        let recent = Array(listed.prefix(4))
        let hasFolders = inboxCount > 0 || !rows.isEmpty || isShown(.inbox)
        if hasFolders {
            SectionLabel("Folders")
            if inboxCount > 0 || isShown(.inbox) {
                LibTapRow(onTap: { app.openInbox() }, selected: isShown(.inbox)) {
                    FolderRowLabel(name: "Inbox", colorHex: FolderPalette.fallback, trailing: .count(inboxCount))
                }
            }
            ForEach(rows) { row in treeRow(row, tree: tree) }
        }
        if !recent.isEmpty {
            if hasFolders { LibGap() }
            SectionLabel("Recent")
            let now = Date()
            ForEach(recent, id: \.id) { r in
                let id = r.id
                RecordingRow(r, tree: tree, now: now, selected: isShown(.recording(id))) { app.openRecording(id: id) }
            }
        }
        if !hasFolders && recent.isEmpty {
            EmptyLine("Nothing here yet.")
        }
    }

    private func treeRow(_ row: TreeRow, tree: FolderTree) -> some View {
        let id = row.id
        return LibTapRow(
            onTap: { app.openFolder(id) },
            onLongPress: { app.menu = .folder(id, anchor: $0) },
            toggleName: row.hasChildren ? (row.isOpen ? "Collapse" : "Expand") : nil,
            onToggle: row.hasChildren ? { toggle(id) } : nil,
            selected: isShown(.folder(id))
        ) {
            FolderRowLabel(name: row.node.name, colorHex: tree.effectiveColor(of: id), depth: row.depth,
                           trailing: .count(tree.deepCount(of: id)),
                           twisty: row.hasChildren ? row.isOpen : nil,
                           onTwisty: { toggle(id) })
        }
    }

    private func toggle(_ id: UUID) {
        withAnimation(.easeInOut(duration: 0.2)) {
            if app.openFolders.contains(id) { app.openFolders.remove(id) } else { app.openFolders.insert(id) }
        }
    }

    // MARK: - Search results

    @ViewBuilder
    private func results(terms: [String], tree: FolderTree, listed: [Recording]) -> some View {
        let folderIDs = Search.folders(query, in: tree.pickRows(excluding: nil).map(\.node))
        let matched = listed.filter { Search.matches(terms: terms, foldedText: $0.searchText) }
        let byID = Dictionary(matched.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ranked = Search.recordings(query, in: matched.map(\.searchDoc)).compactMap { byID[$0] }
        if !folderIDs.isEmpty {
            SectionLabel("Folders")
            ForEach(folderIDs, id: \.self) { id in
                LibTapRow(onTap: { app.openFolder(id) }, onLongPress: { app.menu = .folder(id, anchor: $0) },
                          selected: isShown(.folder(id))) {
                    FolderRowLabel(name: tree.node(id)?.name ?? "", colorHex: tree.effectiveColor(of: id),
                                   trailing: .count(tree.deepCount(of: id)))
                }
            }
        }
        if !ranked.isEmpty {
            if !folderIDs.isEmpty { LibGap() }
            SectionLabel("Recordings")
            let now = Date()
            ForEach(ranked, id: \.id) { r in
                let id = r.id
                RecordingRow(r, tree: tree, now: now, selected: isShown(.recording(id))) { app.openRecording(id: id) }
            }
        }
        if folderIDs.isEmpty && ranked.isEmpty {
            EmptyLine("Nothing found.")
        }
    }
}
