#!/usr/bin/env bash
# web-install.sh — the one-line install for people outside the repository:
#
#   curl -fsSL https://3knightcz.github.io/notch-deck-updates/install.sh | bash
#
# CI publishes this file as `install.sh` next to the appcast in the public
# channel repository (main-build.yml). It downloads the newest zip the appcast
# points at, installs it into /Applications and launches it.
#
# Why curl and not a Download button: the app is only ad-hoc signed, not
# notarized. Gatekeeper checks only files carrying `com.apple.quarantine`, and
# that attribute is written by browsers, Mail, Messages and AirDrop, not by
# curl. MEASURED 2026-12-07 on macOS 26: an ad-hoc signed app downloaded with
# curl launched; the same app carrying a browser's quarantine value was refused.
# Once the app is notarized this script still works; it just stops being the
# only way in.
#
# Everything sits inside main(), called on the very last line: a connection that
# drops halfway through `curl | bash` leaves a truncated script, and bash would
# otherwise run whatever prefix arrived.
set -euo pipefail

main() {
  local feed="https://3knightcz.github.io/notch-deck-updates/appcast.xml"
  local app_name="Notch Deck"
  local bundle_id="app.notchdeck"
  local install_dir="${NOTCHDECK_INSTALL_DIR:-/Applications}"
  local destination="${install_dir}/${app_name}.app"

  fail() { echo "ERROR: $*" >&2; exit 1; }

  # Both are hard limits of the build (arm64 only, LSMinimumSystemVersion 26.0).
  # Checked up front because Finder's own refusal names neither.
  [[ "$(uname -s)" == "Darwin" ]] || fail "Notch Deck runs on macOS only."
  [[ "$(uname -m)" == "arm64" ]] || fail "Notch Deck needs a Mac with Apple silicon."
  local major
  major="$(sw_vers -productVersion | cut -d. -f1)"
  (( major >= 26 )) || fail "Notch Deck needs macOS 26 or newer (this Mac has $(sw_vers -productVersion))."

  echo "==> Looking up the newest build…"
  local zip_url
  zip_url="$(curl -fsSL "${feed}" | grep -oE 'url="https://[^"]+\.zip"' | head -1 | cut -d'"' -f2)" \
    || fail "could not read ${feed}."
  [[ -n "${zip_url}" ]] || fail "${feed} names no download."

  # Global, not `local`: the EXIT trap fires after main() has returned, when a
  # local would already be gone and `set -u` would fail the whole install.
  work="$(mktemp -d)"
  trap 'rm -rf "${work}"' EXIT INT TERM

  echo "==> Downloading ${zip_url##*/}…"
  curl -fsSL -o "${work}/app.zip" "${zip_url}" || fail "the download failed."
  ditto -x -k "${work}/app.zip" "${work}" || fail "the archive could not be unpacked."
  [[ -d "${work}/${app_name}.app" ]] || fail "the archive does not contain ${app_name}.app."
  codesign --verify --deep --strict "${work}/${app_name}.app" 2>/dev/null \
    || fail "the downloaded app's signature does not verify; nothing was installed."

  # Never delete someone else's app that happens to share the name.
  if [[ -e "${destination}" ]]; then
    local existing_id
    existing_id="$(defaults read "${destination}/Contents/Info" CFBundleIdentifier 2>/dev/null || true)"
    [[ "${existing_id}" == "${bundle_id}" ]] \
      || fail "${destination} exists and is not Notch Deck (${existing_id:-no bundle id}). Remove it yourself and run this again."
  fi

  # Replacing the bundle of a running process breaks it, so the copy running
  # from the destination is asked to quit first, the way the user would quit
  # it. Only that copy: one running from elsewhere is not in the way.
  local running="^${destination}/Contents/MacOS/"
  if pgrep -qf "${running}"; then
    echo "==> Quitting the running Notch Deck…"
    osascript -e "quit app id \"${bundle_id}\"" >/dev/null 2>&1 || true
    local i
    for i in {1..20}; do
      pgrep -qf "${running}" || break
      sleep 0.5
    done
    if pgrep -qf "${running}"; then
      fail "Notch Deck is still running. Quit it from its menu and run this again."
    fi
  fi

  echo "==> Installing into ${install_dir}…"
  mkdir -p "${install_dir}"
  rm -rf "${destination}"
  ditto "${work}/${app_name}.app" "${destination}" \
    || fail "could not write to ${install_dir}. An account that is not an administrator can install into ~/Applications: NOTCHDECK_INSTALL_DIR=~/Applications"

  if [[ "${NOTCHDECK_NO_LAUNCH:-}" != "1" ]]; then
    open "${destination}"
  fi
  echo
  echo "Done: ${destination}"
  echo "Updates arrive inside the app from now on; this script is needed only once."
}

main "$@"
