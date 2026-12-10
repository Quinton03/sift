import SwiftUI
import UIKit
import SiftCore

// Library rows shared by the Library, Folder and Move screens (mockup .row, .d1/.d2, .rt).


/// One folder row. depth 0 = top-level style (46 high, 10 pt square swatch, 17/500 ink).
/// depth >= 1 = 40 high, 24 pt indent per level, 6 pt dot, 16/400 ink2.
/// The twisty hangs in the left margin: its 14 pt box ends 8 pt before the swatch (mockup .tw margins -22/-6).
struct FolderRowLabel: View {
    enum Trailing: Equatable { case none, count(Int), check }

    let name: String
    let colorHex: String
    var depth: Int = 0
    var trailing: Trailing = .none
    var selected = false
    /// nil = no twisty. Otherwise the open state.
    var twisty: Bool? = nil
    var onTwisty: (() -> Void)? = nil

    /// Width of the tap zone left of the swatch (the twisty sits at its right end).
    private static let zone: CGFloat = 36

    private var style: TextStyle {
        var s: TextStyle = depth == 0 ? .rowName : .subName
        if selected { s.weight = 600 }
        return s
    }

    var body: some View {
        let top = depth == 0
        HStack(spacing: 0) {
            twistyZone
            Swatch(color: Theme.folder(colorHex), size: top ? 10 : 6, radius: top ? 3 : nil)
            Text(name)
                .typo(style)
                .foregroundStyle(top || selected ? Theme.ink : Theme.ink2)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 14)
            trailingView
        }
        .frame(height: top ? 46 : 40)
        .contentShape(Rectangle())
        .padding(.leading, CGFloat(depth) * 24 - Self.zone)
    }

    @ViewBuilder private var twistyZone: some View {
        if let open = twisty {
            IconView(.tw, size: 8)
                .foregroundStyle(Theme.mute)
                .rotationEffect(.degrees(open ? 90 : 0))
                .animation(.easeInOut(duration: 0.2), value: open)
                .frame(width: 14, height: 14)
                .padding(.trailing, 8)
                .frame(width: Self.zone, alignment: .trailing)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { onTwisty?() }
                .accessibilityHidden(true)
        } else {
            Color.clear.frame(width: Self.zone)
        }
    }

    @ViewBuilder private var trailingView: some View {
        switch trailing {
        case .none:
            EmptyView()
        case .count(let n):
            Text(n > 0 ? "\(n)" : "")
                .typo(.meta)
                .foregroundStyle(Theme.mute)
                .padding(.leading, 14)
        case .check:
            IconView(.check, size: 18)
                .foregroundStyle(Theme.ink)
                .padding(.leading, 14)
        }
    }
}

/// A row with tap, long press (haptic, global frame for the pop menu) and the .45 press fade.
/// The content defines its own hit shape (FolderRowLabel reaches into the left margin).
struct LibTapRow<Content: View>: View {
    let onTap: () -> Void
    let onLongPress: ((CGRect) -> Void)?
    /// VoiceOver action for the twisty ("Expand" / "Collapse").
    let toggleName: String?
    let onToggle: (() -> Void)?
    /// iPad columns: the row on screen in the next column keeps a fill.
    let selected: Bool
    let content: Content

    init(onTap: @escaping () -> Void, onLongPress: ((CGRect) -> Void)? = nil, toggleName: String? = nil,
         onToggle: (() -> Void)? = nil, selected: Bool = false, @ViewBuilder content: () -> Content) {
        self.onTap = onTap; self.onLongPress = onLongPress; self.toggleName = toggleName
        self.onToggle = onToggle; self.selected = selected; self.content = content()
    }

    @State private var pressed = false
    @State private var frame: CGRect = .zero

    var body: some View {
        content
            .opacity(pressed ? 0.45 : 1)
            .animation(.easeOut(duration: 0.15), value: pressed)
            .rowFill(selected: selected)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .onTapGesture(perform: onTap)
            .onLongPressGesture(minimumDuration: 0.45, perform: {
                guard let onLongPress else { return }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                onLongPress(frame)
            }, onPressingChanged: { pressed = $0 })
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { onTap() }
            .accessibilityActions {
                if let onLongPress { Button("Options") { onLongPress(frame) } }
                if let onToggle, let toggleName { Button(toggleName, action: onToggle) }
            }
    }
}

/// A recording row (mockup noteRow / .rt): title + day on the first line, folder path with a 6 pt dot below.
struct RecordingRow: View {
    let title: String
    let date: String
    let path: String
    let colorHex: String
    /// iPad columns: the recording open in the detail column keeps a fill.
    var selected = false
    let action: () -> Void

    init(title: String, date: String, path: String, colorHex: String, selected: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.date = date; self.path = path; self.colorHex = colorHex; self.selected = selected
        self.action = action
    }

    /// Reads the model once (no live model reference is kept in the row).
    init(_ recording: Recording, tree: FolderTree, now: Date = .now, selected: Bool = false, action: @escaping () -> Void) {
        let folderID = recording.folder?.id
        self.init(title: recording.title,
                  date: Format.dayLabel(recording.createdAt, now: now),
                  path: tree.pathLabel(of: folderID),
                  colorHex: folderID == nil ? FolderPalette.fallback : tree.effectiveColor(of: folderID),
                  selected: selected,
                  action: action)
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(title)
                        .typo(.rowName)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .lineBox(.rowName)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(date)
                        .typo(.meta)
                        .foregroundStyle(Theme.mute)
                        .lineLimit(1)
                        .fixedSize()
                        .lineBox(.meta)
                }
                HStack(spacing: 7) {
                    Swatch(color: Theme.folder(colorHex), size: 6)
                    Text(path)
                        .typo(.path)
                        .foregroundStyle(Theme.mute)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .lineBox(.path)
            }
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(PressRowStyle())
        .rowFill(selected: selected)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The 52 pt gap between sections (mockup .gap).
struct LibGap: View {
    var body: some View { Color.clear.frame(height: 52) }
}
