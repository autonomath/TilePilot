import AppKit

// A transparent, ordinary window can share a BSP leaf with the original window. yabai
// observes regular applications, so TilePilot's own accessory panels can't hold a tile.
// The parent owns the input pipe. Even if it crashes, EOF disposes of the placeholder.
guard CommandLine.arguments.count == 4, let x = Double(CommandLine.arguments[2]),
      let y = Double(CommandLine.arguments[3]), isatty(STDIN_FILENO) == 0 else { exit(1) }
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let slot = NSWindow(contentRect: CGRect(x: x, y: y, width: 120, height: 80),
                    styleMask: [.titled, .resizable, .closable, .miniaturizable], backing: .buffered, defer: false)
slot.title = CommandLine.arguments[1]
slot.alphaValue = 0
slot.ignoresMouseEvents = true
slot.isExcludedFromWindowsMenu = true
slot.animationBehavior = .none
slot.collectionBehavior = [.transient, .ignoresCycle]
slot.orderBack(nil)
DispatchQueue.global().async {
    _ = FileHandle.standardInput.readDataToEndOfFile()
    DispatchQueue.main.async { NSApplication.shared.terminate(nil) }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
    NSApplication.shared.setActivationPolicy(.accessory)
}
app.run()
