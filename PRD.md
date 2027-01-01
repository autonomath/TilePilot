# TilePilot - Product Requirements Document (v1.5)

## Document Control
- Version: 1.5
- Date: 2026-12-31
- Status: Active development
- Platform: macOS (direct distribution, non-App-Store)

---

## 1) Product Summary

TilePilot is a native macOS menu bar app for controlling windows and desktops, through:
- live visibility into desktops and windows
- click-first actions
- safe config management
- guided setup and recovery

### North Star
- TilePilot lists, moves, and focuses windows and listens for shortcuts itself. `yabai` only tiles, and runs only while something is tiled. `skhd.zig` is a fallback for shortcuts.
- Make the product usable without terminal-first habits.
- Prefer truthful degraded states over optimistic but wrong UI.
- Use user language first: desktops, windows, floating, tiled, right-click menu.

### Locked Product Decisions
- End users should not need Homebrew or Xcode Command Line Tools.
- TilePilot ships a bundled `yabai` and installs/manages it per-user. It also ships `skhd.zig`, which it runs only for shortcuts it can't listen for, or when the user picks it.
- Guided Setup is the primary onboarding and recovery flow.
- Unsupported scripting-addition / SIP-dependent features are not part of the supported product path.
- MegaMap screenshots are memory-only. They are not persisted to disk.
- `Actions` and `Shortcuts` are one combined product surface.
- `Window Picker` is the supported one-shot picker for arranging a small recent set without acting on the whole desktop.
- `Templates` and `Work Sets` are separate concepts:
  - Templates save floating layout geometry.
  - Work Sets save same-desktop task membership and can optionally own layout.

---

## 2) Current Product State

## 2.1 Shipped Baseline
- Native menu bar app shell with left-click main window and right-click action menu.
- Main tabs:
  - `Tiling`
  - `Layouts`, with `Templates` and `Work Sets`
  - `Work Area`
  - `Focus`
  - `Mouse`
  - `Shortcuts`, with `All Actions` and `Keyboard Layers`
  - `Settings`, with `General` and `Config Files`
- Bundled helper install and management:
  - install bundled helpers into the user account
  - manage per-user LaunchAgents
  - start/restart helper services in-app
- Guided Setup:
  - auto-opens when essential setup is incomplete
  - manual reopen from `Settings` and the menu bar
  - covers Accessibility, Start at Login, Mission Control review, and optional Screen Recording for MegaMap
  - adds installing and starting `yabai` only once something is tiled
- Live state:
  - displays, desktops, windows
  - read from macOS directly, with tiling state from `yabai` while it runs
  - desktop overlays and mini-map views
- MegaMap:
  - screenshot-based desktop view
  - RAM-only capture cache
  - optional Screen Recording for real screenshots
  - synthetic fallback when Screen Recording is unavailable
- Window behavior controls:
  - desktop tiling on/off
  - app defaults
  - app rules
  - hover focus
  - cursor follows focus
  - what dropping one tiled window on another does
  - global tiling spacing controls
- Unified actions and shortcuts:
  - feature-backed actions
  - imported `skhdrc` entries
  - pinning to the right-click menu
  - shortcut recording and editing, including mouse buttons
  - a shortcut can be pressed twice, followed by a second key, or limited to some apps
  - apps where every shortcut is off, ⌘Q twice to quit, and keys that press other keys
- Window Picker:
  - one of the `Tools` in `Shortcuts`
  - current-desktop recent-window picker
  - tiles the picked windows, puts them in a Floating Grid, or fills a Template
  - starts with Floating Grid, later with the mode used last
  - remembers the user's preferred selected count after first use
  - shows window titles prominently when they differ from app names
  - supports row and preview reordering
  - previews the resulting grid with app icons and placement numbers
  - fills spare floating-grid cells by vertically expanding nearby windows
- Undo and Redo for arrangements, up to 20 steps
- Notes on screen that say why a shortcut did nothing
- Focus controls:
  - Solo Window and Backdrop, with one cover color for both and the Window Picker
  - badges
  - outline overlay
  - outline width
  - global tiling spacing controls
- Templates:
  - draw, move, resize, split, duplicate, delete, and z-order slots
  - import current desktop layout from live window geometry
  - constrain slots to exact app-name allow-lists
  - expose saved templates as dynamic actions
- Work Sets:
  - same-desktop task groups scoped by display/desktop context
  - multi-lane board for splitting imported visible windows into sets
  - direct window focus from lanes and palette
  - cycle action
  - optional per-set backdrop
  - optional missing-app launch and minimized-window restore
  - layout modes: Floating, Tile Work Set, Apply Template
- Config management:
  - managed `yabairc` / `skhdrc` sections
  - backups and restore flows
  - raw file editing in `Config Files`
- Contextual help:
  - an ⓘ beside each section title opens its explanation, with a diagram where text alone is not enough
  - Work Area, templates, Work Sets, and keyboard layers explain themselves at the top of their page until they are in use
- Signed/notarized DMG release flow.

## 2.2 Important Recent Behavior Decisions
- Main layout actions now use outcome-based naming:
  - `Float All Windows`
  - `Tile All Windows`
  - `Floating Grid`
  - `Retile & Balance`
- `Rebalance Tile Sizes`
- `Window Picker`
  - chooses a subset first, then tiles it, puts it in a Floating Grid, or fills a compatible Template
- Legacy `Auto Layout` naming is no longer a primary concept.
  - old aliases map to the floating-grid action
- Legacy `bootstrap.sh` is treated as a reset/helper script, not a normal first-class layout action
- Map cleanup hides limited/minimized/helper/backdrop junk when enabled
- MegaMap should reuse last in-memory captures within the current app session only
- Floating Grid should prefer compact grids with fewer empty cells:
  - examples: 6 -> 2 x 3, 9 -> 3 x 3, 12 -> 3 x 4
  - spare cells are filled by vertical spans instead of left empty
- Picker row order is placement order.
- The picker should remember selected count, not a specific set of windows.

## 2.3 Known Product Gaps
- The Tiling tab still needs stronger find-and-act workflows for large desktop/window sets
- MegaMap capture timing and desktop association need more hardening under fast desktop switching
- The combined `All Actions` page is much better, but still needs curation and simplification
- Some helper or transient windows still require ongoing heuristics to avoid visual junk in maps/overlays
- Work Sets layout modes are powerful but need continued simplification and reliability hardening

---

## 3) Product Requirements (Current)

## 3.1 Setup and Recovery
- TilePilot must install and manage bundled helper binaries without requiring Homebrew, Terminal, or Command Line Tools on end-user machines.
- Guided Setup must be the primary path whenever essential requirements are missing.
- Essential setup blockers:
  - TilePilot has no Accessibility access
  - while something is tiled, `yabai` isn't installed or doesn't run
- Recommended but non-blocking setup items:
  - Start at Login
- Optional feature-specific setup:
  - Screen Recording for MegaMap screenshots
  - Mission Control review
- Returning from external settings or permission prompts must trigger automatic recheck.

## 3.2 Live State and Degraded Truthfulness
- TilePilot must prefer correct live state over stale or optimistic assumptions.
- `yabai` being off is normal while nothing is tiled. If a desktop is set to tile and `yabai` doesn't answer, the UI must say so and offer to start it.
- Without Accessibility access for TilePilot, the UI must say that windows can't be moved and route users to Guided Setup.
- Windows shown in maps/overlays should exclude obvious junk surfaces when the cleanup setting is enabled:
  - minimized windows
  - app-hidden windows
  - stale/helper windows
  - backdrop/dialog surfaces
  - transient child dialogs when a larger real sibling exists

## 3.3 Main Window
- At most seven tabs. Their names are everyday words. A feature with a name of its own is a page or a card inside one of them, except Work Area.
- A tab has one page or two. With two, a switch at the top goes between them, and the tab reopens on the one shown last.
- A setting has one home. Other places may switch it, and they link there.
- `Tiling` comes first. It should support:
  - seeing displays and desktops in a way that matches physical layout vertically
  - turning tiling on or off for one desktop, and choosing which apps stay out
  - jumping quickly to desktops and windows
  - obvious recovery when helpers or permissions are missing
- Degraded states must always show a visible recovery path, not subtle or low-contrast links.

## 3.4 MegaMap
- MegaMap is a manual, higher-resolution desktop overview.
- Real screenshots require Screen Recording.
- Without Screen Recording, MegaMap must show a clear synthetic fallback.
- Screenshots must remain in RAM only and never be persisted to disk.
- MegaMap should reuse already captured screenshots within the current app session.
- Each desktop tile should show capture age in relative form.
- Refresh actions must be explicit:
  - refresh one desktop
  - refresh all desktops

## 3.5 Actions and Shortcuts
- `All Actions`, in the `Shortcuts` tab, is the single product surface for:
  - first-class feature actions
  - imported shortcuts
  - right-click menu pinning
- User-facing action naming must describe outcomes, especially final floating vs tiled state.
- Action names are short, never sentences. What an action does shows while the pointer is over its row.
- What the user has pinned to the right-click menu comes first. It is their own selection and not a category, so it looks different and is always in view, in the menu's order, where pins can be moved, removed, and added.
- Actions are grouped into categories that open and close. Category headings are larger than the rows inside.
- The first category, `Tools`, groups Solo Window, Backdrop, Window Picker, MegaMap, Work Area, and Hold to Move & Resize. It starts open, the others closed.
- Direction keys for focus, move, swap, and resize are one category, `Keyboard-Only Tiling`, with one row each.
- The menu bar icon's menu is one list the user controls. Below it are only contextual Undo & Redo and the TilePilot controls.
- Switches in that list are pins like any other. `Quick Settings` is their category: tiling, Desktop Scrub, both focus settings, badges, outlines, and the Work Area menu bar. All start pinned, and each can have a shortcut or a layer key. The tiling switch names the one desktop it affects.
- Legacy shortcut/script entries should resolve to current user-facing names where TilePilot can confidently map them.
- Unknown custom commands stay together in `Your Own Shortcuts`, apart from first-class actions.
- `Shortcut Settings`, after the categories, holds what applies to every shortcut. Options of a single shortcut open from its row.
- Everything about shortcuts is saved in `skhdrc`, in a form skhd.zig can read too.
- All shortcut options are off by default. A shortcut nobody changed works as it did.
- While a shortcut waits for its next press, a short reminder says what to press.
- A shortcut, layer key, or menu command that can't do anything says why in a short note at the top of the screen. The edge of a desktop needs no note, and neither does a shortcut that did something else instead.
- Every tool must be:
  - shortcut-assignable
  - pinned by default, removable and reorderable like any other pin in both right-click menus
  - usable without going to a tab first

## 3.5.1 Window Picker
- The picker must operate on the current desktop only.
- It must show controllable current-desktop windows in front-to-back order.
- It must default to `Floating Grid` until another mode has been used.
- First use must select the first 4 eligible windows.
- Later opens must select the first N eligible windows where N is the user's last selected count.
- Users must be able to:
  - click rows to select or unselect windows
  - reorder windows from the list
  - reorder windows from the preview grid
  - see placement numbers in both list and preview
- The preview must show:
  - grid shape
  - app icons
  - placement numbers
  - vertical spans used to fill spare cells
- Window titles must be treated as primary identity when they are useful:
  - browsers and terminals should show the page/session title prominently
  - duplicate app-name titles such as `OpenCode` / `OpenCode` should not be repeated
- Tiled mode:
  - gives each selected window a tile, in placement order
  - floats the other windows on the desktop where they are
  - leaves TilePilot's own window out of the list, because yabai can't tile it
- Floating Grid mode:
  - keeps selected windows floating
  - places exact frames
  - supports AX-only windows when Accessibility can move/resize them
- Template mode:
  - applies selected windows to compatible saved template slots
  - keeps selected windows floating for exact placement
  - leaves unselected windows unchanged

## 3.5.2 Undo for Arrangements
- Covers whatever arranges a whole desktop: `Tile All Windows`, `Float All Windows`, `Floating Grid`, `Retile & Balance`, templates, the window picker, Work Sets, and turning a desktop's tiling on or off.
- Puts back positions, tiles with their sizes, and which window covers which. Windows that were taken from another desktop or out of the Dock go back there.
- Leaves alone what someone did to a window since: moved to another desktop, minimized, opened, or closed.
- Acts on the latest arrangement among the desktops in view, so nothing changes out of sight.
- The keyboard stays with the window in use.
- Undoing is itself undoable with `Redo Arrangement`.

## 3.5.3 Focus Modes

Both modes are available from the menu bar icon and window badges. The Focus tab has their settings and all four shortcuts. Searching for `Focus Modes` in Shortcuts shows both tools and the two actions that move the backdrop. Upgrades preserve existing shortcuts.

### Solo Window
- Center the focused window at its current size and cover the rest. Hold Option to peek. Escape, a click on the background, or a second invocation returns the window.
- Keep its own appearance, peek, follow-focus, and display preferences. The default shortcut is ⌃⌥F.

### Backdrop
- Use ⌃⇧⌥C to toggle the backdrop, ⌃⇧⌥↓ to reveal another window, and ⌃⇧⌥↑ to cover one. Starting behind the front window and moving back twice must keep the front three windows visible.
- Place an opaque layer behind the window in use on this desktop. Keep the windows in place, with their stacking order, keyboard focus, and tiled or floating state intact.
- Move the layer back or forward by one ordinary window per press. Keep at least one window in front. The number in the corner follows the live stack.
- Provide assignable actions and corner buttons for showing one more window, covering one, and dismissing the layer. Clicking the blank area leaves it in place.
- Each desktop keeps its own backdrop. Clear it when the last window in front disappears or a new layout takes over. Its opacity is set in the Focus tab.

### Cover Color
- Solo Window, Backdrop, and the Window Picker share one color, set in the Focus tab. A new Work Set starts with it and can have another.
- A Work Area's background keeps a color of its own, black at first.

## 3.6 Tiling, Focus, and Mouse
- `Tiling` owns everything about tiled windows:
  - desktop tiling
  - app rules/defaults
  - screen edge padding and the gap between tiled windows
  - what dropping one tiled window on another does
- `Focus` owns what helps someone concentrate or tell windows apart:
  - Solo Window and Backdrop
  - badges, outlines, outline width, and their colors
- `Mouse` owns what the pointer does:
  - Hold to Move & Resize
  - Desktop Scrub
  - hover focus and a pointer that follows focus
- UI wording should stay short, concrete, and outcome-focused.

## 3.7 Templates
- Templates are floating exact-slot layouts.
- They are scoped by display shape rather than a single real desktop.
- Users must be able to:
  - create, rename, duplicate, delete, and apply templates
  - draw slots
  - split slots vertically or horizontally
  - duplicate slots
  - control slot z-order
  - import the current desktop layout
  - assign exact app-name allow-lists to slots
- Importing current desktop layout must use current live window geometry, not stale cached UI state.
- Applying a template must affect the current desktop only.
- Extra eligible windows are left unchanged.
- Constrained slots are filled before unconstrained slots.

## 3.8 Work Sets
- Work Sets are desktop-scoped same-desktop task groups.
- They save:
  - membership
  - ordering
  - primary/front window
  - optional backdrop
  - optional missing-app launch
  - layout mode
- The Work Sets tab must present a multi-lane board for the selected desktop scope.
- Import Visible Windows must create a starting set from real front-to-back order.
- Users must be able to:
  - create empty sets
  - drag windows between sets
  - keep a window in more than one set
  - click a member or palette item to focus it
  - cycle through sets by action/shortcut
  - assign windows to sets from badge/right-click surfaces
- Activation must support:
  - Floating: bring saved members forward without moving/resizing them
  - Tile Work Set: tile only resolved members and leave non-members floating
  - Apply Template: place resolved members into a linked template
- Minimized saved members should be restored during activation.
- If `Launch Missing Apps` is enabled, missing non-running apps should launch once and activation should continue after a short refresh window.
- Work Sets must remain visible after display-primary changes by matching scopes using practical display identity, including ratio/resolution where needed.

## 3.9 Config Safety
- TilePilot-managed config edits must preserve user content outside managed sections.
- Backups and restore must remain available through the product UI.
- First-save behavior must backfill existing unmanaged config when adopting new controlled settings such as spacing or yabai mouse controls.

## 3.10 Contextual Help
- Explanations live behind the ⓘ beside the section they explain, not in settings copy and not in a separate tab.
- Work Area, templates, Work Sets, and keyboard layers are new to most people. Their pages start with one sentence, a picture of before and after, and a button that sets one up.
  - That is open until the feature is in use, or until someone closes it. Then one line is left, such as "What is a Work Area?", which opens it again.
  - It never closes while someone is using the page, so nothing moves under the pointer.
  - An update leaves it closed for features already in use.
- The first-launch tour names all seven tabs, then those four features.
- Help must explain:
  - desktop auto-tiling
  - app rules
  - mouse dragging
  - focus/cursor behavior
  - desktop scrub
  - the Work Area, its menu bar, and windows that can't fit
  - right-click menu pinning
  - floating vs tiled layout outcomes
  - Templates vs Work Sets
  - Window Picker
  - Work Set activation and layout modes

---

## 4) Decisions That Made Older PRD Items Irrelevant

The following older assumptions are no longer current product direction:

- **Homebrew / Terminal installer as the primary setup path**
  - replaced by bundled helper installation
- **Separate `Actions` tab**
  - replaced by `All Actions` in the `Shortcuts` tab
- **Separate `Overview`, `Behaviors`, and `Appearance` tabs**
  - their settings went to `Tiling`, `Focus`, and `Mouse`
- **SIP / scripting-addition repair as a supported setup goal**
  - removed from supported product path
- **Persistent MegaMap screenshot cache on disk**
  - explicitly rejected for privacy reasons
- **`Auto Layout` as a primary product action name**
  - retired in favor of direct floating-grid naming
- **`Bootstrap` as a normal layout action**
  - now treated as legacy reset plumbing only

These should not drive new roadmap work unless product direction changes again.

---

## 5) Suggested Next Steps

## 5.1 Priority 1 - Find and Act on a Window
- Add strong search/filter to the window list in `Tiling` for app/title/window ID
- Add row-level quick actions where useful:
  - focus
  - jump to desktop
  - float
  - tile
  - bring to front
- Add a lower-noise “current desktop only” or similar focused mode

Why:
- This is the biggest remaining daily-use gap
- The core data and actions already exist
- It improves discoverability without expanding setup complexity

## 5.2 Priority 2 - All Actions Curation
- Distinguish legacy aliases from first-class TilePilot actions
- Add better descriptions/examples for high-value layout actions and mouse controls
- Keep the recent-window picker prominent as the bridge between manual selection and keyboard-triggered tiling
- Keep right-click menu editing obvious and bounded

Why:
- The surface now works, but still feels heavier than it should
- This is the most visible “product polish” gap after setup

## 5.3 Priority 3 - MegaMap Reliability Hardening
- Continue improving desktop-switch capture timing
- Add better internal diagnostics for capture-to-desktop mismatches
- Keep fallback behavior explicit when a desktop could not be refreshed
- Preserve privacy constraint: no disk caching

Why:
- MegaMap is valuable, but users notice correctness bugs immediately

## 5.4 Priority 4 - Contextual Help Coverage
- Keep the ⓘ explainers current for:
  - Window Picker
  - Templates
  - Work Sets layout modes
  - desktop auto-tiling
  - app rules
  - hover focus
  - right-click menu pinning
  - floating vs tiled outcomes for layout actions
- Add richer visuals where text is still doing too much work

Why:
- The product now has several powerful concepts that need teaching where they are used
- These explainers should clarify concepts next to their controls without reintroducing jargon

## 5.5 Priority 5 - Ongoing Window/Junk Heuristic Hardening
- Keep tightening overlay/map exclusion heuristics for:
  - transient dialogs
  - backdrop surfaces
  - app helper windows
  - weird window-manager mismatches

Why:
- This is a recurring correctness issue in real usage
- It should remain narrow, generic, and non-app-specific where possible

---

## 6) Non-Goals (Still Intentionally Out of Scope)

- Full semantic editor for arbitrary `yabairc` / `skhdrc`
- Continuous automation that overrides user intent
- Full graphical tiling-tree editor
- In-app SIP modification or Recovery Mode workflows
- Shipping advanced scripting-addition-dependent desktop/window features as part of the core supported product
- Persisting MegaMap screenshots to disk

---

## 7) Success Criteria for the Next Cycle

- New or migrated users can recover from missing helpers/permissions using Guided Setup without terminal knowledge
- Users can find and act on a specific window quickly from `Tiling`
- Main layout actions are understandable without prior `yabai` vocabulary
- Users can pick a recent subset, understand the preview, reorder it, and apply a grid without acting on the whole desktop
- Users can distinguish Templates, Work Sets, and the recent-window picker without reading implementation details
- The right-click menu feels intentionally curated, not accidental
- MegaMap remains privacy-safe while becoming more reliable within a session
- The product stops accumulating legacy naming that conflicts with current behavior
