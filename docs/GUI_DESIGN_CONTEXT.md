# TilePilot GUI And Design Context

This document captures the UI and design context that can be derived directly from the current codebase. It is intended as an implementation-facing brief for engineers and coding agents, not as a product marketing document.

This is code-derived context only. It reflects the app as implemented, including historical user-driven wording decisions that now live in source.

## Summary

- TilePilot is a native macOS SwiftUI menu bar app with one main dashboard/settings window and one separate immersive `MegaMap` window.
- The main UI uses a tabbed shell with `NavigationStack` + `ScrollView` + vertically stacked `GroupBox` cards.
- Overlay badges and outline wireframes are drawn outside the main window using `NSPanel` helpers.
- There is no centralized design token or theme system. Most visual decisions are defined inline in feature views.
- The main reusable UI primitives are:
  - map window palette
  - desktop badge and outline overlay system
  - empty state view
  - MegaMap HUD button and notice styling
  - contextual help (ⓘ) buttons and their popovers
  - shortcut recorder field
  - wrapping flow layout

## Information Architecture

Main shell entry point:

- `Sources/TilePilot/TilePilotApp.swift`

Current top-level tab order, with the pages of each tab:

1. `Tiling`
2. `Layouts` (`Templates`, `Work Sets`)
3. `Work Area`
4. `Focus`
5. `Mouse`
6. `Shortcuts` (`All Actions`, `Keyboard Layers`)
7. `Settings` (`General`, `Config Files`)

Tabs and pages are in `Sources/TilePilot/Models/TilePilotPages.swift`. Tab names are everyday words, so someone new can guess where a thing is. Invented names, such as Work Sets, sit one level down beside their explanation. Work Area is the exception.

`PageScaffold` draws the row at the top of a page: the switch between a tab's pages in the middle, the line that opens a feature's explanation on the left, and a control for the whole tab on the right. Going back to a tab shows the page it had last.

Main screen roles:

- `Tiling`
  - files: `TilingDashboardView.swift`, `AppRulesCard.swift`, and `TiledWindowsCard.swift` in `Sources/TilePilot/Features/Tiling`
  - purpose: live map with a tiling switch per desktop, app rules (default for new windows plus per-app Tiling and Keep on Top), spacing and dropping of tiled windows, a window list, degraded-state messaging
- `Layouts` → `Templates`
  - file: `Sources/TilePilot/Features/Templates/TemplatesDashboardView.swift`
  - purpose: custom floating slot layouts, current-desktop import, per-slot app allow-lists, z-order control, template actions
- `Layouts` → `Work Sets`
  - file: `Sources/TilePilot/Features/WorkSets/WorkSetsDashboardView.swift`
  - purpose: desktop-scoped window groups, board-style membership editing, backdrop controls, layout modes, launch/restore options
- `Work Area`
  - file: `Sources/TilePilot/Features/WorkArea/WorkAreaDashboardView.swift`
  - purpose: per-display placement rectangle, containment, the mirrored menu bar, and exceptions
- `Focus`
  - file: `Sources/TilePilot/Features/Focus/FocusDashboardView.swift`
  - purpose: Solo Window and Backdrop with their shortcuts, the cover color they share, outlines and badges with a live preview
- `Mouse`
  - file: `Sources/TilePilot/Features/Mouse/MouseDashboardView.swift`
  - purpose: Hold to Move & Resize, Desktop Scrub, hover focus, and a pointer that follows focus
- `Shortcuts` → `All Actions`
  - file: `Sources/TilePilot/Features/Shortcuts/ShortcutsDashboardView.swift`
  - purpose: searchable control catalog, shortcut recording/testing/editing, right-click menu pinning, ordering, dynamic actions for Templates and Work Sets
- `Shortcuts` → `Keyboard Layers`
  - file: `Sources/TilePilot/Features/Shortcuts/KeyboardLayersCard.swift`
  - purpose: trigger keys (Tab, Caps Lock, the right mouse button, and others) and what each second key does
- `Settings` → `General`
  - file: `Sources/TilePilot/Features/System/SettingsDashboardView.swift`
  - purpose: status summary, essentials (collapsed when everything is ready), app update, performance, advanced editors and logs
- `Settings` → `Config Files`
  - file: `Sources/TilePilot/FilesDashboardView.swift`
  - purpose: split-view editor/browser for config and referenced scripts

Supporting modal/window surfaces:

- `Guided Setup`
  - file: `Sources/TilePilot/Features/System/SetupGuideView.swift`
  - presented as a sheet from the main app
- `MegaMap`
  - file: `Sources/TilePilot/Features/Megamap/MegamapWindow.swift`
  - separate `NSWindow`, not another tab
- `Window Picker`
  - files:
    - `Sources/TilePilot/RecentWindowTilerWindowController.swift`
    - `Sources/TilePilot/Features/RecentWindowTiler/RecentWindowTilerPickerView.swift`
  - separate picker `NSPanel` opened by the `Window Picker` action
  - shows current-desktop recent windows, a reorderable list, and a reorderable preview of the result
- Notes on screen
  - file: `Sources/TilePilot/Shared/ScreenNotice.swift`
  - one small click-through panel at the top center of the screen in use: why a shortcut did nothing (orange triangle, 4 seconds), what to press next, or that yabai is starting
  - one short sentence with the reason, no buttons
- Work Area menu bar (System Bar)
  - files: `Sources/TilePilot/Features/SystemBar/SystemBarController.swift`, `SystemBarView.swift`
  - non-activating `NSPanel` drawn with AppKit directly above (or inside the top of) a Work Area; looks like the real menu bar, never a TilePilot-styled surface

## Visual Language

### Typography

- Typography is fully system-based.
- No custom font family is used.
- Common hierarchy:
  - titles: `.title2`, `.title3`, `.headline`
  - row and card labels: `.subheadline.weight(.semibold)` or `.caption.weight(.semibold)`
  - support and explanation text: `.caption`, `.caption2`, `.body` with `.foregroundStyle(.secondary)`
  - config and diff content: monospaced system fonts

### Layout And Containers

- `GroupBox` is the default containment pattern for settings and dashboard cards.
- There is no shared spacing constant layer. Repeated values appear inline:
  - outer vertical rhythm is usually `16`
  - internal card spacing is usually `8`, `10`, or `12`
  - rounded corners are usually `8` or `10`
- Secondary surfaces usually use:
  - `Color.secondary.opacity(0.035 ... 0.08)`
  - `RoundedRectangle(cornerRadius: 8 or 10)`
- Small status chips use `Capsule()` with low-opacity tinted fills.

### Buttons And Controls

- Buttons are intentionally compact.
- Common button styles:
  - primary CTAs: `.buttonStyle(.borderedProminent)`
  - secondary actions: `.buttonStyle(.bordered)`
  - contextual inline actions: `.buttonStyle(.borderless)` or `.plain`
- Dense settings controls often use `.controlSize(.small)` or `.mini`.
- Numeric settings prefer:
  - compact `TextField`
  - explicit unit label
  - adjacent `Stepper`

### Semantic Color Mapping

- Blue means:
  - tiled
  - selected
  - focused
  - primary action
- Orange means:
  - floating
  - warning
  - fallback
  - transient attention
- Gray or warm brown means:
  - limited-control windows
- Green and red mean:
  - success
  - error

## Shared UI Primitives

- Empty state:
  - file: `Sources/TilePilot/Shared/EmptyStateView.swift`
  - centered SF Symbol, title, secondary message, no decorative flourish
- App name with icon:
  - file: `Sources/TilePilot/Shared/AppNameWithIconView.swift`
  - 16px app icon plus app name
- Map window palette:
  - file: `Sources/TilePilot/MapWindowPalette.swift`
  - tiled windows use one blue family
  - floating and limited windows use warm per-window families derived from window ID
- Contextual help:
  - file: `Sources/TilePilot/Shared/ContextHelp.swift`
  - `ContextHelpTopic` holds every explanation (title, summary, points, optional diagram)
  - `HelpSectionLabel` puts the ⓘ beside a GroupBox title; `ContextHelpButton` works anywhere else
  - clicking the ⓘ opens a popover: 420 pt wide for text, 680 pt wide when it shows a diagram
- Explanations of unfamiliar features:
  - files: `Sources/TilePilot/Models/FeatureIntro.swift`, `Sources/TilePilot/Features/Shared/PageScaffold.swift`
  - one sentence, a picture of before and after, a prominent button that sets the feature up, and `More Details` with the text of its ⓘ topic
  - open until the feature is in use, or until someone closes it. What is left is one quiet line, such as `What is a Work Area?`
  - decided when the page appears, so it never closes under the pointer
- Shortcut recorder field:
  - file: `Sources/TilePilot/Shared/ShortcutRecorderField.swift`
  - one rounded field shows the shortcut or "Record Shortcut"; click to record, × to clear; spelled-out keys live in the tooltip
- Wrapping flow layout:
  - file: `Sources/TilePilot/Shared/WrappingFlowLayout.swift`
  - places views left to right at their natural size and wraps; the mini-map uses it for displays and desktop cards
- Desktop badge and outline overlays:
  - files:
    - `Sources/TilePilot/WindowBadgeView.swift`
    - `Sources/TilePilot/WindowBadgeOverlayController.swift`
- MegaMap HUD styling:
  - file: `Sources/TilePilot/Features/Megamap/MegamapWindow.swift`

## Screen-Specific Notes

### Tiling

- Light dashboard surface, in this order: desktops, app rules, tiled windows, and the window list, which is closed until opened.
- The map uses white cards with thin black borders and tiny wireframes. Displays sit side by side when they fit, and desktop cards grow (up to 1.6 times their base size) to use the row.
- `Tiling on all desktops` and `Open MegaMap` sit at the right of the card's title row. While only some desktops tile, neither side of that switch is chosen.
- Desktop cards include state pills like `Focused` and `Visible`.
- App Rules is the only place app rules are listed: the default for new windows (Float or Tile), then every app with a rule and every open app in two columns read top to bottom, each with a Tiling menu and a Keep on Top checkbox, then a field to add a rule for an app that isn't open. Changes save on their own.
- Tiled Windows has the drop-on-another-window picker, padding, and gap beside a small preview, drawn to scale for a 1440 pt wide display.
- Window rows show one state pill (Floating, Tiled, or Limited; click to switch) plus an app-rule pill only when the app has a rule. The row's ⋯ menu sets floating or tiled, the app rule, and Keep on Top.
- Degraded or stale states use orange-tinted banners with explicit recovery actions.

Mini-map details:

- desktop chrome uses white fill around `0.94` opacity with black `0.12` stroke
- hover title bubble is almost-black with rounded corners, white text, and subtle white stroke
- per-desktop tiling control is a capsule split toggle with blue selected state and white text
- there is a literal `Jump` button next to desktop number

### Mouse

- Hold to Move & Resize comes first as a full-width card: the live summary sentence and on/off switch, Move and Resize columns of key chips (⇧ fn ⌃ ⌥ ⌘) side by side, the pixel threshold field, a Bring to Front checkbox, then warnings for clashing keys.
- Then Desktop Scrub, then Pointer & Focus.
- Rows use `Grid` so pickers sit next to their labels.
- Hold to Move & Resize copy is plain-language and gesture-based: hold keys, move the pointer, let go.

### All Actions

- Three parts, in this order: what the user has pinned, every action by category, and what applies to all shortcuts (`Shortcut Settings`). With the categories closed, all of it fits the window without scrolling.
- `Right-Click Menu` (`RightClickMenuPanel`) is first and looks different, because it isn't a category: a light accent tint that nothing else has, no arrow, and always open. Its pins are chips in the menu's order. Dragging moves one, with a mark where it will land. A click goes to its row, which lights up for a moment. The × takes it out. `Add` lists what isn't pinned, by category. Right-clicking a chip does the same without dragging. A new pin goes last. `Edit Pins…` in both menus comes here.
- `Tools` starts open and the other categories closed. What the user opens or closes is remembered.
- Category headings are larger than anything inside them (15 pt semibold over 13 pt rows), with an accent-colored icon, a few words on what's inside, and a count. Clicking anywhere on a heading opens or closes it.
- `Tools` is the first category: every feature with its own window or mode, all with equal weight (`TilePilotTool`). Each row has the tool's icon and ⓘ, its shortcut, a few words on what it does, and one way in: `Open` for a window, `Settings…` for a mode, and a switch if the mode stays on. A new feature of that kind belongs here, never on a card of its own.
- `Quick Settings` (`QuickSetting`) is the category for settings switched from a menu or by shortcut. Its rows look like those in `Tools` and all have a switch and `Settings…`. A new setting of that kind goes here and never straight into the menu.
- Tools and Quick Settings start pinned. The pin beside each one controls both the menu bar icon and the badge menu. Both menus use the same saved order. Solo Window targets the window in use before the menu opened or the window whose badge was clicked.
- Rows are one 30 pt line: pin, short name, shortcut recorder field, Run. Names, shortcuts, and heading summaries share columns, so everything lines up down the page.
- Nothing on a row is a sentence. The description and the link to the skhdrc line appear at the end of the row while the pointer is over it.
- Under Templates and Work Sets, rows leave out what the heading already says: the template's own name, `Activate Writing`. While open, their headings have `Edit…`, which goes to that tab.
- `Keyboard-Only Tiling` has one row each for Focus, Move, Swap, and Resize, with a recorder per direction. `Go to Desktop` and `Move Window to Desktop` work the same way, one recorder per desktop.
- `Your Own Shortcuts` holds skhdrc lines TilePilot doesn't recognize, named by what they run.
- `Shortcut Settings` holds what applies to every shortcut: apps where they are off, as chips with an Add App menu, ⌘Q twice as a switch, and remapped keys as pairs of recorder fields.
- A shortcut's own options open in a sheet from the ⋯ on its row or by right-clicking its keys: pressed once, twice, or followed by another key, and the apps it works in. A row that doesn't work everywhere says so in a small tag after Run.
- The menu bar icon's menu has `Pinned`, the user's one list, then available `Undo & Redo` commands and `TilePilot` controls. Setting boxes show both on and off states. Tiling names the desktop it affects, which from a badge is the one its window is on. App rules name the affected app.
- Search shows matching rows with their categories open. Names, categories, and shortcuts come first; descriptions count only when nothing else matches.
- Messages appear below the list so rows don't move under the pointer.
- First-class actions include dynamic template apply actions and Work Set actions.

### Focus Modes

Both tools appear together under Tools. A search for “Focus Modes” also finds Move Backdrop Back and Move Backdrop Forward in Arrange Windows. The Focus tab shows both side by side with their shortcuts and opacity. One card below holds the cover color that both and the Window Picker use.

- Solo Window centers one window. Escape or a click on the backdrop restores it. Holding Option lets the user peek.
- Backdrop leaves the windows in place. Its corner control shows the number of windows in front. + reveals one, − covers one, and × dismisses the layer. The buttons stay put under the pointer. With every corner occupied, the control collapses to a stack icon until hovered.
- The adjustable backdrop consumes clicks without taking keyboard focus. Each desktop keeps its own layer.

### Window Picker

- Separate compact panel, not a full tab.
- Modes are `Tiled`, `Floating Grid`, and `Template`. It opens with the mode used last, at first `Floating Grid`.
- List rows:
  - numbered by placement order
  - click toggles selection
  - drag changes placement order
  - useful window title is primary text; app name becomes secondary text
  - a long title is cut in the middle so that `Focused`, `Minimized`, and `Floating` stay readable
  - app/title duplicates should not render as repeated labels
- Preview:
  - shows the exact grid, tiles, or template slots
  - uses app icons and placement numbers
  - preview tiles are draggable to change order
  - spare grid cells are represented by vertical spans rather than blank holes
- Primary button should stay visually primary even when the panel loses focus.
- The picker remembers selected count, not selected window identity.

### Templates

- Management surface has a left-side template list and a right-side editor canvas.
- Import Current Desktop is a first-class action in the Templates tab.
- Canvas slots can overlap and have z-order.
- Slots display allowed app icons where configured.
- Slot app allow-lists are edited visually through app icons and exact app names.
- Applying a template is a floating layout operation, not a yabai tiled layout.

### Work Sets

- Board-style layout with one lane per Work Set for the selected desktop scope.
- Scope selection must stay understandable when displays are renamed, reordered, or primary display changes.
- Lane headers are dense; avoid cramming too many controls into a single row.
- Work Set member rows emphasize:
  - app icon
  - app name
  - window title
  - actionable status only when something needs attention
- Work Set controls include:
  - activate
  - layout mode: Floating, Tile Work Set, Apply Template
  - optional backdrop
  - optional Launch Missing Apps
- Live Layout previews should help users understand what activation will bring forward or place.

### Work Area

- A full-width header holds the primary control: "Use a Work Area on this display" with a large switch and the display picker; it is tinted with the accent color while the area is on. Below it, two columns: a fixed 400 pt left column holds the Size and Position card (a compact canvas at most 376 × 300 pt, numeric fields, size and position presets); the right column holds Menu Bar, Keeping Windows Inside, and Exceptions, so the settings are visible without scrolling at the minimum window size.
- The canvas is drawn to the display's shape: drag to move, drag edges to resize, drag outside to draw a new area. It shows window outlines only (never titles), the menu bar and Dock strips, and the mirrored menu bar's position.
- Containment controls stay visible but disabled until the display's Work Area is on. The menu bar switch works either way, so the bar can be turned off before the area is turned on; its icon options are disabled while it is off.
- Copy states outcomes: where windows end up and what keeps using the whole display.
- The header, Menu Bar, and Keeping Windows Inside each have an ⓘ with the longer explanation.

### Contextual help diagrams

- Diagrams share the website demo's look (`Features/Shared/AdvancedConceptExplainerViews.swift`): sample windows sit on a small dark desktop with a menu bar strip that names the state, are placed by fraction so they fill it, and are drawn like real windows (light title bar with the three window buttons and a centered title, 4 pt corners, content that suggests the app).
- Outlines say the window state: blue for tiled, orange for floating, the accent color for the focused window in focus diagrams. These match the maps' tiled and floating colors.
- Diagrams appear inside ⓘ popovers. Paired diagrams are 300 to 420 pt wide and 230 pt tall; diagrams without windows use a plain panel.

### Focus

- Solo Window and Backdrop sit side by side. Each starts with what it does, then its shortcuts to record in place, then its opacity and options.
- Cover Color is one color for both and the Window Picker. New Work Sets start with it.
- Outlines & Badges has its switches, width, and colors beside a live preview that redraws as they change.
- Units are explicit, currently `px` and `pt`.
- Compact numeric controls are preferred over long sliders for small integer-like settings.

### Config Files

- Only screen using `HSplitView`.
- Left pane is a searchable file browser.
- Right pane is the active editor and detail surface.
- Selected file rows use `accentColor.opacity(0.12)`.
- Editor and diff surfaces use monospaced text on subtle rounded gray backgrounds.

### General

- Order: status summary, Essentials, App Update, Performance, Advanced.
- The status summary is one row: status symbol, summary, Recheck, and `Run Guided Setup` (prominent when setup needs attention).
- Essentials collapse to one line when everything is ready; items that need attention and notes stay visible, ready items move into Details.
- Advanced areas are disclosure groups rather than separate screens; `Restore All Default Settings` lives at the bottom of Advanced.

### Guided Setup

- Two-column wizard layout.
- Left side is step list, right side is detail and actions.
- Fixed window-like size, not a narrow single-column sheet.
- Status is shown through both icons and labeled color chips.
- Primary, secondary, and skip actions are visually separated.

### MegaMap

- Only intentionally dark, immersive screen.
- Black overall background.
- Screenshot or synthetic tiles sit on light gray canvases.
- Top-left HUD notices use dark or tinted rounded pills.
- Inline controls use a custom dark/blue rounded HUD button style.
- Refresh affordance is a black translucent circular button at the bottom-right of a tile.
- Focused desktop gets a solid blue top stripe.
- Hover messaging appears as a black translucent capsule overlay.

## Window, Map, And Overlay Semantics

- Window state semantics are visually encoded consistently across maps and overlays:
  - tiled window = blue
  - floating window = orange
  - limited-control window = gray in desktop overlays, warm brown family in maps
- Mini-map and MegaMap wireframes are intentionally not affected by the desktop outline-width setting.
- Hover emphasis is intentionally strong and uses line-width multiplication rather than only subtle color changes.
- Window title fallback policy for maps:
  - prefer app name when title is blank
  - avoid filler like `Untitled`
- Maps and overlays are filtered to avoid junk surfaces:
  - fullscreen backdrop or dialog surfaces
  - limited, minimized, or helper windows when cleanup is enabled
  - transient dialog siblings such as small popup or modal surfaces attached to a larger real app window

Overlay behavior:

- badges and outlines are separate `NSPanel` layers
- outlines use full-precision rects and `strokeBorder`
- outlines are shown for all visible spaces, not only the focused display
- badge behavior is focused-window-oriented
- outline behavior is broader

Badge behavior:

- small capsule with semi-transparent fill
- left-click toggles float/tile when supported
- right-click opens pinned actions plus navigation items
- help text is product-language, not internal jargon
- badge colors:
  - focused floating = orange
  - focused tiled = blue
  - limited = gray

## Interaction And Copy Conventions

- Copy is direct, literal, and action-oriented.
- Labels avoid internal jargon when reasonable.
- UI language usually explains:
  - what the user can do
  - what the user will see happen
  - what to do next when something is wrong
- Preferred product phrasing patterns include:
  - `Run Guided Setup`
  - `Enable Screen Recording`
  - `Edit Pins…`
  - `Float All Windows`
  - `Window Picker`
  - `Floating Grid`
  - `Undo Last Arrangement` (in menus, what it undoes: `Undo Floating Grid`)
  - `Tile Work Set`
  - `Apply Template`
  - `Launch Missing Apps`
  - `Never Auto-Tile App`
  - `Retile & Balance`
- Action names are 30 characters or fewer. When scope matters, the description says `on this desktop` rather than abstract terms like `visible`.
- Important buttons are expected to be visibly prominent. Tiny faint CTA text is contrary to the current direction.
- If a feature may be hard to discover, the UI names the entry literally:
  - `Right-Click Menu`
  - `right-click the TilePilot menu bar icon`
- Setup and recovery copy should answer:
  - what is missing
  - why it matters
  - what to do now
- Unsupported advanced system dependencies are intentionally de-emphasized in normal UX flows.

## Important UI-Facing Types

App shell:

- `TilePilotTab`
- `TilePilotPage`
- `FeatureIntro`

Overview, map, and window state:

- `OverviewDisplayPreview`
- `OverviewDesktopPreview`
- `OverviewWindowPreview`
- `WindowState`
- `WindowBadgeState`

These are centered around:

- `Sources/TilePilot/Models/LiveStateModels.swift`

Setup:

- `SetupGuideStep`
- related status, category, and action model used by `SetupGuideView`

Shortcuts and right-click menu:

- `ShortcutsDisplayItem`
- `PinnedShortcutContextItem`

Visual primitives:

- `MapWindowPalette`
- `MegamapHudButtonStyle`
- `EmptyStateView`
- `AppNameWithIconView`

## High-Value Validation Scenarios

- Main IA:
  - tab order must remain `Tiling`, `Layouts`, `Work Area`, `Focus`, `Mouse`, `Shortcuts`, `Settings`
  - on a new install, the pages of Work Area, Templates, Work Sets, and Keyboard Layers open with their explanation. With the feature in use, only its line shows
- Tiling:
  - degraded state should surface obvious recovery actions
  - mini-map should preserve real vertical display stacking
  - `Jump` and `Tiling On/Off` should remain directly visible at desktop-card level
- Maps:
  - blank-title or transient helper windows should not pollute maps
  - fullscreen dialog or backdrop junk should not create giant overlays
  - hovering app icons should visibly strengthen window outlines
- Shortcuts:
  - pinned right-click menu items and `All Actions` should use the same names
  - reordering the right-click menu should not move rows inside the categories, and should survive a relaunch
  - the `Right-Click Menu` section should remain part of the same page scroll as the full catalog
- Setup:
  - guided setup should remain the primary recovery path when essentials are missing
  - optional permissions should be explained but not necessarily block readiness
- Tiling, Focus, and Mouse:
  - dense numeric and picker controls should stay visually close to their labels
  - control wording should stay gesture-oriented and result-oriented rather than internal-jargon driven

## Assumptions

- This document is code-derived only. It is not a substitute for explicit product decisions that are not represented in source.
- There is no evidence of a deeper tokenized design system today. Repeated conventions are local patterns, not enforced global primitives.
- Some historical wording and layout choices came from iterative product feedback and now live directly in view code. They should be treated as part of the current design context unless deliberately changed.
- The strongest top-level visual split in the app is:
  - light, card-based operational and settings UI in the main window
  - dark, immersive, canvas-like `MegaMap`
