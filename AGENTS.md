# TilePilot
Native macOS window-workflow app that makes yabai/skhd tiling, floating layouts, shortcuts, templates, and same-desktop Work Sets approachable through a GUI.

## Stack
- Swift tools 6.2; verified with Apple Swift 6.2.3.
- SwiftUI application with AppKit, ApplicationServices/Accessibility, CoreGraphics, and Combine.
- macOS 13+; Swift Package Manager; no third-party Swift package dependencies or lockfile.
- Packaged helpers: yabai 7.1.25 and skhd 0.3.9, fetched from pinned checksummed sources.

## Setup
```bash
swift --version                  # require Swift 6.2+
swift package resolve
swift build
```

Packaging also requires `curl`, `tar`, `shasum`, `clang`, `codesign`, `sips`, and `iconutil`; the packaging script checks or conditionally uses them.

## Commands
```bash
swift build

# Build a disposable app without installing, opening, or using a Developer ID.
scripts/package_dev_app.sh --no-install --no-open --no-sign

# Build, sign or ad-hoc sign, replace /Applications/TilePilot.app, and relaunch it.
scripts/package_dev_app.sh

# Build a local release DMG without signing the DMG itself.
scripts/build_release_dmg.sh --version v0.0.0 --no-sign-dmg

git diff --check

# Use the existing code graph before broad source searches; update it after code changes.
graphify query "<codebase question>"
graphify update .
```

## Conventions
- Public releases and the website use `autonomath/TilePilot` on `main`; `origin` may still point to a legacy private repository on `master`. Fetch the public branch and check its latest release before choosing a version or preparing release source. Publish as Autonomath only: signed Autonomath commits and tags, the pinned SSH key, and `gh-autonomath` from `~/Documents/ChatGPT/DevPloy` (see `publisher_guard.py` and the staging checkout's `.git/publisher-identity.json`). Release with `scripts/publish_release.sh [--dry-run] vX.Y.Z NOTES.md`: it applies unreleased local commits to that staging checkout (`~/Documents/ChatGPT/DevPloy/migration/staging/TilePilot`, public `main`), notarizes, tags, publishes, updates the website, and installs. CI, Dependabot, and the monthly yabai/skhd release check (`.github/`) live only in the public repo. Land their updates as signed commits from staging, never by merging on GitHub: the publisher guard rejects any non-Autonomath commit in history.
- Keep app/UI/runtime state on `@MainActor`; use async `Task` work for helper and OS calls.
- Shortcuts reach TilePilot through `open -g` or its own event tap, so it stays inactive: a window that must take typing from a shortcut has to be a non-activating `NSPanel` (Windows picker, Key window, Change a Shortcut).
- The main window is found by its title (`hasOnScreenTilePilotWindow` looks for "TilePilot"). Every tab that shows live window data must keep `.navigationTitle("TilePilot")`, or its live state stops updating.
- Run yabai/skhd through the managed helper command wrappers with explicit timeouts; report command failures instead of assuming state changed.
- Treat yabai, WindowServer, and Accessibility as complementary sources. Verify live postconditions for limited/AX-only windows; yabai frame and resize flags can lag or disagree.
- Mission Control, App Exposé, Show Desktop, and their animations move and scale window-server bounds (`CGWindowListCopyWindowInfo`) while Accessibility frames stay put. Never move or resize a window from window-server bounds alone; containment re-reads the real frame by window ID (`AccessibilityWindowFrames`) first. Snapshots flag this as `windowServerLooksTransformed` (yabai frames vs window-server bounds) and outlines hide meanwhile: Show Desktop pushes windows off a display's edge, and an outline following one is drawn on the neighbouring display.
- Keep settings copy short and outcome-based. Say whether windows end tiled or floating; put teaching material in the section's ⓘ help (`ContextHelpTopic` in `Shared/ContextHelp.swift`, shown with `HelpSectionLabel` or `ContextHelpButton`), not in settings cards. There is no separate help tab.
- Preserve existing user behavior by default. Defaults changes require a release-default profile version bump and reset-flow coverage.
- Default shortcuts live only in `DefaultShortcutProfile` (`ReleaseDefaultsService.swift`), one modifier per scope: ⌥ goes (focus, desktops), ⇧⌥ moves the focused window, ⌃⌥ sizes it, ⌃⇧⌥ + first letter changes the whole desktop, ⌃⌥⇧⌘ + letter is TilePilot itself. Hyper + digit stays free for templates and Work Sets.
- Present Guided Setup immediately on a genuine first launch. Otherwise it opens on its own only for a problem that outlasts about ten seconds of rechecks: checks fail for a moment while yabai restarts or right after an unlock.
- Add focused XCTest coverage for pure models/planners and regressions when the test runner is available.
- Use commit subjects such as `feat:`, `fix:`, `perf:`, `build:`, `docs:`, or `release:` followed by a concise imperative summary.
- After app code changes, run the package/install command and verify the new `/Applications` process is running; a successful Swift build is not a live-app update.

## Domain concepts
- **Desktop / Space:** a macOS Space. Runtime scope usually combines display identity with Space index; display numbering can change when monitor arrangement changes.
- **Tiled:** yabai manages placement in a BSP/stack layout. **Floating:** TilePilot/yabai moves and resizes windows without adding them to the tiled tree.
- **Never Auto-Tile:** app-level rule excluding an app from tiled-result bulk actions; it does not block floating Templates.
- **Template:** normalized floating slot geometry for a display shape, optionally constrained by app allow-lists and z-order.
- **Work Set:** desktop-scoped exact-window membership and front-to-back order, optionally with a backdrop and Floating, Tile, or Template layout mode. It is not a macOS Space.
- **Work Area:** per-display rectangle (keyed by display UUID, stored as display fractions) that bounds placement. Tiled windows use runtime per-Space yabai padding (never written to `yabairc`); floating windows are moved back after a drag ends. `AppModel.placementFrame(for:)` is the shared bound for Grid, Templates, and Work Sets.
- **System Bar:** optional per-Work-Area mirror of the menu bar (`WorkAreaConfiguration.systemBarEnabled`): a non-activating `NSPanel` above (or inside) the area showing the frontmost app's menu titles and the mirrored display's menu bar icons (other displays' icons are opt-in), read through `AccessibilityMirrorReader`. Menus pop locally; third-party icons get a real click at the real icon because many apps ignore `AXPress`, and their panels open where macOS puts them (Phase 2 would mirror them). Icons crop pixels from `MenuBarStripCapture` (ScreenCaptureKit, memory only) when Screen Recording is on, otherwise draw symbols/app icons; copies from an inactive display's bar are undimmed by `SystemBarIconBrightness`, and icon scans are driven by events and by `SystemBarLayoutSignature` instead of a fast poll. `resolvedWorkArea(for:)` returns the window area under the bar. The Size setting (`systemBarScale`) makes the panel taller and magnifies `SystemBarView` through its bounds, so the view and layout planner work in real menu bar points (`view.bounds`, not `layout.bar`).
- **Limited window:** visible window that cannot be managed reliably through normal yabai state; AX fallback may still support selected operations.
- **Window outlines / badges:** one click-through panel per app, on its main window (`mainWindowPerApp`: a standard window before dialogs and helper panels, then the focused one, then the frontmost), kept directly above it (`WindowBadgeOverlayController`). `WindowEventObserver` (Accessibility notifications per app) moves an outline as its window moves and calls `refreshLiveStateSoon()` for focus, open, and close; apps announce an open before the window is on screen and a close before it is gone, hence the timed follow-up refreshes. Closing is announced only to observers of the window itself, so each outlined window gets its own destroyed watch (`watchClose`) that removes its outline at once. The poll stays as the fallback. Measure reaction time from the window-server list, not by eye.
- **MegaMap:** per-display overview of multiple desktops. Captured screenshots are session-memory-only.
- **Hold to Move & Resize:** holding the move or resize keys (`HoldToMoveSettings`, exact match, fn counts) and moving the pointer, with no click, moves or resizes the window that was under it; tiled windows float first. `HoldToMoveCoordinator` listens through a listen-only tap and `HoldToMoveWindowMover` writes Accessibility frames on its own queue, newest pointer only. Work Area containment waits until the keys are released. It replaced yabai's click-drag, which yabai can't turn off, so TilePilot's yabai section keeps `mouse_modifier fn`.
- **Keyboard Layer:** holding a trigger (Tab, Caps Lock, backtick, backslash, or the right mouse button) turns that layer's own keys into actions the moment they go down (no hold delay); layers live as JSON in `TilePilot.keyboardLayers`. `KeyboardLayerEngine` (pure, unit-tested) decides tap, layer key, or typing; `KeyboardLayerEventTap` runs the active tap on its own thread, types a tapped trigger through the tap proxy so it lands ahead of the next key, and posts shortcuts at the HID level so skhd and Raycast see them. No tap and no remap exist until a layer is on with a finished key (an enabled Right Click layer counts with no keys); the tap watches right-button events only while a Right Click layer is on.
- **Right Click layer:** the button reaches the engine as stand-in code `KeyboardLayerEngine.rightMouseButton`. A click alone is replayed where it went down; a drag past `dragSlop` presses it for real, so right-drags keep working. Its actions first focus the window under the pointer, found among layer-0 windows only, because the Dock and some apps cover whole displays with clear higher-layer windows. A key the layer doesn't list emits `.configure` and opens the key window; closing it without an action saves nothing; its Click as Usual button keeps the key as left alone (`keysLeftAlone`), which presses the button for real from then on, as games need. fn + right button is always left alone.
- **Key window:** one picker for every layer key (`KeyboardLayerEditorWindowController`, observing `keyboardLayerEditorTarget`). It is a non-activating panel because macOS won't activate TilePilot for a key press its tap consumed. Typed text, URLs, paths, and commands stay in `keyboardLayerEditorDraft` until Done, close, or another action; a key still without an action is removed on close unless it was set to Click as Usual (`keepsKeyWithoutAction`). `KeyboardLayerActionCatalog` lists the actions; built-in IDs are saved in bindings, so never reuse one, and unknown actions decode as no action. Type Text goes through `KeyboardLayerTextPaster`: paste, then restore the saved clipboard after 1 s unless something new was copied.
- **Change a Shortcut:** feature `app.change-shortcut` opens a small panel (`ShortcutChangeWindowController`, `shortcutChangeState`) that waits for a shortcut and changes it instead of running it. A `ShortcutRecordingSession` tap, newer than skhd's and so ahead of it, catches the keys; the skhd line they run is rewritten in place (`saveShortcutCombo`), command untouched. Layer triggers and keys pressed with them pass on to the layer tap, whose engine (`editsKeys`) answers with `.configure`, opening the Key window. Test it with keys posted at `.cghidEventTap`.
- **Managed config:** only content between `TILEPILOT MANAGED` / `TILEPILOT YABAI CONFIG` markers belongs to TilePilot. Inside it, `# TILEPILOT_FEATURE <id>` names the feature of the line right below; recording rewrites that line, so a feature row shows it over other skhd lines bound to the same command.

## Boundaries
- Never overwrite user `yabairc` or `skhdrc` content outside TilePilot-managed markers.
- Never take Caps Lock from another tool. A Caps Lock layer adds its Caps Lock → F18 UserKeyMapping entry only when no other remap, Raycast Hyper Key, or Karabiner owns Caps Lock, and TilePilot removes only that entry (also at launch after a crash).
- Never start yabai/skhd or request a macOS permission before an explained, explicit user action; passive checks must use non-prompting APIs.
- Never persist MegaMap or desktop screenshots to disk.
- Do not hand-edit generated `.build`, `dist`, or `graphify-out` contents; regenerate them with their owning command.
- Do not commit signing passwords, Apple IDs, notary credentials, or local keychain details. Release credentials belong in Keychain profiles/environment variables.
- Do not change SIP, install/load the yabai scripting addition, notarize, publish, tag, or create a GitHub release unless explicitly requested.
- Preserve unrelated dirty-worktree changes. Do not reset or restore files you did not own.

## Known issues
- The selected Command Line Tools compile XCTest bundles but list/execute zero tests. Run XCTest with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` and check the executed count.
- No project SwiftFormat/SwiftLint configuration exists; repo-wide `swift format lint` emits thousands of default-style warnings and is not a usable gate. Public CI only builds and runs the tests.
- Bundled skhd 0.3.9 builds with an existing deprecated FSEvents warning and an unused-function warning. `prepare_bundled_helpers.sh` builds it without `-g` and compiles and links in two steps, so every checkout produces the same bytes: TilePilot reinstalls and restarts yabai and skhd whenever a helper's manifest checksum changes, so a varying build would restart them on every switch between dev and release builds.
- One skhd line that fails to parse makes skhd load no hotkeys at all. `~` is skhd syntax, not a key: write the backtick key as `0x32`.
- Native full screen is unsupported with an active Work Area: containment can pull a window out of full screen. The user chose title-bar double-click (zoom, then fit to the Work Area) instead; do not spend effort on full-screen support unless asked.
- Do not restart yabai while the Mac is locked: it comes back without Accessibility references for existing windows (`has-ax-reference` false, empty role, `can-move` false, stale frames). Work Area containment falls back to Accessibility and window-server frames for such windows, but other features degrade until yabai restarts while unlocked. skhd quits at launch on a locked screen (loginwindow holds Secure Keyboard Entry). TilePilot's automatic helper starts and upgrades therefore wait for `LoginSession.blocksHelperStart` to clear, and an unlock retries a skhd that quit that way. Checks right after an unlock have read running helpers as stopped, so automatic starts only `launchctl kickstart` stopped helpers (`startStoppedManagedServices`) and never stop a running one.
- With SIP on, yabai can't switch desktops on macOS 27: 7.1.19–7.1.25 fake a swipe in the pre-27 event format and still report success. Default ⌥1–9 therefore open `tilepilot://desktop/N`, and `focusDesktopInternal` checks the desktop became visible before trusting any attempt. Moving windows between desktops or displays with SIP on needs yabai 7.1.25+; ⇧⌥1–9 use `window --space N --focus` so the desktop follows the window.
- yabai's direction commands (`window --focus/--warp/--swap <dir>`) only find tiled neighbours, so they do nothing on floating grids. Default ⌥J/K/I/L add `|| open -g tilepilot://feature/action.focus-*`, and Focus Left/Right/Up/Down then pick by position and front-to-back order (`DirectionalFocusPlanner`). `runFeatureControl` won't run a feature's skhd line that opens that feature's own link: it would loop.
- Menu bar icon (`AXExtrasMenuBar`) frames point at the active display's bar even when the icon is only drawn on another display (most third-party icons live on the main display's bar). Confirm positions by hit test, matching the hit element's `AXIdentifier` or icon container, never just the pid. On an inactive bar an icon answers with its app's own `AXMenuBar`, the same role empty stretches answer with; see `docs/research/SYSTEM_BAR_FEASIBILITY.md`.
- yabai and skhd quit at launch without Accessibility (yabai also when Displays have separate Spaces is off, skhd when Secure Keyboard Entry is on). Managed LaunchAgents start them once, so a first approval needs a second Start; the reason lands in `~/Library/Application Support/TilePilot/Logs/<helper>.stderr.log` and `HelperStartFailureDiagnosis` reads it.
- This Mac cannot show a first install: dev and release builds share `com.klode.tilepilot.dev`, TilePilot already holds Accessibility and Screen Recording (system-wide TCC), and yabai/skhd already run from TilePilot's own copies. Rehearse first installs in a fresh macOS VM.
- yabai/skhd Accessibility grants belong to the file path, so TilePilot's copies in `~/Library/Application Support/TilePilot/bin` keep theirs across rebuilds, while any other copy needs its own. System Settings lists same-name entries sorted by path with nothing else to tell them apart, and `tccutil` can't remove path entries; check `/Library/Application Support/com.apple.TCC/TCC.db` after removing one.
- TilePilot is an `LSUIElement` app without an App Nap opt-out. A key-press action waiting on one yabai command measured 225–552 ms while napped and 94–157 ms with App Nap off (the command alone takes about 10 ms from a shell); hold a `ProcessInfo` activity around latency-sensitive command chains that a key press starts.
- Live-test the event tap with a listen-only `.tailAppendEventTap` session tap plus events posted at `.cghidEventTap`. Set every synthetic event's flags explicitly: a posted shortcut leaves the system flag state at its modifiers until the next event, and events built from a stateful source copy them. Before posting a test click, check which window is on top at that point; other apps' windows can cover TilePilot's. Before posting any key, check the screen isn't locked (`lsappinfo front` names loginwindow): keys would land in its password field.

## Maintenance
When you complete a task and discover this file is wrong or missing something an agent would need, update it. Keep it under 150 lines: prefer correcting existing lines over adding new ones. Do not add one-off fixes, task-specific notes, or anything already obvious from the code.
