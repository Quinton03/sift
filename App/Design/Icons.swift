import SwiftUI

/// Icons from the mockup SVGs (24-unit box, stroke 1.6). `gear` (Settings) and `sidebar` (iPad: show the Library
/// column) are new, drawn in the same style.
enum Icon: CaseIterable {
    case back, tw, plus, folder, more, search, play, pause, x, move, share, edit, copy, trash, check, mic, gear, sidebar

    var filled: Bool { [.tw, .more, .play, .pause].contains(self) }
    var strokeWidth: CGFloat { self == .check ? 2 : 1.6 }
    /// The SVG viewBox size.
    var box: CGFloat { self == .tw ? 10 : 24 }

    func path() -> Path {
        var p = Path()
        func line(_ pts: [(CGFloat, CGFloat)]) {
            guard let f = pts.first else { return }
            p.move(to: CGPoint(x: f.0, y: f.1))
            for q in pts.dropFirst() { p.addLine(to: CGPoint(x: q.0, y: q.1)) }
        }
        func closed(_ pts: [(CGFloat, CGFloat)]) { line(pts); p.closeSubpath() }
        switch self {
        case .back: line([(15, 19), (8, 12), (15, 5)])
        case .tw: closed([(3, 1.5), (7.5, 5), (3, 8.5)])
        case .plus: line([(12, 5), (12, 19)]); line([(5, 12), (19, 12)])
        case .folder:
            closed([(3.5, 6.5), (9.5, 6.5), (11.5, 8.5), (20.5, 8.5), (20.5, 18.5), (3.5, 18.5)])
            line([(12, 11.5), (12, 16.5)]); line([(9.5, 14), (14.5, 14)])
        case .more:
            for x in [5.5, 12, 18.5] as [CGFloat] { p.addEllipse(in: CGRect(x: x - 1.4, y: 12 - 1.4, width: 2.8, height: 2.8)) }
        case .search:
            p.addEllipse(in: CGRect(x: 4.5, y: 4.5, width: 13, height: 13)); line([(20, 20), (15.8, 15.8)])
        case .play: closed([(7, 4.5), (7, 19.5), (20, 12)])
        case .pause:
            p.addRoundedRect(in: CGRect(x: 6, y: 5, width: 3.5, height: 14), cornerSize: CGSize(width: 1, height: 1))
            p.addRoundedRect(in: CGRect(x: 14.5, y: 5, width: 3.5, height: 14), cornerSize: CGSize(width: 1, height: 1))
        case .x: line([(6, 6), (18, 18)]); line([(18, 6), (6, 18)])
        case .move: closed([(3.5, 6.5), (9.5, 6.5), (11.5, 8.5), (20.5, 8.5), (20.5, 18.5), (3.5, 18.5)])
        case .share:
            line([(12, 3.5), (12, 14.5)]); line([(7.5, 8), (12, 3.5), (16.5, 8)]); line([(5, 13.5), (5, 20), (19, 20), (19, 13.5)])
        case .edit: closed([(4, 20), (8, 20), (19, 9), (15, 5), (4, 16)])
        case .copy:
            p.addRoundedRect(in: CGRect(x: 8, y: 8, width: 12, height: 12), cornerSize: CGSize(width: 2, height: 2))
            line([(16, 8), (16, 4), (4, 4), (4, 16), (8, 16)])
        case .trash:
            line([(4, 7), (20, 7)]); line([(9.5, 7), (9.5, 4.5), (14.5, 4.5), (14.5, 7)]); line([(6.5, 7), (7.5, 20), (16.5, 20), (17.5, 7)])
        case .check: line([(5, 12.5), (9.5, 17), (19, 7.5)])
        case .mic:
            p.addRoundedRect(in: CGRect(x: 9, y: 3, width: 6, height: 12), cornerSize: CGSize(width: 3, height: 3))
            p.move(to: CGPoint(x: 6, y: 11))
            p.addRelativeArc(center: CGPoint(x: 12, y: 11), radius: 6, startAngle: .degrees(180), delta: .degrees(-180))
            line([(12, 17), (12, 20)])
        case .gear:
            line([(4, 7.5), (10.5, 7.5)]); line([(15.5, 7.5), (20, 7.5)])
            p.addEllipse(in: CGRect(x: 10.5, y: 5, width: 5, height: 5))
            line([(4, 16.5), (8.5, 16.5)]); line([(13.5, 16.5), (20, 16.5)])
            p.addEllipse(in: CGRect(x: 8.5, y: 14, width: 5, height: 5))
        case .sidebar:
            p.addRoundedRect(in: CGRect(x: 3.5, y: 5, width: 17, height: 14), cornerSize: CGSize(width: 3, height: 3))
            line([(9.5, 5), (9.5, 19)])
        }
        return p
    }
}

/// An icon at a given point size, in the current foreground color.
struct IconView: View {
    let icon: Icon
    var size: CGFloat = 20

    init(_ icon: Icon, size: CGFloat = 20) { self.icon = icon; self.size = size }

    var body: some View {
        let scale = size / icon.box
        let path = icon.path().applying(CGAffineTransform(scaleX: scale, y: scale))
        Group {
            if icon.filled {
                path.fill()
            } else {
                path.stroke(style: StrokeStyle(lineWidth: icon.strokeWidth * scale, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
