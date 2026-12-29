import Foundation

/// The "yabai" command that shortcuts run. yabai is off while nothing is tiled, and then TilePilot
/// carries out what shortcuts ask of it: over its socket, or through a tilepilot://yabai link, which
/// also starts TilePilot when it isn't running.
enum YabaiCommandScript {
    static let linkHost = "yabai"

    static func text(managedPath: String, socketPath: String, openPath: String = "/usr/bin/open") -> String {
        """
        #!/bin/sh
        # Written by TilePilot. yabai runs only while a desktop is tiled. The rest of the time,
        # TilePilot answers for it.
        yabai=\(quoted(managedPath))
        for other in /opt/homebrew/bin/yabai /usr/local/bin/yabai; do
          [ -x "$yabai" ] || yabai=$other
        done

        # Prints TilePilot's answer and exits, or returns when it isn't running or isn't the one to ask.
        words=
        ask_tilepilot() {
          case "$1 $2" in
            "-m window" | "-m space" | "-m display" | "-m query") shift ;;
            *) return ;;
          esac
          words=
          for word in "$@"; do
            case "$word" in
              "" | *[!A-Za-z0-9:.,_=-]*) words=; return ;;
            esac
            words="$words/$word"
          done
          reply=$(printf '%s\\n' "$words" | /usr/bin/nc -U -w 60 \(quoted(socketPath)) 2>/dev/null)
          case "$reply" in
            0*)
              reply=${reply#0}
              [ -z "$reply" ] || printf '%s\\n' "${reply#?}"
              exit 0 ;;
            1*)
              reply=${reply#1}
              printf '%s\\n' "${reply#?}" >&2
              exit 1 ;;
          esac
        }

        # TilePilot remembers which desktops are tiled, and on macOS 27 only it can switch desktops.
        # It does both even while yabai runs.
        case "$*" in
          "-m space "*"--layout "* | "-m space --focus "*) ask_tilepilot "$@" ;;
        esac

        error='yabai is not installed.'
        status=127
        if [ -x "$yabai" ]; then
          exec 3>&1
          error=$("$yabai" "$@" 2>&1 >&3)
          status=$?
          case "$error" in
            *"failed to connect to socket"*) ;;
            *)
              [ -z "$error" ] || printf '%s\\n' "$error" >&2
              exit $status ;;
          esac
        fi

        ask_tilepilot "$@"
        # TilePilot isn't running, so start it, without its window.
        [ -z "$words" ] || [ "$2" = query ] || exec \(quoted(openPath)) -g -u "tilepilot://\(linkHost)$words" --args \(TilePilotLaunchPolicy.loginLaunchArgument)
        printf '%s\\n' "$error" >&2
        exit $status

        """
    }

    private static func quoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The yabai arguments in a link made by the script, or nil for any other link. Any web page can
    /// make a link, and yabai can run shell commands, so only what TilePilot does itself gets through.
    static func arguments(in url: URL) -> [String]? {
        guard url.scheme == "tilepilot", url.host() == linkHost else { return nil }
        let words = url.path(percentEncoded: false).split(separator: "/").map(String.init)
        return WindowCommand.parse(words) == nil ? nil : words
    }
}
