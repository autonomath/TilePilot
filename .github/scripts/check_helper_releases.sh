#!/usr/bin/env bash
# Opens an issue when yabai or skhd.zig has a newer release than scripts/prepare_bundled_helpers.sh pins.
# One issue per version: closing it skips that version, and the check won't open it again.
#
#   DRY_RUN=1 GITHUB_REPOSITORY=autonomath/TilePilot .github/scripts/check_helper_releases.sh
set -euo pipefail

PINS="${PINS:-scripts/prepare_bundled_helpers.sh}"
REPO="${GITHUB_REPOSITORY:?set GITHUB_REPOSITORY to owner/repo}"

pin() {
    local value
    value="$(sed -n "s/^$1=\"\(.*\)\"$/\1/p" "$PINS")"
    [[ -n "$value" ]] || { echo "error: no $1 in $PINS" >&2; exit 1; }
    echo "$value"
}

# True when version $1 sorts after version $2.
is_newer() { [[ "$1" != "$2" && "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" == "$1" ]]; }

sha256_of() { curl -fsSL "$1" | shasum -a 256 | cut -d' ' -f1; }

# Arguments: helper, bundled version, new tag, release date, link, new pin lines, what else to check.
# shellcheck disable=SC2016 # the backticks are Markdown
issue_body() {
    printf '%s %s came out on %s: %s\n\n' "$1" "$3" "$4" "$5"
    printf 'TilePilot bundles %s %s. To update, set these in `scripts/prepare_bundled_helpers.sh`:\n\n```sh\n%s\n```\n\n' "$1" "$2" "$6"
    printf 'Then update the version in `AGENTS.md` and `Tests/TilePilotTests/HelperStartFailureDiagnosisTests.swift`, build with `scripts/package_dev_app.sh`, and check window control and shortcuts on a Mac with SIP on before releasing.\n\n'
    [[ -z "${7:-}" ]] || printf '%s\n\n' "$7"
    printf "Close this issue to skip this version; the monthly check won't open it again.\n"
}

open_issue() {
    local title=$1 body=$2
    if gh issue list -R "$REPO" --state all --limit 100 --search "\"$title\" in:title" --json title --jq '.[].title' \
        | grep -qxF -- "$title"; then
        echo "$title: an issue already exists"
        return
    fi
    if [[ "${DRY_RUN:-0}" == 1 ]]; then
        printf 'Would open: %s\n\n%s\n' "$title" "$body"
        return
    fi
    gh issue create -R "$REPO" --title "$title" --body "$body"
}

check_yabai() {
    local pinned release tag published version commit url pins checks
    pinned="$(pin YABAI_VERSION)"
    release="$(gh api repos/asmvik/yabai/releases/latest --jq '.tag_name + " " + .published_at[:10]')"
    read -r tag published <<<"$release"
    version="${tag#v}"
    if ! is_newer "$version" "$pinned"; then
        echo "yabai: bundled $pinned, latest release $version"
        return
    fi
    # TilePilot builds yabai from source with a patch, so the ready-made program of a release won't do.
    commit="$(gh api "repos/asmvik/yabai/commits/$tag" --jq '.sha')"
    url="https://codeload.github.com/asmvik/yabai/tar.gz/refs/tags/$tag"
    pins="$(printf 'YABAI_VERSION="%s"\nYABAI_SOURCE_REVISION="%s"\nYABAI_SOURCE_URL="%s"\nYABAI_SOURCE_SHA256="%s"' \
        "$version" "$commit" "$url" "$(sha256_of "$url")")"
    # shellcheck disable=SC2016 # the backticks are Markdown
    checks='Compare three things with the new source first: whether `scripts/patches/yabai-skip-closed-windows.patch` still applies and still makes sense, whether `YabaiSocket.swift` still matches `client_send_message` in `src/yabai.c`, and whether `TileJoinOrder.swift` still matches how `src/view.c` splits and balances.'
    open_issue "Bundle yabai $version" \
        "$(issue_body yabai "$pinned" "$tag" "$published" "https://github.com/asmvik/yabai/releases/tag/$tag" "$pins" "$checks")"
}

check_skhd_zig() {
    local pinned release tag published version commit url pins
    pinned="$(pin SKHD_ZIG_VERSION)"
    release="$(gh api repos/jackielii/skhd.zig/releases/latest --jq '.tag_name + " " + .published_at[:10]')"
    read -r tag published <<<"$release"
    version="${tag#v}"
    if ! is_newer "$version" "$pinned"; then
        echo "skhd.zig: bundled $pinned, latest release $version"
        return
    fi
    commit="$(gh api "repos/jackielii/skhd.zig/commits/$tag" --jq '.sha')"
    url="https://codeload.github.com/jackielii/skhd.zig/tar.gz/refs/tags/$tag"
    pins="$(printf 'SKHD_ZIG_VERSION="%s"\nSKHD_ZIG_SOURCE_REVISION="%s"\nSKHD_ZIG_SOURCE_URL="%s"\nSKHD_ZIG_SOURCE_SHA256="%s"\n# and ZIG_VERSION with its two checksums, if its build.zig.zon asks for a newer Zig' \
        "$version" "$commit" "$url" "$(sha256_of "$url")")"
    open_issue "Bundle skhd.zig $version" \
        "$(issue_body skhd.zig "$pinned" "$tag" "$published" "https://github.com/jackielii/skhd.zig/releases/tag/$tag" "$pins")"
}

check_yabai
check_skhd_zig
