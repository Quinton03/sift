#if DEBUG
import SwiftData

/// Seeds the mockup's folders and recordings with SeedID ids (owner: piece C).
@MainActor
enum DebugSeed {
    static func seed(_ context: ModelContext) {}
}
#endif
