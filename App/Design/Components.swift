import SwiftUI

// Shared building blocks. Rules: no lines, borders, dividers, shadows or glow. No subtext.

/// 40 x 40 icon button with a round pressed fill (mockup .ib).
struct IconButton: View {
    let icon: Icon
    let label: String
    var tint: Color = Theme.ink
    var pressed: Color = Theme.fill
    var iconSize: CGFloat = 20
    let action: () -> Void

    init(_ icon: Icon, label: String, tint: Color = Theme.ink, pressed: Color = Theme.fill, iconSize: CGFloat = 20, action: @escaping () -> Void) {
        self.icon = icon; self.label = label; self.tint = tint; self.pressed = pressed; self.iconSize = iconSize; self.action = action
    }

    var body: some View {
        Button(action: action) { IconView(icon, size: iconSize).foregroundStyle(tint) }
            .buttonStyle(IconButtonStyle(pressed: pressed))
            .accessibilityLabel(label)
    }
}

struct IconButtonStyle: ButtonStyle {
    var pressed: Color = Theme.fill
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 40, height: 40)
            .background(Circle().fill(configuration.isPressed ? pressed : .clear))
            .hoverFill(Circle(), color: pressed)
            .contentShape(Circle())
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

// MARK: - Pointer hover (iPad trackpad or mouse). A flat fill or a dim, never the system lift (it adds a shadow).

/// A flat fill behind the view while the pointer is over it. `selected` keeps the fill on (iPad column lists).
struct HoverFill<S: Shape>: ViewModifier {
    let shape: S
    var color: Color = Theme.fill
    var outset: CGFloat = 0
    var selected = false
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background {
                shape.fill(color)
                    .padding(.horizontal, -outset)
                    .opacity(selected || hovering ? 1 : 0)
                    .animation(.easeOut(duration: 0.12), value: hovering)
            }
            .onHover { hovering = $0 }
            .hoverEffectDisabled()
    }
}

/// Dims the view a little while the pointer is over it (ink buttons, where a fill would not show).
struct HoverDim: ViewModifier {
    @State private var hovering = false
    func body(content: Content) -> some View {
        content
            .opacity(hovering ? 0.86 : 1)
            .animation(.easeOut(duration: 0.12), value: hovering)
            .onHover { hovering = $0 }
            .hoverEffectDisabled()
    }
}

extension View {
    func hoverFill<S: Shape>(_ shape: S, color: Color = Theme.fill, outset: CGFloat = 0, selected: Bool = false) -> some View {
        modifier(HoverFill(shape: shape, color: color, outset: outset, selected: selected))
    }

    /// List rows: a rounded fill that reaches 14 pt past the text on both sides.
    func rowFill(selected: Bool = false) -> some View {
        hoverFill(RoundedRectangle(cornerRadius: 14, style: .continuous), outset: 14, selected: selected)
    }

    func hoverDim() -> some View { modifier(HoverDim()) }
}

/// Rows fade to .45 when pressed (mockup .row:active).
struct PressRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.45 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Scale on press (record and stop buttons).
struct ScaleStyle: ButtonStyle {
    var scale: CGFloat = 0.94
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Folder color mark. Top-level rows: 10 pt rounded square (radius 3). Nested rows and paths: 6 pt dot.
struct Swatch: View {
    let color: Color
    var size: CGFloat = 6
    var radius: CGFloat? = nil
    var body: some View {
        RoundedRectangle(cornerRadius: radius ?? size / 2, style: .continuous)
            .fill(color)
            .frame(width: size, height: size)
    }
}

/// 13/500 mute label above a list ("Folders", "Recent", "Key points").
struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).typo(.section).foregroundStyle(Theme.mute)
            .lineBox(.section)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 10)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The 40 pt nav row (mockup .nav), with -10 side margins so icons line up with the 28 pt text edge.
struct NavRow<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 0) {
            leading
            Spacer(minLength: 0)
            HStack(spacing: 0) { trailing }
        }
        .frame(height: Metrics.navHeight)
        .padding(.horizontal, -10)
    }
}

/// Screen scaffold: paper background, 28 pt sides, 160 pt bottom room for the dock / player.
/// Wide windows (iPad): the text column stops at Metrics.readingWidth and centers.
struct ScreenScroll<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, Metrics.side)
                .padding(.bottom, Metrics.bottom)
                .frame(maxWidth: Metrics.readingWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// h1 (34/600). Margins 28 top, 44 bottom (pass a smaller top after a breadcrumb).
struct Headline: View {
    let text: String
    var top: CGFloat = 28
    init(_ text: String, top: CGFloat = 28) { self.text = text; self.top = top }
    var body: some View {
        Text(text).typo(.h1).foregroundStyle(Theme.ink)
            .lineBox(.h1)
            .padding(.top, top).padding(.bottom, 44)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// "Nothing here yet." style.
struct EmptyLine: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).typo(.empty).foregroundStyle(Theme.mute).lineBox(.empty).padding(.vertical, 8)
    }
}

/// Bottom gradient that fades content out under the record button / player (mockup .dock / .pdock).
struct FadeDock: View {
    var height: CGFloat = 130
    var solidFrom: CGFloat = 0.6
    var body: some View {
        LinearGradient(stops: [
            .init(color: Theme.paper.opacity(0), location: 0),
            .init(color: Theme.paper, location: 1 - solidFrom),
            .init(color: Theme.paper, location: 1),
        ], startPoint: .top, endPoint: .bottom)
        .frame(height: height)
        .allowsHitTesting(false)
    }
}

/// 66 pt ink circle with an 18 pt red dot.
struct RecordButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Circle().fill(Theme.ink).frame(width: 66, height: 66)
                .overlay(Circle().fill(Theme.rec).frame(width: 18, height: 18))
        }
        .buttonStyle(ScaleStyle())
        .hoverDim()
        .accessibilityLabel("Record")
    }
}

/// Full-width pill button. 54 high, 16/500.
struct Cta: View {
    enum Kind { case primary, secondary, destructive }
    let title: String
    var kind: Kind = .primary
    let action: () -> Void
    init(_ title: String, kind: Kind = .primary, action: @escaping () -> Void) { self.title = title; self.kind = kind; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(title).typo(.cta)
                .foregroundStyle(kind == .secondary ? Theme.ink : Theme.paper)
                .frame(maxWidth: .infinity).frame(height: 54)
                .background(Capsule().fill(kind == .primary ? Theme.ink : kind == .secondary ? Theme.fill : Theme.rec))
                .contentShape(Capsule())
        }
        .buttonStyle(PressRowStyle())
        .hoverDim()
    }
}

/// Text field box: fill background, radius 16, padding 14/16 (mockup .fld).
struct FieldBox<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 12) { content }
            .padding(.vertical, 14).padding(.horizontal, 16)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.fill))
    }
}

/// Bottom sheet card: scrim, paper card with 30 pt top corners, grab bar, padding 12/28/40.
/// SheetHost in RootView wraps every sheet in this.
struct SheetCard<Content: View>: View {
    var bottomPadding: CGFloat = 40
    let onDismiss: () -> Void
    @ViewBuilder var content: Content
    @State private var drag: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capsule().fill(Theme.fill2).frame(width: 36, height: 5)
                .frame(maxWidth: .infinity).padding(.bottom, 22)
            content
        }
        .padding(.top, 12).padding(.horizontal, Metrics.side).padding(.bottom, bottomPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
            .fill(Theme.paper).ignoresSafeArea(edges: .bottom))
        .offset(y: max(0, drag))
        .gesture(DragGesture(minimumDistance: 8)
            .onChanged { drag = $0.translation.height }
            .onEnded { v in
                if v.translation.height > 120 || v.predictedEndTranslation.height > 260 { onDismiss() }
                withAnimation(.spring(duration: 0.3)) { drag = 0 }
            })
    }
}

/// Sheet title (24/600).
struct SheetTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).typo(.sheetTitle).foregroundStyle(Theme.ink).lineBox(.sheetTitle).padding(.bottom, 26)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Pop menu card (mockup .menu): fill, radius 18, min width 196, padding 6.
struct MenuCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(6)
            .frame(minWidth: 196, alignment: .leading)
            .fixedSize()
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.fill))
    }
}

/// One menu item: 18 pt ink2 icon + 15/500 text. Destructive = rec red.
struct MenuItem: View {
    let icon: Icon
    let title: String
    var destructive = false
    let action: () -> Void
    init(_ icon: Icon, _ title: String, destructive: Bool = false, action: @escaping () -> Void) {
        self.icon = icon; self.title = title; self.destructive = destructive; self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                IconView(icon, size: 18).foregroundStyle(destructive ? Theme.rec : Theme.ink2)
                Text(title).typo(.menuItem).foregroundStyle(destructive ? Theme.rec : Theme.ink).lineBox(.menuItem)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 11).padding(.horizontal, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuItemStyle())
    }
}

struct MenuItemStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(configuration.isPressed ? Theme.fill2 : .clear))
            .hoverFill(RoundedRectangle(cornerRadius: 12, style: .continuous), color: Theme.fill2)
    }
}

/// 8 pt gap before the destructive item.
struct MenuGap: View { var body: some View { Color.clear.frame(height: 8) } }
