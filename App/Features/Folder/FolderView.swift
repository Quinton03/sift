import SwiftUI
import SwiftData
import SiftCore

/// A folder page (mockup folder()): breadcrumb, name, subfolders, recordings. folderID nil = Inbox.
/// iPad (split layout): the content column. No Back button; a sidebar button while the Library column is hidden.
struct FolderView: View {
    let folderID: UUID?
    @Environment(AppState.self) private var app
    @Query(sort: [SortDescriptor(\Folder.sortIndex), SortDescriptor(\Folder.createdAt)]) private var folders: [Folder]
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]

    var body: some View {
        let listed = recordings.filter(LibraryStore.isListed)
        let tree = FolderTree(nodes: folders.map(\.node), recordings: listed.map(\.ref))
        let node = folderID.flatMap { tree.node($0) }
        let ancestors = folderID.map { Array(tree.path(to: $0).dropLast()) } ?? []
        let subs = folderID.map { tree.children(of: $0) } ?? []
        let recs = listed.filter { $0.folder?.id == folderID }
        ScreenScroll {
            NavRow {
                if !app.isSplit {
                    IconButton(.back, label: "Back") { app.goBack() }
                } else if !app.showsSidebar {
                    IconButton(.sidebar, label: "Library") { app.goToLibrary() }
                }
            } trailing: {
                if let folderID {
                    IconButton(.folder, label: "New folder") { app.sheet = .newFolder(parent: folderID) }
                }
            }
            crumb(ancestors, tree: tree)
            Headline(folderID == nil ? "Inbox" : node?.name ?? "", top: 6)
            if !subs.isEmpty {
                SectionLabel("Folders")
                ForEach(subs) { sub in
                    let id = sub.id
                    LibTapRow(onTap: { app.openFolder(id) }, onLongPress: { app.menu = .folder(id, anchor: $0) }) {
                        FolderRowLabel(name: sub.name, colorHex: tree.effectiveColor(of: id), trailing: .count(tree.deepCount(of: id)))
                    }
                }
            }
            if !recs.isEmpty {
                if !subs.isEmpty { LibGap() }
                SectionLabel("Recordings")
                let now = Date()
                ForEach(recs, id: \.id) { r in
                    let id = r.id
                    RecordingRow(r, tree: tree, now: now, selected: app.isSplit && app.detailRoute == .recording(id)) {
                        app.openRecording(id: id)
                    }
                }
            }
            if subs.isEmpty && recs.isEmpty {
                EmptyLine("Nothing here yet.")
            }
        }
        .onChange(of: folderID != nil && node == nil) { _, gone in
            if gone, let folderID { app.path.removeAll { $0 == .folder(folderID) } }
        }
    }

    // MARK: - Breadcrumb (mockup .crumb): 14 mute, gap 7, "/" at .6, wraps

    private func crumb(_ ancestors: [FolderNode], tree: FolderTree) -> some View {
        CrumbFlow(spacing: 7) {
            Button("Library") { app.goToLibrary() }
                .buttonStyle(CrumbButtonStyle())
            ForEach(ancestors) { a in
                Text("/").typo(.crumb).foregroundStyle(Theme.mute).opacity(0.6).lineBox(.crumb)
                    .accessibilityHidden(true)
                Button(a.name) { popTo(a.id, tree: tree) }
                    .buttonStyle(CrumbButtonStyle())
            }
        }
        .padding(.top, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Back to an ancestor: trim the stack if it is there, else rebuild the stack along the folder path.
    private func popTo(_ id: UUID, tree: FolderTree) {
        if let i = app.path.lastIndex(of: .folder(id)) {
            app.path.removeSubrange((i + 1)...)
        } else {
            app.path = tree.path(to: id).map { .folder($0.id) }
        }
    }
}

/// Crumb item: 14 mute text, ink while pressed (mockup .crumb button:active).
private struct CrumbButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .typo(.crumb)
            .lineLimit(1)
            .foregroundStyle(configuration.isPressed ? Theme.ink : Theme.mute)
            .lineBox(.crumb)
            .contentShape(Rectangle())
    }
}

/// Left-aligned wrapping row (CSS flex-wrap) with one gap for both axes, items centered on each line.
/// Shared by the folder and recording breadcrumbs.
struct CrumbFlow: Layout {
    var spacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = lines.map(\.width).max() ?? 0
        let height = lines.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, lines.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for item in line.items {
                subviews[item.index].place(at: CGPoint(x: x, y: y + (line.height - item.size.height) / 2),
                                           proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += line.height + spacing
        }
    }

    private struct Item { let index: Int; let size: CGSize }
    private struct Line { var items: [Item] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width maxWidth: CGFloat, subviews: Subviews) -> [Line] {
        var lines: [Line] = []
        var line = Line()
        for (i, view) in subviews.enumerated() {
            var size = view.sizeThatFits(.unspecified)
            if size.width > maxWidth { size = view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil)) }
            let needed = line.items.isEmpty ? size.width : line.width + spacing + size.width
            if !line.items.isEmpty && needed > maxWidth {
                lines.append(line)
                line = Line()
            }
            line.width = line.items.isEmpty ? size.width : line.width + spacing + size.width
            line.height = max(line.height, size.height)
            line.items.append(Item(index: i, size: size))
        }
        if !line.items.isEmpty { lines.append(line) }
        return lines
    }
}
