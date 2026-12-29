# TilePilot Development Notes

## Related Docs

- GUI and design context: `docs/GUI_DESIGN_CONTEXT.md`
- Product requirements: `PRD.md`

## Build

```bash
swift build
```

## Recent Window Picker Notes

The `Pick Windows to Tile...` feature is a first-class action backed by:

- model/state: `Sources/TilePilot/Models/RecentWindowTilerModels.swift`
- runtime/apply logic: `Sources/TilePilot/AppModel+RuntimeWindowDesktopActions.swift`
- panel controller: `Sources/TilePilot/RecentWindowTilerWindowController.swift`
- SwiftUI panel: `Sources/TilePilot/Features/RecentWindowTiler/RecentWindowTilerPickerView.swift`
- regression tests: `Tests/TilePilotTests/RecentWindowGridPlannerTests.swift`

Important behavior:

- first open selects 4 windows
- later opens select the last chosen count from `UserDefaults`
- picker order is placement order
- `Floating Grid` is the default mode
- spare grid cells are filled with vertical spans where possible
- AX-only windows can be placed by Floating Grid when Accessibility can move and resize them
- the picker offers `Floating Grid` and `Template` (`RecentWindowTilerMode.pickerModes`); the `autoTiled` mode is not shown

Run the focused picker/grid tests with:

```bash
swift test --filter RecentWindowGridPlannerTests
```

## Run (SwiftPM executable)

```bash
swift run TilePilot
```

Note: for Accessibility/TCC behavior, prefer running the packaged app from `/Applications/TilePilot.app`.

## Package / Install / Relaunch

```bash
scripts/package_dev_app.sh
```

Default behavior:
- installs to `/Applications/TilePilot.app`
- relaunches the installed app

## Release DMG

Build a release app bundle and package a drag-and-drop DMG:

```bash
scripts/build_release_dmg.sh --version v0.2.11
```

Output artifact:

- `dist/TilePilot-v0.2.11.dmg`

To notarize the release DMG, first store a `notarytool` keychain profile, then run:

```bash
xcrun notarytool store-credentials TilePilot \
  --apple-id "<apple-id>" \
  --team-id "RJL9XWBZ9L" \
  --password "<app-specific-password>" \
  --keychain "$HOME/Library/Keychains/login.keychain-db"

TILEPILOT_NOTARY_PROFILE=TilePilot \
TILEPILOT_NOTARY_KEYCHAIN="$HOME/Library/Keychains/login.keychain-db" \
scripts/build_release_dmg.sh --version v0.2.11 --notarize
```

That will:
- submit the DMG to Apple notarization
- wait for the result
- staple the notarization ticket to the DMG
- run a Gatekeeper assessment afterward

The DMG uses:

- custom background image: `assets/dmg/dmg-background.png`
- icon layout generated via Finder scripting in `scripts/build_release_dmg.sh`

Regenerate DMG background art:

```bash
scripts/generate_dmg_background.sh
```

## Signing

Use a local `Developer ID Application` certificate installed in your keychain.

Verify identities:

```bash
security find-identity -v -p codesigning
```

Developer ID signing alone is not enough to avoid Gatekeeper warnings. Release artifacts must also be notarized.

`scripts/TilePilot.entitlements` lets the commands in shortcuts control other apps. They run as part of TilePilot, and without it macOS refuses them without asking.

## Config Markers

TilePilot-managed blocks use:
- `TILEPILOT MANAGED ...` in `skhdrc`
- `TILEPILOT YABAI CONFIG ...` in `yabairc`

## Release Defaults Checklist

For each release that changes defaults:

1. Bump `ReleaseDefaultsService.currentProfileVersion`.
2. Update `ReleaseDefaultsService.currentProfile()` content (pins/toggles/managed defaults).
3. Launch the packaged app once and verify snapshot files are written under:
   - `~/Library/Application Support/TilePilot/Defaults/`
4. Verify:
   - fresh install applies profile on first launch,
   - existing install does not auto-overwrite,
   - `Reset to Release Defaults` reapplies latest profile.
5. Put behavior-impacting defaults changes in release notes.

## Rehearsing Installs and Updates

Copy the packaged app, give the copy another bundle ID, take out its URL scheme, and run it with a made-up home folder:

```bash
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.example.rehearsal" -c "Delete :CFBundleURLTypes" Copy.app/Contents/Info.plist
codesign --force --deep --sign - Copy.app
open -n -g --env CFFIXED_USER_HOME=/private/tmp/home Copy.app --args --tilepilot-login-launch
```

The variable moves files, not preferences, so never use the real bundle ID. Put an older version's files in the folder first to rehearse an update. The copy has no Accessibility access. Remove it afterwards with `lsregister -u` and `defaults delete`.

## Unused Code

[Periphery](https://github.com/peripheryapp/periphery) finds it. It needs an index from Xcode's compiler, so run it on a copy of the project:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift build --build-system native --build-tests --enable-index-store
periphery scan --skip-build --index-store-path .build/debug/index/store
```

It misses properties used only as `$name` in SwiftUI and methods macOS calls by name.

## Who Does What

- **TilePilot** reads displays, desktops, and windows from the window server (`WindowServer`) and from apps through Accessibility (`WindowAttributeReader`), and acts on windows itself (`WindowControl`). No scripting addition or SIP change is involved.
- **TilePilot** also listens for shortcuts (`ShortcutListener`): an event tap takes them first, and macOS hotkeys behind it cover password fields, except ⌥ or ⇧⌥ with a letter or digit, which types there.
- **skhd.zig** runs as TilePilot's child for lines TilePilot can't listen for, or for all of them when picked in System. `scripts/prepare_bundled_helpers.sh` builds it, which takes about two minutes the first time.
- **yabai** tiles. `AppModel+Tiling` starts it with the first tiled desktop and stops it five minutes after the last. Starting takes about a second. `TilingNeed` holds the rules, including what keeps it running with nothing tiled.

`scripts/prepare_bundled_helpers.sh` builds yabai with `scripts/patches/yabai-skip-closed-windows.patch`. Without it, yabai looks for windows that apps closed but keep, with 32,767 tries per app, and starting took up to 49 seconds. Before moving to a new yabai version, check that the patch still applies and that `YabaiSocket` still matches `client_send_message` in `src/yabai.c`.

Shortcuts find a `yabai` script of TilePilot's own first on their `PATH`, in `~/Library/Application Support/TilePilot/commands`, next to a link to skhd.zig for lines that press keys with `skhd -k`. It runs the real yabai while that answers and otherwise passes the command to TilePilot over `tilepilot.socket` in the same folder. Layout changes and desktop switches always go to TilePilot first, because it remembers which desktops are tiled and yabai can't switch desktops on macOS 27. Try one from a shell:

```bash
"$HOME/Library/Application Support/TilePilot/commands/yabai" -m query --spaces
```
