#if DEBUG
import Foundation
import SwiftData
import SiftCore

/// Seeds the mockup's folders and recordings with SeedID ids (owner: piece C).
@MainActor
enum DebugSeed {
    static func seed(_ context: ModelContext) {
        let labID = SeedID.lab
        let existing = (try? context.fetchCount(FetchDescriptor<Folder>(predicate: #Predicate { $0.id == labID }))) ?? 0
        guard existing == 0 else { return }

        let colors = FolderPalette.colors
        let now = Date.now

        // Folders in mockup order (S.folders). Subfolders inherit their color (colorHex nil).
        let lab = Folder(id: SeedID.lab, name: "Lab", colorHex: colors[0], createdAt: now, sortIndex: 0)
        let ngm = Folder(id: SeedID.ngm, name: "New Generation Myanmar", colorHex: colors[1], createdAt: now, sortIndex: 1)
        let helicon = Folder(id: SeedID.helicon, name: "Helicon", colorHex: colors[2], createdAt: now, sortIndex: 2)
        let personal = Folder(id: SeedID.personal, name: "Personal", colorHex: colors[3], createdAt: now, sortIndex: 3)
        let oneOnOnes = Folder(id: SeedID.labOneOnOnes, name: "One-on-ones", createdAt: now, sortIndex: 0)
        let ops = Folder(id: SeedID.labOps, name: "Ops meetings", createdAt: now, sortIndex: 1)
        let board = Folder(id: SeedID.ngmBoard, name: "Board", createdAt: now, sortIndex: 0)
        for f in [lab, ngm, helicon, personal, oneOnOnes, ops, board] { context.insert(f) }
        oneOnOnes.parent = lab
        ops.parent = lab
        board.parent = ngm

        func recording(_ id: UUID, _ title: String, _ folder: Folder, ago: TimeInterval, duration: Double,
                       summary: String) -> Recording {
            let r = Recording(id: id, title: title, createdAt: now.addingTimeInterval(-ago), duration: duration,
                              folder: nil, status: .done)
            context.insert(r)
            r.folder = folder
            r.summary = summary
            r.summaryModel = AISettings.defaultModel
            r.titleEdited = true
            return r
        }

        let hour: TimeInterval = 3600, day: TimeInterval = 86_400

        let n1 = recording(SeedID.n1, "Weekly ops sync", ops, ago: hour, duration: 1934,
                           summary: "The team set a new scanner day, checked the IRB status, and flagged the supply budget. Two RA posts are still open.")
        n1.keyPoints = [
            "Scanner time moves to Tuesday mornings from January 6.",
            "The IRB amendment is with the board. A reply is due December 15.",
            "The supply budget is 80% spent.",
        ]
        n1.actionItems = [
            ActionItem(text: "Send the new scanner schedule to the RAs", done: false),
            ActionItem(text: "Post the two RA job ads", done: true),
            ActionItem(text: "Ask finance about the supply budget", done: false),
        ]
        let lines: [(Double, String)] = [
            (0, "Okay, let's start. First thing is the scanner schedule."),
            (12, "We lost the Thursday slot. From January sixth we move to Tuesday mornings."),
            (31, "That works for the pilot group. I'll tell the RAs this week."),
            (65, "The IRB amendment went in on Friday. The reply should come by the fifteenth."),
            (108, "We still have two RA spots open. Can we post the ads today?"),
            (140, "Yes. And supplies are about eighty percent spent."),
        ]
        n1.segments = lines.enumerated().map { i, line in
            Segment(start: line.0, end: i + 1 < lines.count ? lines[i + 1].0 : 160, text: line.1)
        }
        n1.levels = levels(count: 19_340)

        let n2 = recording(SeedID.n2, "Board prep call", board, ago: day, duration: 2822,
                           summary: "The board packet is due Friday. The budget slide needs the new numbers.")
        let n3 = recording(SeedID.n3, "Curriculum ideas", helicon, ago: 2 * day, duration: 521,
                           summary: "Three ideas for the spring cohort: a reading lab, peer review, and a short capstone.")
        let n4 = recording(SeedID.n4, "Check-in with the RAs", oneOnOnes, ago: 6 * day, duration: 1100,
                           summary: "Both RAs are on track. One needs more scanner training before January.")
        let n5 = recording(SeedID.n5, "Errands", personal, ago: 8 * day, duration: 125,
                           summary: "Pick up the dry cleaning, buy printer ink, and book a haircut.")

        for r in [n1, n2, n3, n4, n5] { r.refreshSearchText() }
        try? context.save()
    }

    /// Deterministic waveform levels (0-255). Follows the mockup's 46 bars
    /// (18 + |sin(i*1.3) * cos(i*.37)| * 82 percent) with eased joins and a little seeded jitter.
    private static func levels(count: Int) -> [UInt8] {
        let bars = 46
        func bar(_ i: Int) -> Double {
            let x = Double(min(max(i, 0), bars - 1))
            return 18 + abs(sin(x * 1.3) * cos(x * 0.37)) * 82
        }
        var seed: UInt64 = 0x5EED_1185
        var jitter = 0.0
        var out = [UInt8]()
        out.reserveCapacity(count)
        for i in 0..<count {
            let pos = Double(i) / Double(count) * Double(bars)
            let b = Int(pos)
            let frac = pos - Double(b)
            // Flat through most of each bar, eased into the next one over the last 20%.
            let t = frac < 0.8 ? 0 : (frac - 0.8) / 0.2
            let eased = t * t * (3 - 2 * t)
            let base = bar(b) + (bar(b + 1) - bar(b)) * eased
            // Smoothed noise: a low-passed LCG walk, about +-6 percent.
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let r = Double(seed >> 33) / Double(UInt32.max >> 1) - 1
            jitter = jitter * 0.9 + r * 0.6
            let pct = min(100, max(4, base + jitter * 6))
            out.append(UInt8((pct / 100 * 255).rounded()))
        }
        return out
    }
}
#endif
