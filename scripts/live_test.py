#!/usr/bin/env python3
"""Tests the installed TilePilot on the windows of this Mac and puts them back afterwards.

    scripts/live_test.py             run every check now
    scripts/live_test.py --wait      first wait until the Mac is unlocked and unused for 90 seconds
    scripts/live_test.py undo tiling run only these checks

It works through links and the yabai script that shortcuts use, and presses no keys itself. When
someone uses the Mac meanwhile, it stops and puts the windows back. The desktop in use must be a
floating one with at least three windows. Two displays give it more to check.
"""
import json
import os
import re
import subprocess
import sys
import time

SUPPORT = os.path.expanduser("~/Library/Application Support/TilePilot")
APP_PREFERENCES = "com.klode.tilepilot.dev"
YABAIRC = os.path.expanduser("~/.config/yabai/yabairc")
CHECKS = {}
failures = 0
unused_since = time.time()


class Stop(Exception):
    pass


def check(function):
    CHECKS[function.__name__] = function
    return function


# --- The Mac


def output(*command):
    return subprocess.run(command, capture_output=True, text=True, timeout=30).stdout


def idle_seconds():
    return int(re.search(r'"HIDIdleTime" = (\d+)', output("ioreg", "-c", "IOHIDSystem")).group(1)) / 1e9


def is_locked():
    return bool(re.search(r"CGSSessionScreenIsLocked</key>\s*<true/>", output("ioreg", "-n", "Root", "-d1", "-a")))


def wait_until_unused(seconds=90):
    while is_locked() or idle_seconds() < seconds:
        time.sleep(5)


def stop_if_used():
    if idle_seconds() < time.time() - unused_since - 1.5:
        raise Stop("Someone is using the Mac.")


def link(path):
    subprocess.run(["open", "-g", "tilepilot://" + path], check=True)


def feature(name):
    link("feature/" + name)


def yabai(*words):
    """Goes to yabai while it runs and to TilePilot otherwise, like a shortcut."""
    return output(SUPPORT + "/commands/yabai", "-m", *map(str, words))


def query(what):
    return json.loads(yabai("query", "--" + what) or "[]")


def screen_windows():
    """Windows on screen, front to back, as the window server has them."""
    return json.loads(output("osascript", "-l", "JavaScript", "-e", """
        ObjC.import('CoreGraphics');
        const list = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(1 | 16, 0)));
        JSON.stringify(list.map(w => ({id: w.kCGWindowNumber, app: w.kCGWindowOwnerName, layer: w.kCGWindowLayer,
            frame: ['X', 'Y', 'Width', 'Height'].map(k => w.kCGWindowBounds[k])})))"""))


def frames(ids):
    return {w["id"]: w["frame"] for w in screen_windows() if w["id"] in ids}


def order(ids):
    return [w["id"] for w in screen_windows() if w["id"] in ids]


def same(one, other, within=2):
    return one.keys() == other.keys() and all(abs(a - b) <= within for k in one for a, b in zip(one[k], other[k]))


def focused():
    return next((w["id"] for w in query("windows") if w["has-focus"]), None)


def active_desktop():
    return next(s for s in query("spaces") if s["has-focus"])


def tiles(desktop):
    return {w["id"] for w in query("windows") if w["space"] == desktop and w["split-type"] not in ("", "none")}


# --- Checking


def expect(condition, text):
    global failures
    failures += not condition
    print(("ok    " if condition else "FAIL  ") + text, flush=True)
    return condition


def takes(condition, seconds=10):
    """How long until the condition holds, or None."""
    start = time.time()
    while time.time() - start < seconds:
        if condition():
            return time.time() - start
        stop_if_used()
        time.sleep(0.03)
    return None


def expect_soon(condition, text, seconds=10):
    took = takes(condition, seconds)
    return expect(took is not None, text + (f" in {took:.2f} s" if took is not None else ""))


def settle(ids, seconds=0.6):
    """Waits until these windows stand still and returns where."""
    last, since = frames(ids), time.time()
    while time.time() - since < seconds:
        time.sleep(0.1)
        now = frames(ids)
        if now != last:
            last, since = now, time.time()
        stop_if_used()
    return last


class Desktop:
    """The desktop in use when the test starts, with its windows as they were."""

    def __init__(self):
        space = active_desktop()
        if space["type"] != "float":
            raise Stop("The desktop in use is tiled. Float its windows first.")
        self.index = space["index"]
        everything = query("windows")
        self.all = frames({w["id"] for w in everything if w["is-visible"] and not w["is-minimized"]})
        self.focused = focused()
        self.ids = {w["id"] for w in everything if w["space"] == self.index and w["id"] in self.all and w["can-move"]}
        if len(self.ids) < 3:
            raise Stop("This test takes at least three windows on the desktop in use.")
        self.frames, self.order = {id: self.all[id] for id in self.ids}, order(self.ids)
        self.other = next((s["index"] for s in query("spaces") if s["is-visible"] and s["index"] != self.index), None)
        self.others = {w["id"] for w in everything if w["space"] == self.other and w["id"] in self.all}

    def is_back(self):
        return same(frames(self.ids), self.frames)

    def tile(self):
        feature("screen.set-tiled-all-visible")
        took = takes(lambda: len(tiles(self.index)) > 1, 60)
        settle(self.ids)
        return took

    def put_back(self):
        """Without Undo, which may be what is broken."""
        link(f"desktop/{self.index}")
        time.sleep(0.5)
        yabai("space", "--layout", "float")
        for _ in range(2):
            for id, now in frames(self.all).items():
                x, y, width, height = wanted = self.all[id]
                if any(abs(a - b) > 1 for a, b in zip(now, wanted)):
                    yabai("window", id, "--move", f"abs:{x}:{y}")
                    yabai("window", id, "--resize", f"abs:{width}:{height}")
        if order(self.ids) != self.order:
            for id in reversed(self.order):
                yabai("window", "--focus", id)
        if self.focused:
            yabai("window", "--focus", self.focused)


# --- The checks


@check
def desktops(desk):
    """Going to the desktop on the other display and back."""
    if desk.other is None:
        return print("--    one display, so nowhere to go")
    in_use = lambda index: lambda: active_desktop()["index"] == index
    link(f"desktop/{desk.other}")
    expect_soon(in_use(desk.other), "went to the other display")
    link(f"desktop/{desk.index}")
    expect_soon(in_use(desk.index), "came back")
    link(f"desktop/{desk.other}")
    link(f"desktop/{desk.index}")
    time.sleep(1.5)
    expect(in_use(desk.index)(), "two quick presses end where the last one asked")
    for _ in range(2):
        yabai("display", "--focus", "next")
    expect_soon(in_use(desk.index), "next display, twice, comes around")


@check
def tiling(desk):
    """Tile All, Retile & Balance, and Float All."""
    took = desk.tile()
    if not expect(took is not None, f"Tile All, first tiles after {took or 0:.2f} s"):
        return
    tiled = tiles(desk.index)
    expect(len(tiled) > 1, f"{len(tiled)} of {len(desk.ids)} windows have a tile")
    config = open(YABAIRC).read() if os.path.exists(YABAIRC) else ""
    for name, default in [("auto_balance", "off"), ("window_insertion_point", "focused"), ("window_placement", "second_child")]:
        wanted = (re.findall(rf"^[^#\n]*\b{name}\s+(\w+)", config, re.M) or [default])[-1]
        now = output(SUPPORT + "/bin/yabai", "-m", "config", name).strip()
        expect(now == wanted, f"yabai's {name} is {now}")

    feature("screen.grid-auto-tiled")
    time.sleep(1)
    settle(desk.ids)
    expect(tiles(desk.index) == tiled, "Retile & Balance keeps every tile")

    feature("screen.set-floating-all-visible")
    expect_soon(lambda: active_desktop()["type"] == "float", "Float All")
    feature("screen.set-tiled-all-visible")
    time.sleep(0.25)
    feature("screen.set-floating-all-visible")
    time.sleep(3)
    expect(active_desktop()["type"] == "float" and not tiles(desk.index), "Float All right after Tile All wins")

    if desk.other is not None:
        before = frames(desk.others)
        feature("screen.set-tiled-all-visible")
        time.sleep(0.45)
        link(f"desktop/{desk.other}")
        time.sleep(3)
        expect(same(settle(desk.others), before), "leaving during Tile All moves nothing on the other display")
        link(f"desktop/{desk.index}")
        takes(lambda: active_desktop()["index"] == desk.index)
        feature("screen.set-floating-all-visible")
        takes(lambda: active_desktop()["type"] == "float")


@check
def undo(desk):
    """Undo and Redo, from floating and from tiled desktops."""
    start, stacked = settle(desk.ids), order(desk.ids)
    feature("screen.grid-floating")
    expect_soon(lambda: not same(frames(desk.ids), start), "Floating Grid moves windows")
    grid = settle(desk.ids)
    expect(focused() == desk.focused, "and leaves the keyboard where it was")
    feature("screen.undo-arrangement")
    expect_soon(lambda: same(frames(desk.ids), start), "Undo puts them back")
    expect_soon(lambda: order(desk.ids) == stacked, "in front of each other as before", 3)
    expect_soon(lambda: focused() == desk.focused, "with the keyboard still there", 3)
    feature("screen.redo-arrangement")
    expect_soon(lambda: same(frames(desk.ids), grid), "Redo brings the grid back")

    desk.tile()
    feature("screen.undo-arrangement")
    expect_soon(lambda: same(frames(desk.ids), grid) and active_desktop()["type"] == "float", "Undo after Tile All returns to the grid")
    feature("screen.undo-arrangement")
    expect_soon(lambda: same(frames(desk.ids), start), "and once more to the start")

    desk.tile()
    tiled = tiles(desk.index)
    # Uneven tiles, so that a balanced layout won't do.
    yabai("window", sorted(tiled)[0], "--ratio", "abs:0.65")
    uneven = settle(tiled)
    feature("screen.grid-floating")
    takes(lambda: active_desktop()["type"] == "float")
    settle(desk.ids)
    feature("screen.undo-arrangement")
    expect_soon(lambda: tiles(desk.index) == tiled, "Undo after Floating Grid tiles the same windows")
    expect_soon(lambda: focused() == desk.focused, "with the keyboard still there", 3)
    now = settle(tiled)
    furthest = max(abs(a - b) for id in tiled for a, b in zip(now.get(id, [9999] * 4), uneven[id]))
    expect(furthest <= 12, f"at the sizes they had, give or take {furthest:.0f} points")
    feature("screen.set-floating-all-visible")
    takes(lambda: active_desktop()["type"] == "float")


@check
def picker(desk):
    """Tiling only the windows picked."""
    names = ["TilePilot.testLinks", "TilePilot.recentWindowTiler.lastMode", "TilePilot.recentWindowTiler.preferredSelectionCount"]
    saved = {name: output("defaults", "read", APP_PREFERENCES, name).strip() for name in names}
    try:
        output("defaults", "write", APP_PREFERENCES, names[0], "-bool", "true")
        output("defaults", "write", APP_PREFERENCES, names[2], "-int", "2")
        panels = lambda: sum(w["app"] == "TilePilot" and w["layer"] == 3 for w in screen_windows())
        before = panels()
        feature("screen.pick-windows-to-tile")
        if not expect_soon(lambda: panels() > before, "the picker opens"):
            return
        link("internal/picker/tiled")
        link("internal/picker/apply")
        expect_soon(lambda: len(tiles(desk.index)) == 2, "two picked windows tile", 60)
        time.sleep(1)
        kept = [w["id"] for w in query("windows") if w["space"] == desk.index and w["id"] in desk.ids and w["is-floating"]]
        expect(len(kept) >= len(desk.ids) - 2, f"the other {len(kept)} float")
        feature("screen.undo-arrangement")
        expect_soon(lambda: active_desktop()["type"] == "float" and desk.is_back(), "Undo puts everything back")
    finally:
        for name, value in saved.items():
            if value:
                output("defaults", "write", APP_PREFERENCES, name, *(["-int"] if value.isdigit() else []), value)
            else:
                output("defaults", "delete", APP_PREFERENCES, name)


@check
def backdrop(desk):
    """Moving only the backdrop through the first three windows, then dismissing it."""
    display = active_desktop()["display"]
    rect = next([d["frame"][k] for k in "xywh"] for d in query("displays") if d["index"] == display)
    candidates = {w["id"] for w in query("windows") if w["space"] == desk.index and w["is-visible"]
                  and not w["is-minimized"] and w["subrole"] in ("", "AXStandardWindow")}
    stacked = order(candidates)
    if len(stacked) < 3 or stacked[0] != desk.focused:
        return print("--    needs three ordinary windows with the first focused")
    start = frames(candidates)
    x, y, width, height = rect

    def stack():
        """One read of the stack, ignoring click-through outlines."""
        windows = screen_windows()
        layer = next((w["id"] for w in windows if w["app"] == "TilePilot" and w["layer"] == 0 and w["frame"] == rect), None)
        control = any(w["app"] == "TilePilot" and w["layer"] == 3 and w["frame"][2:] in ([192, 34], [20, 20])
                      and x <= w["frame"][0] < x + width and y <= w["frame"][1] < y + height for w in windows)
        ids = [w["id"] for w in windows if w["id"] in candidates or w["id"] == layer]
        return (ids[:ids.index(layer)] if layer else None, control)

    # A second toggle would dismiss the user's own backdrop.
    if stack() != (None, False) or any(w["app"] == "TilePilot" and w["layer"] == 0 and w["frame"][0] == x
                                      and w["frame"][2] == width and w["frame"][3] >= height - 100 for w in screen_windows()):
        return print("--    a backdrop or full-sized TilePilot window is already there")
    try:
        feature("action.toggle-backdrop")
        if not expect_soon(lambda: stack() == (stacked[:1], True), "starts behind the focused window with corner controls", 3):
            return
        feature("action.backdrop-back")
        feature("action.backdrop-back")
        expect_soon(lambda: stack() == (stacked[:3], True), "two quick steps reveal the next two windows", 3)
        feature("action.backdrop-forward")
        expect_soon(lambda: stack() == (stacked[:2], True), "one step forward covers one window", 3)
        expect(same(frames(candidates), start) and order(candidates) == stacked, "frames and stacking stay the same")
        expect(focused() == desk.focused, "the keyboard stays with the same window")
    finally:
        if stack()[1]:
            feature("action.toggle-backdrop")
    expect_soon(lambda: stack() == (None, False), "both panels disappear", 3)


@check
def switches(desk):
    """Quick Settings by link, which is how their shortcuts run them."""
    for name, key in [("window-outlines", "showWindowOutlineOverlay"), ("window-badges", "showWindowBadgeOverlay"),
                      ("desktop-scrub", "desktopScrubEnabled")]:
        value = lambda: output("defaults", "read", APP_PREFERENCES, "TilePilot." + key).strip()
        before = value()
        feature("app.toggle-" + name)
        try:
            expect_soon(lambda: value() != before, f"{name} switches", 5)
        finally:
            if value() != before:
                feature("app.toggle-" + name)
        expect_soon(lambda: value() == before, "and back", 5)
    start = settle(desk.ids)
    feature("screen.toggle-desktop-tiling")
    if not expect_soon(lambda: active_desktop()["type"] != "float", "tiling switches on for this desktop", 60):
        return
    settle(desk.ids)
    feature("screen.toggle-desktop-tiling")
    expect_soon(lambda: active_desktop()["type"] == "float", "and off")
    settle(desk.ids)
    for _ in range(2):
        feature("screen.undo-arrangement")
        time.sleep(1.5)
    expect_soon(lambda: same(frames(desk.ids), start), "Undo, twice, puts the windows back")


@check
def notes(desk):
    """A shortcut that can't do anything says why."""
    panels = lambda: sum(w["app"] == "TilePilot" and w["layer"] == 25 for w in screen_windows())
    before = panels()
    link("desktop/16")
    expect_soon(lambda: panels() > before, "a note says that there is no such desktop", 3)
    expect_soon(lambda: panels() == before, "and goes away", 8)


def main():
    global unused_since
    arguments = sys.argv[1:]
    if "-h" in arguments or "--help" in arguments:
        return print(__doc__)
    wanted = [a for a in arguments if a != "--wait"] or list(CHECKS)
    for name in wanted:
        if name not in CHECKS:
            sys.exit(f"No check called {name}. There are: {', '.join(CHECKS)}.")
    if "--wait" in arguments:
        wait_until_unused()
    if is_locked():
        sys.exit("The Mac is locked.")
    unused_since = time.time() - idle_seconds()
    try:
        desk = Desktop()
    except Stop as reason:
        sys.exit(str(reason))
    try:
        for name in wanted:
            print(f"\n{name}: {CHECKS[name].__doc__}", flush=True)
            stop_if_used()
            if name == "backdrop":
                # This test only creates and removes panels. Restoring a layout would change focus.
                backdrop(desk)
            else:
                try:
                    CHECKS[name](desk)
                finally:
                    desk.put_back()
    except Stop as reason:
        print(f"\nStopped. {reason}")
        sys.exit(3)
    expect(same(settle(desk.ids), desk.frames), "\nevery window is back where it was")
    print(f"\n{failures} failed" if failures else "\nAll fine")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
