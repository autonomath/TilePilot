<p align="center">
  <img src="assets/icon/tilepilot-icon-1024.png" alt="TilePilot icon" width="140" height="140">
</p>

# TilePilot

TilePilot is a native macOS productivity tool inspired by i3. If you like how [Omarchy](https://omarchy.org) tiles windows on Linux, TilePilot brings that way of working to the Mac you already have.

**Website:** [autonomath.github.io/TilePilot](https://autonomath.github.io/TilePilot/) · **Download:** [latest release](https://github.com/autonomath/TilePilot/releases/latest)

It helps regular Mac users move toward a predictable, keyboard-driven window workflow without starting from a terminal-first setup. TilePilot moves windows and listens for your shortcuts itself, and `yabai` runs only while a desktop is tiled. The goal is to make an i3-style way of working feel learnable on macOS.

## What That Means

TilePilot is built around a few ideas from the way of working that i3 is known for and Omarchy sets up out of the box:

- stable desktops that stay predictable instead of constantly reordering themselves
- a small set of repeatable actions for focus, movement, tiling, and recovery
- tiled windows as the normal working state
- floating windows as an explicit exception when an app does not tile well
- keyboard shortcuts as the long-term path, with the GUI acting as scaffolding

TilePilot is not trying to be a literal i3 or Omarchy clone on macOS. It is a practical transition layer for people who want the focus and speed of that workflow without giving up native macOS setup, visibility, and recovery tools.

### Coming From Omarchy

Omarchy tiles with Hyprland, and its main keys have a close match in TilePilot's defaults. Option takes the place of Super, and `I J K L` the place of the arrow keys.

| To do this | Omarchy | TilePilot |
| --- | --- | --- |
| Focus the window beside this one | `Super` + arrow | `⌥` + `I J K L` |
| Swap it with the window beside it | `Super + Shift` + arrow | `⌃⇧⌥` + `I J K L` |
| Go to desktop 2 | `Super + 2` | `⌥2` |
| Take the window to desktop 2 | `Super + Shift + 2` | `⇧⌥2` |
| Switch between floating and tiled | `Super + T` | `⇧⌥Space` |

You can change every key in `Shortcuts`.

## What TilePilot Helps You Do

- learn and run keyboard actions from a GUI before fully relying on memory
- turn shortcuts off in some apps, press one twice or two in a row, use the side buttons of a mouse, and let one key press another
- keep desktops and window state understandable through the desktop map in `Tiling`, badges, and `MegaMap`
- move or resize the window under the pointer by holding keys and moving the mouse, without clicking or aiming for the title bar
- scrub between desktops with the mouse by holding a trigger and moving left or right
- switch windows between floating and tiled states without losing track of what happened
- rebuild a messy desktop into a usable tiled layout quickly
- use [Focus Modes](#focus-modes) to center one window or keep a few in place and cover the rest
- pick recent windows, preview the result, reorder them, and tile only that set
- undo an arrangement you don't like and get every window back where it was
- set app-level exceptions such as `Never Auto-Tile App` or `Keep App on Top`
- create reusable floating layout templates for a display and apply them to the current desktop, even when the display shape changed slightly
- import the current desktop layout into a template and constrain slots to specific apps
- save desktop-scoped Work Sets so you can bring a known group of windows back to the front
- draw a Work Area on a TV or very large display so windows stay in a comfortable rectangle, with the app menus and menu bar icons shown right above it
- manage `yabairc` and `skhdrc` safely without overwriting the rest of your config
- recover from drifted permissions, helpers, or services through Guided Setup and `Settings`

## Core Workflow

If you want to use TilePilot the way it is intended, the path looks like this:

1. Open `Tiling` to see your desktops. Turn tiling on where you want it, and set which apps stay out.
2. Learn the core actions in `Shortcuts`.
3. Use `Layouts` when you want windows in exact spots, or a known group of windows back in front.
4. Use `Work Area` on a very large display, and `Focus` when only a window or two matters.
5. Use `MegaMap`, badges, and the right-click menu to see where things are and to recover.
6. Gradually rely more on the keyboard and less on the GUI.

## Main UI Areas

Seven tabs run across the top of the window.

- `Tiling`
  - a live map of your displays, desktops, and windows, with a tiling switch on each desktop
  - app rules, which say what floats, what tiles, and what stays on top
  - spacing around tiled windows, and what dropping one on another does
  - a list for floating, tiling, or going to a single window, closed until you open it
- `Layouts`
  - `Templates` hold exact floating layouts. Draw slots, split and duplicate them, import the current desktop, keep a slot for certain apps, and stretch a layout to a display of another shape
  - `Work Sets` hold groups of windows on one desktop. Import the visible windows, cycle between sets, restore minimized ones, launch missing apps, and choose whether a set floats, tiles, or fills a template
  - the gap that `Floating Grid` leaves between windows
- `Work Area`
  - keeps windows in part of a large display, without changing its resolution
  - draw the area per display, allow exceptions, and show the menu bar at the top of the area
- `Focus`
  - [Solo Window and Backdrop](#focus-modes), with their shortcuts, opacity, and the color they share
  - window outlines and badges, with a preview
- `Mouse`
  - Hold to Move & Resize, Desktop Scrub, hover focus, and a pointer that follows focus
- `Shortcuts`
  - `All Actions` lists everything TilePilot can do, with its shortcut. `Right-Click Menu`, at the top, shows what you've pinned in the menu's order. Drag a pin to move it, click it to see its shortcut, take it out with the ×, or pin more with **Add** or the pin beside any action
  - below it, every action in categories that open and close. `Tools` includes Solo Window, Backdrop, Window Picker, MegaMap, Work Area, and Hold to Move & Resize. `Quick Settings` has the switches, such as Desktop Scrub and window outlines. The i3-style direction keys are under Keyboard-Only Tiling
  - record and edit shortcuts. `Shortcut Settings`, at the end, apply to all of them
  - `Keyboard Layers` turn a key such as Tab, or the right mouse button, into a second set of shortcuts. Each key opens a searchable action picker for windows, desktops, layouts, apps, macOS controls, URLs and files, typed text, Apple Shortcuts, and shell commands
- `Settings`
  - permissions, update checks, performance, diagnostics, and Guided Setup
  - a Mission Control checklist for the two desktop settings TilePilot depends on most
  - `Config Files`, for editing the managed files and scripts directly, with backups

Work Area, templates, Work Sets, and keyboard layers start with a short explanation, a picture, and a button that sets one up. Once you use the feature, only a line such as **What is a Work Area?** is left, and clicking it brings the explanation back. Other sections have an ⓘ button beside their title, with a diagram where one helps.

## Screenshots

### Tiling

![Tiling](assets/screenshots/tiling.png)

### Work Area

The first time you open it, the tab explains what a Work Area is.

![Work Area](assets/screenshots/work-area.png)

### Templates

![Templates](assets/screenshots/templates.png)

### Default Template Library

New installs and `Restore All Default Settings` start with no gaps between windows in the starter templates, Floating Grid, and tiled layouts. Updates keep your saved templates and spacing. To change the grid gap without resetting anything, use `Gap in Floating Grid` in `Layouts`.

![Default Template Library](docs/assets/template-mockup.png)

### Work Sets

![Work Sets](assets/screenshots/work-sets.png)

### Focus

![Focus](assets/screenshots/focus.png)

### Shortcuts

![Shortcuts](assets/screenshots/shortcuts.png)

### Window Picker

<p align="center">
  <img src="assets/screenshots/window-picker.png" alt="Window Picker" width="58%">
</p>

## Main Layout Actions

TilePilot now names layout actions by their outcome:

- `Float All Windows`
  - stops tiling the eligible windows on the current desktop so you can move and overlap them freely
- `Tile All Windows`
  - tiles the eligible windows on the current desktop and leaves `Never Auto-Tile` apps floating
- `Floating Grid`
  - places windows into a grid-like arrangement and leaves them floating
- `Window Picker`
  - opens a picker for the current desktop's recent windows, lets you choose and reorder the set, previews the placement, and tiles them, puts them in a Floating Grid, or fills a saved Template
- `Undo Last Arrangement`
  - puts windows back where they were before any of these, a template, or a Work Set, up to 20 steps back
  - `Redo Arrangement` goes the other way; both show up in the right-click menu while there is something to undo
- `Retile & Balance`
  - rebuilds the current desktop into a more even tiled layout
- `Rebalance Tile Sizes`
  - redistributes space across the tiled windows that are already on the current desktop

This naming is deliberate: the app should tell you where windows will end up, not force you to guess.

When a shortcut can't do anything, a short note at the top of the screen says why, for example that there is no Desktop 5.

## Window Picker

`Window Picker` is for the common case where the whole desktop is too much, but the last few windows are exactly the task you want to arrange.

- opens with current-desktop windows in front-to-back order
- starts by selecting your last-used count, with `4` as the first-use default
- shows useful window titles first, especially for browsers and terminals
- lets you click rows to include or exclude windows
- lets you drag rows or preview tiles to change placement order
- previews the final placement with app icons and numbered spots
- `Tiled` turns on tiling for the desktop, gives each picked window a tile, and leaves the others floating
- `Floating Grid`, the first-use default, fills spare cells by stretching nearby windows vertically instead of leaving holes
- `Template` applies selected windows to compatible saved template slots

## Right-click menu

Right-click the TilePilot icon in the menu bar. An empty box means off and a checked box means on.

- **Pinned** is one list that you control. Choose **Edit Pins…** to add, remove, or reorder actions and switches. Window badges share these pins. App rules show the name of the app they affect, and **Tiling on Desktop N** changes only the desktop it names. From a badge, that is the desktop its window is on.
- **Undo & Redo** appears when there’s a change you can reverse. Pinned Undo or Redo stays in its chosen position.
- **TilePilot** gives you access to the app, updates, and Quit even if you remove all your pins.

## Focus Modes

Right-click the TilePilot menu bar icon to choose a focus mode. **Backdrop** keeps a few windows where you put them. **Solo Window** centers one window for reading. [Try both on a sample desktop](https://autonomath.github.io/TilePilot/#focus-modes).

### Backdrop

Suppose you have a browser, notes, and a terminal spread across a large display. You want to keep that layout and cover everything behind it.

1. Click the three windows in turn, ending with the one you want to type in.
2. Choose **Backdrop**. A solid layer appears behind the front window.
3. Click **+** twice in the corner. The count goes from **1 window** to **3 windows**.

Each **+** moves the layer back by one window. **−** covers the rearmost window still in front. **×** removes the layer. When all four corners are occupied, point at the small stack in the bottom-right corner to show the controls.

Only the backdrop moves. Your windows keep their sizes, positions, and tiled or floating state. The count follows the stacking order, so a window you bring forward can join the group. Clicking the blank area leaves the backdrop in place. Each desktop can have its own. The **Focus** tab has its opacity and the color it shares with Solo Window and the Window Picker.

### Solo Window

Choose **Solo Window** to center the window you were using at its current size. Hold **⌥** to peek behind it. Press **Esc**, click the backdrop, or run Solo Window again to put it back. With **Follow Focus** on, switching windows on the same desktop returns the previous one and centers the next.

Floating windows keep any size changes you make. On a split desktop, TilePilot reserves the original tile when possible. If it cannot reserve the tile, the window stays in place. A resized window that no longer fits its tile stays floating when you exit.

The **Focus** tab controls peeking, following focus, covering other displays, and how much shows through.

### Default shortcuts for Focus Modes

| Action | Shortcut | Result |
| --- | --- | --- |
| Backdrop | **⌃⇧⌥C** | Show or remove the cover |
| Move Backdrop Back | **⌃⇧⌥↓** | Reveal one more window (+) |
| Move Backdrop Forward | **⌃⇧⌥↑** | Cover one more window (−) |
| Solo Window | **⌃⌥F** | Center one window or return it |

These defaults apply to new installs and resets. Updates preserve your keyboard shortcuts. The **Focus** tab has all four, and so does **Shortcuts** if you search for **Focus Modes**. To put one on a layer key, look under **Windows → Tools** in the action picker.

## Hold to Move & Resize

Move and resize windows without clicking or aiming for a title bar or edge:

- hold `fn` and move the pointer: the window under it follows
- hold `⇧` and move the pointer: the bottom-right corner of the window follows, or the left or top one when you start in the window's left or top third
- let go of the keys to stop; tiled windows end floating, and a Work Area pulls windows back inside once you let go

Change the keys for Move and Resize, how far the pointer travels before a window starts to follow (in pixels), or turn it off, at the top of the `Mouse` tab. It is also a checkmark in TilePilot's menu bar menu and an action you can give a shortcut or a layer key. It replaces yabai's hold-a-key-and-click-drag, so Option-click and Option-drag go back to your apps.

## Desktop Scrub

TilePilot also supports mouse-driven desktop scrubbing:

- hold the selected trigger keys
- move the mouse left or right to scrub between desktops
- let go of the trigger keys and macOS settles on the desktop you scrubbed to

You can enable it and change the trigger keys in the `Mouse` tab.

## Keyboard Layers

A layer turns a key you already have into a second set of shortcuts, without giving up what that key normally does:

- tap Tab and it types a Tab; hold Tab and press C, and TilePilot opens Chrome instead
- each trigger (Tab, Caps Lock, backtick, backslash, or the right mouse button) has its own keys, so Tab + C and Caps Lock + C can do different things
- a key can snap or arrange windows, switch desktops, run any TilePilot action, open an app, URL, file, or folder, press another shortcut, type a block of text, run an Apple Shortcut or a shell command, or control media, volume, and brightness; it can also carry a short description of what it's for
- with the right mouse button as the trigger, keys act on the window under the pointer, so one hand points while the other picks the action; a click alone still opens the context menu, and right-drags still work
- the first time you press a new key with the right button held, a window opens to choose what it does; close it without an action and that key works as usual with the right button from then on, which keeps games and 3D apps working
- Type Text pastes the text, then puts your clipboard back
- turn on Hyper and keys you haven't listed send ⌃⌥⇧⌘ + key, so the trigger also works as a Hyper Key
- a key you've listed acts the moment you press it while holding the trigger, however fast; other keys, Shift+Tab, and ⌘Tab type as usual
- a Caps Lock layer works only while no other app remaps Caps Lock, such as Raycast's Hyper Key or Karabiner-Elements; a tap still toggles Caps Lock
- layers need Accessibility access; while Secure Input is on (password fields, Terminal's Secure Keyboard Entry), keys type normally

New layers start off, and TilePilot does not watch the keyboard until you turn one on in `Shortcuts` → `Keyboard Layers`.

## Work Area and the Menu Bar

On a TV or a very wide display, the corners are far away and the menu bar sits at the very top edge. A Work Area is a rectangle you draw on one display in the `Work Area` tab; TilePilot then keeps windows inside it:

- tiled windows stay inside through per-desktop padding
- floating windows that end up outside move back in after you let go of the mouse
- double-clicking a title bar makes the window fill the Work Area
- `Floating Grid`, `Templates`, `Work Sets`, and `Fill Work Area` all use the same rectangle
- `Apps Allowed Outside`, `Allow Outside`, and `Undo Last Fit` cover windows that should stay where they are

In `Work Area` → `Background`, turn on `Hide desktop` to cover the selected display's wallpaper, icons, and widgets behind your windows. The color starts out black. Turning off the Work Area reveals the desktop again and keeps your color choice.

Turn on `Show the menu bar at the top of the Work Area` to get the frontmost app's menus and that display's menu bar icons directly above your windows:

- menus open right under the mirrored bar, and choosing an item uses the real menu, so the app you're working in stays in front
- clicking or right-clicking an icon clicks the real one, so it behaves exactly as it does at the top of the screen; icon panels such as Wi-Fi or Battery still open at the real menu bar
- with `Match the real icons` and Screen Recording, icons are copied pixel for pixel in memory; without Screen Recording, TilePilot draws symbols and app icons
- `Also show icons from other displays` shows every display's icons once, in one row that stays put when you switch displays; icons macOS dims on the other display are shown at full brightness
- turn it off any time, in the `Work Area` tab or with `Work Area Menu Bar` in TilePilot's menu; the Work Area keeps working with only the real menu bar

The Dock, notifications, and the real menu bar keep using the whole display, and the display's resolution never changes.

## Setup

### Requirements

- macOS 13 or later
- a Mac with Apple silicon

### Install

1. Download the latest DMG from [Releases](https://github.com/autonomath/TilePilot/releases/latest).
2. Drag `TilePilot.app` into `Applications`.
3. Open TilePilot.
4. Follow Guided Setup if helpers, permissions, or services still need attention.

### First-Time Setup

macOS asks for one approval in Accessibility, for `TilePilot`, so it can see and move windows and take your shortcuts before other apps do.

TilePilot includes `yabai` and installs and manages it for you. It asks for the same approval the first time you turn on tiling for a desktop. It stops again five minutes after the last tiled desktop floats, and everything else works without it. Starting it takes a second or two.

Optional approvals depend on the features you use:

- Screen Recording only if you want real `MegaMap` screenshots instead of fallback previews, or menu bar icons that match the real ones
- Start at Login so your shortcuts work as soon as you sign in. Updating from 0.4 turns it on if your shortcuts already started by themselves

For the most predictable desktop-navigation behavior on macOS, review these Mission Control settings:

- `Automatically rearrange Spaces based on most recent use`: `Off`
- `Displays have separate Spaces`: `On`

Path in macOS Settings:

- `Desktop & Dock` -> `Mission Control`

## Supported Scope

TilePilot currently focuses on the everyday supported path:

- bundled helper install and recovery
- keyboard actions, shortcut learning, and right-click menu pinning
- tiled and floating window control
- recent-window picking with preview, reordering, and remembered selection count, for tiles, a floating grid, or a template
- undo and redo for everything that arranges a whole desktop
- exact floating layout templates with app-aware slot rules and display auto-fit
- desktop-scoped Work Sets with optional backdrops, minimized-window restore, missing-app launch, and per-set layout mode
- per-display Work Areas with window containment, title-bar double-click fill, and an optional menu bar at the top of the area
- a built-in default template library so new installs can try laptop, wide, ultrawide, superwide, portrait, and dual-display layouts immediately
- live desktop visibility through the map in `Tiling`, overlays, and `MegaMap`
- Mission Control checklist guidance inside `Settings`
- safe config management for TilePilot-managed sections

Advanced scripting-addition / SIP-dependent desktop-control workflows are intentionally out of scope for now.

## Privacy and Safety

- `MegaMap` screenshots stay in memory only for the current app session and are never written to disk.
- The Work Area menu bar's icon images are captured in memory only and are never written to disk.
- TilePilot preserves your existing `yabairc` and `skhdrc` content outside the app-managed blocks.
- TilePilot-managed config uses `TILEPILOT ...` markers so the app only edits what it owns.
- Each release ships a versioned defaults profile for fresh installs and explicit reset flows.

## Updates

- TilePilot can check GitHub Releases for newer stable versions.
- The app links you to the release page rather than silently downloading or installing anything.

## For Power Users

TilePilot still exposes the underlying tools when you want them:

- `Settings` → `Config Files` lets you edit `yabairc`, `skhdrc`, and referenced scripts directly.
- Your shortcuts live in `~/.config/skhd/skhdrc`, a text file you can edit yourself. A line is keys and a command, as in `alt - j : yabai -m window --focus west`. It can also have a list of apps, keys in a row (`cmd - k, cmd - s : …`), mouse buttons (`mouse4 : …`), and keys that press others (`ctrl - h | left`). A line TilePilot can't read doesn't stop the others.
- TilePilot includes `skhd.zig` for what it can't listen for itself, such as modes. You can also hand it every shortcut in `Settings`.
- Shortcuts can keep using `yabai -m …` commands. While `yabai` is off, TilePilot carries out the window, desktop, and display commands and answers queries. Commands that rearrange tiles need a tiled desktop.
- `yabai` keeps running when you need it for more than that: a `yabairc` that tiles by default, adds signals, or has rules that place windows, Hover Focus, a cursor that follows focus, or a shortcut only `yabai` can carry out, such as `yabai -m space --focus recent`.
- Shortcuts that control other apps, for example with AppleScript, make macOS ask once per app whether TilePilot may.
- A `yabai` you installed and run yourself is never stopped.
- Legacy aliases are kept where compatibility matters, but the product surfaces use clearer outcome-based names.
- `bootstrap.sh` is treated as a legacy reset helper, not a normal day-to-day layout action.

## Developers

Build, packaging, signing, and UI context details are in:

- [Development Notes](docs/DEVELOPMENT.md)
- [GUI And Design Context](docs/GUI_DESIGN_CONTEXT.md)
