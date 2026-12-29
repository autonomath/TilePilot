# System Bar

The menu bar at the top of a Work Area. It shows the frontmost app's menus and the display's menu bar icons right above the windows, and clicks act on the real ones. macOS offers no way to move the real menu bar or notification banners, so this comes on top of them.

Measurements and the macOS behavior behind this design are in [the feasibility notes](research/SYSTEM_BAR_FEASIBILITY.md).

## How It Works

- **Placement.** The bar is as wide as the Work Area and as tall as the real menu bar, or up to twice that with the Size setting. It sits directly above the area when there is room, otherwise inside its top. `resolvedWorkArea(for:)` returns what is left for windows, so tiling, containment, grids, and templates stay clear of it.
- **Panel.** `SystemBarController` owns one non-activating `NSPanel` per display, so menus open under the mirrored titles while the frontmost app stays in front. Only the menu group and the icon group are drawn. The rest is transparent and lets clicks through. The frosted backdrops are sibling views of the same size as the groups, because a window-wide `NSVisualEffectView` catches clicks even where it is masked out.
- **Accessibility.** `AccessibilityMirrorReader` does all of it on two private queues with 0.25 s timeouts, never on the main thread. It hands out opaque IDs and presses items by ID.
- **Menus.** Titles refresh on app activation and every 2 s. A click builds an `NSMenu` from the real menu's items, and choosing one runs `AXPress` on the real item, which works with its menu closed. Submenus load when they open. TilePilot's own icon opens its quick menu directly.
- **Icons.** They are scanned on app activation, launch, and quit, on display and desktop changes, after an unlock, and when the captured bar shows icons moving (`SystemBarLayoutSignature`). A poll every 20 s, or every 3 s without Screen Recording, is only a fallback. New apps get rescans after 0.8 s and 2.3 s, because their icon arrives late. Scans pause while the screen is locked.
- **Which icons.** The bar shows the mirrored display's own icons and keeps them when focus moves away. "Also show icons from other displays" shows every icon once, in a row that is saved between launches (`SystemBarIconRowState`).
- **Pixels.** With Screen Recording, `MenuBarStripCapture` keeps one ScreenCaptureKit stream per display in memory and copies each icon from wherever macOS draws it. Copies from an inactive display's bar are brightened again (`SystemBarIconBrightness`). Without it, the bar draws symbols and app icons. A stream that stops is dropped at once, so its last picture never passes for a live one, and starts again after 2 s, 10 s, then every 30 s.
- **Clicks on icons.** An icon with a readable menu opens it locally. System icons get `AXPress` or `AXShowMenu`. All others get a real click at the real icon, because many apps read the mouse event and ignore `AXPress`. The point is hit-tested first, and the pointer returns afterwards. Clicking an icon again closes the panel it opened.

Panels such as Wi-Fi or Battery open where macOS puts them. Tall ones can cover the mirrored icons until they close.

## Links for Testing

`tilepilot://internal/system-bar/on`, `off`, and `toggle` switch the bar. The others work only after `defaults write com.klode.tilepilot.dev TilePilot.testLinks -bool YES`, because any web page can open a link. `system-bar/status` writes what it shows to `/tmp/tilepilot-system-bar/status.txt`, without pixels. `system-bar/click/<slot>` and `right-click/<slot>` run the click handler for a slot of the first bar. `system-bar/drop-capture` stops the streams as a display change would.

Try only harmless menu items, such as New Tab or Bring All to Front. Never press Restart, Shut Down, Log Out, Quit, or anything that deletes, and never switch Wi-Fi or Bluetooth off.

## Not Built Yet

### Icon Panels Inside the Work Area

- **Find the panel.** Compare the window list before and after the click. The panel is a new window above layer 0 that belongs to the icon's app, or to Control Center for system icons. It opens within 80 pt below the real menu bar and 800 pt to the side of the icon. The Battery panel took about 350 ms.
- **Show it.** A non-activating panel under the mirrored icon, clamped inside the Work Area, shows a ScreenCaptureKit stream of that window (`SCContentFilter(desktopIndependentWindow:)`, 30 fps, drawn into a layer).
- **Pass input on.** While it is open, an active event tap maps clicks, drags, and scrolling from the copy to the original. It moves the pointer there on mouse down and back on mouse up, and draws a pointer in the copy meanwhile. Moving the event itself keeps the real panel from seeing a click outside and closing. Keyboard input needs nothing, because the real panel has the keyboard.
- **Stay safe.** The tap exists only while a copy is open, touches only events inside it, and goes away with the panel or on Escape.
- **Limits.** Hover effects won't work, and the pointer visibly jumps during a press.
- **Try first** whether the real panel stays open while its copy is clicked, with the Battery panel and Control Center's Sound slider. If it doesn't, rebuilding panels from Accessibility is a separate project.

### Notifications Inside the Work Area

- **Read them** from the Accessibility tree of `com.apple.notificationcenterui`: the window with subrole `AXSystemDialog`, then descendants whose subrole starts with `AXNotificationCenter`. Each has a stable `AXIdentifier`, a description that starts with the app's name, texts identified as `title` and `body`, and named actions. Watch with an `AXObserver`, and poll once a second as a fallback.
- **Show them** as cards at the top right of the area, three at most. Clicking a card presses the original, and × runs its Close or Clear action. A card leaves when the original does.
- **Private.** Notification text never goes to disk or into a log. Screen Recording isn't needed.
- **Try first** with real banners. Their subroles, and what the tree shows while the full Notification Center is open, are unknown.
- **Later,** clicking the mirrored clock could show the whole list the same way.

### Smaller Things

- Switching between open menus by hovering, as in the real bar.
- Untested so far: macOS set to hide the menu bar, and the bar inside the area with real clicks.
