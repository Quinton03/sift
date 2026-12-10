import SwiftUI
import CoreText

/// One font: Inter (variable, SIL OFL, bundled). Features cv11 + ss01 like the mockup.
/// Every text style in the app comes from here. Sizes are fixed (the mockup is fixed-size).
struct TextStyle: Hashable {
    var size: CGFloat
    var weight: CGFloat = 400
    /// Letter spacing in em (mockup letter-spacing). Body default -0.006.
    var tracking: CGFloat = -0.006
    /// CSS line-height multiple. nil = the font's natural line height.
    var lineHeight: CGFloat? = nil
    var tabular: Bool = false

    static let h1 = TextStyle(size: 34, weight: 600, tracking: -0.035, lineHeight: 1.1)
    static let section = TextStyle(size: 13, weight: 500)
    static let body = TextStyle(size: 15, lineHeight: 1.5)
    static let rowName = TextStyle(size: 17, weight: 500, tracking: -0.015)
    static let meta = TextStyle(size: 14, tabular: true)
    static let subName = TextStyle(size: 16)
    static let path = TextStyle(size: 13.5)
    static let crumb = TextStyle(size: 14)
    static let empty = TextStyle(size: 17)
    static let search = TextStyle(size: 16)
    static let noteTitle = TextStyle(size: 30, weight: 600, tracking: -0.03, lineHeight: 1.15)
    static let tab = TextStyle(size: 15, weight: 500)
    static let lead = TextStyle(size: 20, weight: 450, tracking: -0.02, lineHeight: 1.45)
    static let label = TextStyle(size: 13, weight: 500)
    static let list = TextStyle(size: 16, lineHeight: 1.5)
    static let listNum = TextStyle(size: 14, tabular: true)
    static let stamp = TextStyle(size: 13, tabular: true)
    static let playerTime = TextStyle(size: 13, tabular: true)
    static let timer = TextStyle(size: 84, weight: 300, tracking: -0.05, lineHeight: 1, tabular: true)
    static let live = TextStyle(size: 24, weight: 500, tracking: -0.025, lineHeight: 1.38)
    static let chip = TextStyle(size: 14, weight: 500)
    static let sheetTitle = TextStyle(size: 24, weight: 600, tracking: -0.03, lineHeight: 1.2)
    static let field = TextStyle(size: 18, weight: 500, tracking: -0.015)
    static let cta = TextStyle(size: 16, weight: 500)
    static let menuItem = TextStyle(size: 15, weight: 500)
    static let processing = TextStyle(size: 17, weight: 500, tracking: -0.015)
}

enum Typo {
    nonisolated(unsafe) private static let baseDescriptor: CTFontDescriptor? = {
        guard let url = Bundle.main.url(forResource: "InterVariable", withExtension: "ttf"),
              let list = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] else { return nil }
        return list.first
    }()

    private static let wghtTag = 0x77676874 // 'wght'
    nonisolated(unsafe) private static var cache: [String: UIFont] = [:]
    private static let lock = NSLock()

    static var interLoaded: Bool { baseDescriptor != nil }

    /// UIFont for a style (cached). Falls back to the system font if Inter is missing.
    static func uiFont(_ s: TextStyle) -> UIFont {
        let key = "\(s.size)-\(s.weight)-\(s.tabular)"
        lock.lock(); defer { lock.unlock() }
        if let f = cache[key] { return f }
        let font: UIFont
        if let base = baseDescriptor {
            var features: [[CFString: Any]] = [
                [kCTFontOpenTypeFeatureTag: "cv11" as CFString, kCTFontOpenTypeFeatureValue: 1],
                [kCTFontOpenTypeFeatureTag: "ss01" as CFString, kCTFontOpenTypeFeatureValue: 1],
            ]
            if s.tabular { features.append([kCTFontOpenTypeFeatureTag: "tnum" as CFString, kCTFontOpenTypeFeatureValue: 1]) }
            let attrs: [CFString: Any] = [
                kCTFontVariationAttribute: [wghtTag: s.weight] as CFDictionary,
                kCTFontFeatureSettingsAttribute: features as CFArray,
            ]
            let d = CTFontDescriptorCreateCopyWithAttributes(base, attrs as CFDictionary)
            font = CTFontCreateWithFontDescriptor(d, s.size, nil) as UIFont
        } else {
            let w: UIFont.Weight = s.weight >= 600 ? .semibold : s.weight >= 500 ? .medium : s.weight <= 300 ? .light : .regular
            font = s.tabular ? .monospacedDigitSystemFont(ofSize: s.size, weight: w) : .systemFont(ofSize: s.size, weight: w)
        }
        cache[key] = font
        return font
    }

    static func font(_ s: TextStyle) -> Font { Font(uiFont(s)) }

    /// Extra space between lines so the line box matches the CSS line-height.
    static func lineSpacing(_ s: TextStyle) -> CGFloat {
        guard let lh = s.lineHeight else { return 0 }
        return max(0, s.size * lh - uiFont(s).lineHeight)
    }
}

extension View {
    /// Apply a mockup text style: font, letter spacing and line height.
    func typo(_ s: TextStyle) -> some View {
        self.font(Typo.font(s))
            .tracking(s.size * s.tracking)
            .lineSpacing(Typo.lineSpacing(s))
    }
}

extension View {
    /// Pads (or trims, for tight titles) one line of text to the CSS line box: font size x line height.
    /// The line height is the argument, else the style's, else the mockup body's 1.5.
    func lineBox(_ s: TextStyle, _ lineHeight: CGFloat? = nil) -> some View {
        let lh = lineHeight ?? s.lineHeight ?? 1.5
        return padding(.vertical, (s.size * lh - Typo.uiFont(s).lineHeight) / 2)
    }
}
