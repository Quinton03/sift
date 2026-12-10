# iPad

Build 3 runs on iPhone and iPad (`TARGETED_DEVICE_FAMILY` "1,2"). The iPad supports all four orientations, Split
View, Slide Over and Stage Manager (no `UIRequiresFullScreen`). The design rules of `design/mockup.html` apply on
both: one font, no lines, no borders, no shadows, no glow, no subtext.

## Layout
`RootView` picks the layout from the horizontal size class.
- Regular width (`SplitRoot`): three columns.
  - Sidebar: the Library folder tree and Recent.
  - Content: the open folder or the Inbox. The record button sits at the bottom of this column.
  - Detail: the open recording, Settings, or empty paper.
- The layout is a custom `HStack`, not `NavigationSplitView`. `NavigationSplitView` draws column hairlines,
  and the design has no lines.
- Windows under 1100 pt wide (`AppState.sidebarMinWidth`): the sidebar slides over the content on a dimmed
  background. The sidebar button opens it.
- Compact width (iPhone, narrow Split View or Slide Over): the iPhone `NavigationStack`. The app keeps the open
  folder and recording when the window changes size.
- The recorder and the processing screen cover the whole window on iPad too.

## Keyboard and pointer
- Cmd-N: new recording in the open folder.
- Shift-Cmd-N: new folder in the open folder.
- Cmd-F: search (it opens the sidebar first).
- Esc: closes a sheet or a menu.
- The keys are in-view keyboard shortcuts in `RootView`. Scene `.commands` did not fire on iPad.
- None of the keys act while the recorder or the processing screen shows.
- Pointer hover (`App/Design/Components.swift`): rows and icon buttons get a flat fill (`rowFill`, `hoverFill`),
  ink buttons dim a little (`hoverDim`). The system hover effect is off; its lift adds a shadow.

## Tests
- `AppUITests/ScreenshotTests.swift` runs on iPhone 16e, iPad Pro 13 and iPad mini (iOS 26).
  - `testSplitColumns`, `testResizeKeepsPlace`: iPad only (skipped on iPhone).
  - Filters: `TEST_RUNNER_SIFT_SCREENS`, `TEST_RUNNER_SIFT_ORIENTATIONS`, `TEST_RUNNER_SIFT_APPEARANCES`.
  - PNG names: `<device>-<orientation>-<appearance>-<nn>-<screen>.png` in `~/tq-shots/sift/` on the Mac.
- DEBUG launch arguments: `-uiForceCompact` (iPhone layout in a 390 pt strip on an iPad) and
  `-uiFlipSizeAt <seconds>` (switch the layout during a run).
- Esc cannot be tested in the simulator (the test key never reaches the app). Test it with a hardware keyboard.
- `testAuthLoopback` is flaky on the iPad mini simulator in a full suite run. It passes when it runs alone.
