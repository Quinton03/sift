import SwiftUI
import SwiftData
import UIKit
import SiftCore

/// The recording page "more" menu: Rename, Move, Copy text, Share, gap, Delete (owner: piece D).
struct RecordingMenuContent: View {
    let recordingID: UUID
    @Environment(AppState.self) private var app

    var body: some View {
        MenuCard {
            MenuItem(.edit, "Rename") {
                app.menu = nil
                app.renameRecordingID = recordingID
            }
            MenuItem(.move, "Move") {
                app.menu = nil
                app.sheet = .moveRecording(recordingID)
            }
            MenuItem(.copy, "Copy text") {
                app.menu = nil
                guard let rec = SummaryService.fetch(recordingID, app.context) else { return }
                UIPasteboard.general.string = RecordingExport.text(rec)
            }
            MenuItem(.share, "Share") {
                app.menu = nil
                guard let rec = SummaryService.fetch(recordingID, app.context) else { return }
                var items: [Any] = []
                if let file = RecordingExport.shareFile(rec) { items.append(file) }
                items.append(RecordingExport.text(rec))
                RecordingExport.present(items)
            }
            MenuGap()
            MenuItem(.trash, "Delete", destructive: true) {
                app.menu = nil
                app.sheet = .deleteRecording(recordingID)
            }
        }
    }
}

/// Copy text and Share for one recording.
@MainActor
enum RecordingExport {
    /// Title, summary, key points, action items, then the stamped transcript. Empty parts are left out.
    static func text(_ r: Recording) -> String {
        var parts: [String] = [r.title]
        if let summary = r.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            parts.append(summary)
        }
        let points = r.keyPoints
        if !points.isEmpty {
            parts.append((["Key points"] + points.enumerated().map { "\($0.offset + 1). \($0.element)" })
                .joined(separator: "\n"))
        }
        let items = r.actionItems
        if !items.isEmpty {
            parts.append((["Action items"] + items.map { "- [\($0.done ? "x" : " ")] \($0.text)" })
                .joined(separator: "\n"))
        }
        let segments = r.segments
        if !segments.isEmpty {
            parts.append("Transcript\n" + TranscriptText.stampedText(segments))
        }
        return parts.joined(separator: "\n\n")
    }

    /// The m4a under the recording's title (a link in tmp), or nil when there is no file.
    static func shareFile(_ r: Recording) -> URL? {
        guard !r.audioFileName.isEmpty else { return nil }
        let source = AudioFiles.audioURL(r.audioFileName)
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else { return nil }
        let dir = fm.temporaryDirectory.appendingPathComponent("Share", isDirectory: true)
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent(fileName(r.title)).appendingPathExtension("m4a")
        do {
            try fm.linkItem(at: source, to: target)
        } catch {
            do { try fm.copyItem(at: source, to: target) } catch { return source }
        }
        return target
    }

    static func fileName(_ title: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines).union(.controlCharacters)
        let cleaned = title.components(separatedBy: bad).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = String(cleaned.prefix(80))
        return name.isEmpty || name.hasPrefix(".") ? "Recording" : name
    }

    /// The system share sheet, from the key window's top view controller.
    static func present(_ items: [Any]) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first,
              var top = window.rootViewController else { return }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.maxX - 40, y: 60, width: 1, height: 1)
        top.present(sheet, animated: true)
    }
}
