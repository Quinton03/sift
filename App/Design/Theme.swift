import SwiftUI
import UIKit

/// Colors from design/mockup.html. Light and dark pairs. No lines, borders, shadows or glow anywhere.
enum Theme {
    static let paper = dyn(0xf6f5f2, 0x0f0f0e)
    static let ink = dyn(0x151514, 0xefeee9)
    static let ink2 = dyn(0x4a4945, 0xb3b1aa)
    static let mute = dyn(0xa3a19a, 0x64625c)
    static let fill = dyn(0xecebe6, 0x1b1b19)
    static let fill2 = dyn(0xe3e2dc, 0x252522)
    static let rec = dyn(0xe0452e, 0xf0573f)
    static let scrim = Color(red: 13 / 255, green: 13 / 255, blue: 12 / 255).opacity(0.32)

    /// The recorder is always dark.
    enum Rec {
        static let bg = Color(hex: 0x0d0d0c)
        static let text = Color(hex: 0xefeee9)
        static let chip = Color(hex: 0x1c1c1a)
        static let chipText = Color(hex: 0xcfcdc6)
        static let old = Color(hex: 0x57564f)
        static let pressed = Color(hex: 0x1e1e1c)
        static let pausedDot = Color(hex: 0x4a4945)
        static let inboxDot = Color(hex: 0x6f6d66)
        static let red = Color(hex: 0xf0573f)
    }

    static func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }

    /// Folder color from a "#rrggbb" string (FolderPalette). Bad input -> the fallback gray.
    static func folder(_ hex: String?) -> Color {
        guard let hex, let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) else {
            return Color(hex: 0x8b8880)
        }
        return Color(hex: v)
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }
}

extension Color {
    init(hex: UInt32) { self.init(uiColor: UIColor(hex: hex)) }
}

/// Layout constants from the mockup (390 x 844 phone).
enum Metrics {
    static let side: CGFloat = 28
    static let bottom: CGFloat = 160
    static let navHeight: CGFloat = 40
    /// Long text pages (recording, settings) stop growing here on wide windows and center (iPad).
    static let readingWidth: CGFloat = 720
    /// Sheet cards stop growing here on wide windows and center (iPad).
    static let sheetWidth: CGFloat = 560
    /// The recorder's controls column on wide windows (iPad).
    static let recorderWidth: CGFloat = 620
}
