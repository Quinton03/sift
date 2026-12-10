import SwiftUI

/// UI-test / screenshot launch arguments. DEBUG builds only; Release ignores them and must not contain the
/// strings (scripts/testflight.sh checks the binary).
struct LaunchArgs {
    var seed = false
    var screen: String?
    var appearance: ColorScheme?
    var demoRecorder = false
    /// Settings shows this email as a signed-in ChatGPT account (in memory only; no Keychain, no network).
    var chatGPTEmail: String?
    /// Sign-in opens the loopback listener's own /debug/start page instead of OpenAI (self-test of the redirect).
    var authLoopback = false
    /// The on-disk store opens without CloudKit (local only).
    var noCloud = false
    /// Writes NSPersistentCloudKitContainer's dry-run CloudKit schema to Documents (Debug/CKSchemaDryRun.swift).
    var ckSchemaDryRun = false
    /// Start in the compact (iPhone) layout on an iPad, in a 390 pt strip (a stand-in for a narrow window).
    var forceCompact = false
    /// Switch between the split and the compact layout after this many seconds (live resize check).
    var flipSizeAt: Double?
    var inMemory: Bool { seed }

    static let current: LaunchArgs = {
        var a = LaunchArgs()
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        a.seed = args.contains("-uiSeed")
        a.demoRecorder = args.contains("-uiDemoRecorder")
        if let i = args.firstIndex(of: "-uiScreen"), i + 1 < args.count { a.screen = args[i + 1] }
        a.authLoopback = args.contains("-uiAuthLoopback")
        a.noCloud = args.contains("-uiNoCloud")
        a.ckSchemaDryRun = args.contains("-uiCKSchemaDryRun")
        a.forceCompact = args.contains("-uiForceCompact")
        if let i = args.firstIndex(of: "-uiFlipSizeAt"), i + 1 < args.count { a.flipSizeAt = Double(args[i + 1]) }
        if let i = args.firstIndex(of: "-uiChatGPT"), i + 1 < args.count { a.chatGPTEmail = args[i + 1] }
        if let i = args.firstIndex(of: "-uiAppearance"), i + 1 < args.count {
            a.appearance = args[i + 1] == "dark" ? .dark : args[i + 1] == "light" ? .light : nil
        }
        #endif
        return a
    }()
}

#if DEBUG
/// Fixed ids for the seeded mockup data (Debug/DebugSeed.swift uses them).
enum SeedID {
    static let lab = UUID(uuidString: "00000000-0000-0000-0000-00000000F001")!
    static let labOneOnOnes = UUID(uuidString: "00000000-0000-0000-0000-00000000F002")!
    static let labOps = UUID(uuidString: "00000000-0000-0000-0000-00000000F003")!
    static let ngm = UUID(uuidString: "00000000-0000-0000-0000-00000000F004")!
    static let ngmBoard = UUID(uuidString: "00000000-0000-0000-0000-00000000F005")!
    static let helicon = UUID(uuidString: "00000000-0000-0000-0000-00000000F006")!
    static let personal = UUID(uuidString: "00000000-0000-0000-0000-00000000F007")!
    /// Recordings: n1 "Weekly ops sync" (Lab / Ops meetings, Today, 32:14, full summary + transcript),
    /// n2 "Board prep call", n3 "Curriculum ideas", n4 "Check-in with the RAs", n5 "Errands".
    static let n1 = UUID(uuidString: "00000000-0000-0000-0000-00000000A001")!
    static let n2 = UUID(uuidString: "00000000-0000-0000-0000-00000000A002")!
    static let n3 = UUID(uuidString: "00000000-0000-0000-0000-00000000A003")!
    static let n4 = UUID(uuidString: "00000000-0000-0000-0000-00000000A004")!
    static let n5 = UUID(uuidString: "00000000-0000-0000-0000-00000000A005")!
}

/// Screen names for -uiScreen (match /tmp mockup render names):
/// library, search, folder (Lab), subfolder (Ops meetings), summary (n1), transcript (n1, playing at 0:31),
/// menu (n1 + menu), move (n1 + move sheet), newfolder, newsubfolder (in Lab), recorder, recorder-paused,
/// recorder-dest, processing, settings, settings-chatgpt (with -uiChatGPT <email>), inbox.
/// iPad states (Lab / Ops meetings in the content column; on iPhone the same stack): ops-recording (n1),
/// ops-transcript, ops-menu, ops-move, ops-newfolder (in Ops meetings), ops-settings.
@MainActor
enum DebugScreens {
    static func apply(_ screen: String, app: AppState) {
        app.openFolders = [SeedID.lab]
        switch screen {
        case "search": app.debugSearch = true; app.showsSidebar = true
        case "folder": app.path = [.folder(SeedID.lab)]
        case "subfolder": app.path = [.folder(SeedID.lab), .folder(SeedID.labOps)]
        case "summary": app.path = [.recording(SeedID.n1)]
        case "transcript": app.path = [.recording(SeedID.n1)]; app.debugTab = "transcript"
        case "menu": app.path = [.recording(SeedID.n1)]; app.menu = .recording(SeedID.n1)
        case "move": app.path = [.recording(SeedID.n1)]; app.sheet = .moveRecording(SeedID.n1)
        case "newfolder": app.sheet = .newFolder(parent: nil)
        case "newsubfolder": app.path = [.folder(SeedID.lab)]; app.sheet = .newFolder(parent: SeedID.lab)
        case "recorder", "recorder-paused", "recorder-dest":
            app.path = []
            let m = RecorderModel(folderID: nil, app: app, demo: true, demoPaused: screen == "recorder-paused")
            app.recorder = m
            m.start()
            if screen == "recorder-dest" { app.sheet = .recorderDestination }
        case "processing": app.processing = true
        case "settings", "settings-chatgpt": app.path = [.settings]
        case "inbox": app.path = [.inbox]
        case "ops-recording", "ops-transcript", "ops-menu", "ops-move":
            app.path = [.folder(SeedID.lab), .folder(SeedID.labOps), .recording(SeedID.n1)]
            if screen == "ops-transcript" { app.debugTab = "transcript" }
            if screen == "ops-menu" { app.menu = .recording(SeedID.n1) }
            if screen == "ops-move" { app.sheet = .moveRecording(SeedID.n1) }
        case "ops-newfolder":
            app.path = [.folder(SeedID.lab), .folder(SeedID.labOps)]
            app.sheet = .newFolder(parent: SeedID.labOps)
        case "ops-settings": app.path = [.folder(SeedID.lab), .folder(SeedID.labOps), .settings]
        default: break
        }
    }
}
#endif
