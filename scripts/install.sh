#!/bin/sh
# Build miinii and install it, from a checkout or without one:
#
#   scripts/install.sh               # into ~/Applications, and open it
#   scripts/install.sh --helper      # and the fan helper, which asks for sudo
#   scripts/install.sh --uninstall   # both, the app and the helper
#
#   curl -fsSL https://raw.githubusercontent.com/joonhoekim/miinii/main/scripts/install.sh | sh
#
# APPS: where the app goes. MAC_SIGN_ID: the signing certificate (default: ad hoc). NO_OPEN=1: do not open it.

say() { printf 'miinii: %s\n' "$*"; }
die() { printf 'miinii: %s\n' "$*" >&2; exit 1; }

# The app's own process, by what it runs, not by name alone.
running() {
  pgrep -x -U "$(id -u)" miinii 2>/dev/null | while read -r pid; do
    case "$(ps -o comm= -p "$pid")" in */miinii.app/Contents/MacOS/miinii) echo "$pid" ;; esac
  done
}

# It gives the fans back before it ends.
stop() {
  pids=$(running)
  [ -n "$pids" ] || return 0
  for pid in $pids; do kill "$pid" 2>/dev/null || true; done
  i=0
  while [ -n "$(running)" ]; do
    i=$((i + 1))
    [ $i -le 50 ] || die "miinii does not quit. Quit it from its menu and run this again."
    sleep 0.2
  done
}

# Passed as text, as install-fand.sh does.
helper() {
  root=$(cat scripts/fand-root.sh)
  sudo /bin/sh -c "$root" fand-root "$@"
}

uninstall() {
  stop
  if [ -e "$installed" ] || [ -e "$plist" ]; then
    helper uninstall || die "The fan helper was not removed, so the app is left as well."
  fi
  rm -rf "$app"
  say "removed"
}

install() {
  xcrun --find swift >/dev/null 2>&1 || die "Xcode or its command line tools are needed: xcode-select --install"
  scripts/build-app.sh
  mkdir -p "$apps"
  new=$apps/.miinii.app.new
  rm -rf "$new"
  # Moved, not copied: with two of them, which one is opened at login is anyone's guess.
  mv dist/miinii.app "$new"
  stop
  rm -rf "$app"
  mv "$new" "$app"
  say "installed $app"
  bundled=$app/Contents/Helpers/miinii-fand
  if [ -n "$with_helper" ]; then
    cmp -s "$bundled" "$installed" || helper install "$bundled" "$(shasum -a 256 "$bundled" | cut -c1-64)"
    say "the fan helper is current"
  elif [ -e "$installed" ] && ! cmp -s "$bundled" "$installed"; then
    say "the fan helper is another version: update it from the Fans menu, or with --helper"
  fi
  [ "$NO_OPEN" = 1 ] || open "$app"
}

# Read to the end before anything is done, so half a download does nothing.
main() {
  set -e
  apps=${APPS:-$HOME/Applications}
  app=$apps/miinii.app
  installed=/Library/PrivilegedHelperTools/io.github.joonhoekim.miinii-fand
  plist=/Library/LaunchDaemons/io.github.joonhoekim.miinii-fand.plist
  with_helper= mode=install
  for a; do
    case $a in
      --helper) with_helper=1 ;;
      --uninstall) mode=uninstall ;;
      *) die "unknown option: $a" ;;
    esac
  done
  [ "$(uname -s) $(uname -m)" = "Darwin arm64" ] || die "Apple silicon Macs only"
  [ "$(id -u)" != 0 ] || die "not as root: sudo is asked for where it is needed"
  here=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd) || here=
  if [ -f "$0" ] && [ -f "$here/scripts/fand-root.sh" ]; then
    cd "$here"
    "$mode"
    return
  fi
  xcrun --find git >/dev/null 2>&1 || die "Xcode or its command line tools are needed: xcode-select --install"
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  git clone --quiet --depth 1 "${MIINII_REPO:-https://github.com/joonhoekim/miinii}" "$work/miinii"
  # Not from the pipe this is read from.
  sh "$work/miinii/scripts/install.sh" "$@" </dev/null
}

main "$@"
