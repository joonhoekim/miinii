# The part of installing the fan helper that runs as root. Not run by its path, which a user can
# write to: callers read it first and hand over its text (sh -c "$text" name arguments).
#
#   install <helper> <sha256>   the helper is copied where only root can write, then checked
#   uninstall
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 022
label=io.github.joonhoekim.miinii-fand
# Not under /usr/local, which a user may own on some machines.
dir=/Library/PrivilegedHelperTools
bin=$dir/$label
plist=/Library/LaunchDaemons/$label.plist
held=/var/db/miinii-fand.held

fail() { echo "$1" >&2; exit 1; }
loaded() { launchctl print "system/$label" >/dev/null 2>&1; }

# Stopping it gives the fans back first. bootout returns before the process is gone.
stop() {
  loaded || return 0
  launchctl bootout "system/$label" || true
  n=0
  while loaded; do
    n=$((n + 1))
    [ "$n" -lt 75 ] || fail "The fan helper does not stop."
    sleep 0.2
  done
}

start() {
  launchctl enable "system/$label"
  n=0
  until launchctl bootstrap system "$plist" 2>/dev/null; do
    n=$((n + 1))
    [ "$n" -lt 10 ] || fail "launchd did not take the fan helper."
    sleep 0.5
  done
}

[ "$(id -u)" = 0 ] || fail "This needs root."

case "${1:-}" in
uninstall)
  stop
  if [ -e "$held" ]; then
    # Only a running helper goes on trying.
    [ -f "$plist" ] && [ -x "$bin" ] && start
    fail "The fans were not given back to macOS, so the helper was kept."
  fi
  rm -f "$plist" "$bin" /var/log/miinii-fand.log /var/run/miinii-fand.lock /var/run/miinii-fand.sock
  ;;
install)
  [ "$#" = 3 ] || fail "install needs the helper and its SHA-256."
  [ ! -L "$dir" ] || fail "$dir is a link."
  [ -d "$dir" ] || install -d -o root -g wheel -m 755 "$dir"
  [ "$(stat -f %u "$dir")" = 0 ] && [ $((0$(stat -f %Lp "$dir") & 022)) = 0 ] ||
    fail "$dir can be written to by others than root."
  work=$(mktemp -d "$dir/.miinii.XXXXXX")
  trap 'rm -rf "$work"' EXIT
  [ -f "$2" ] || fail "The fan helper is missing."
  cp -X "$2" "$work/fand"
  [ "$(shasum -a 256 "$work/fand" | cut -c1-64)" = "$3" ] || fail "The fan helper changed before it was installed."
  cat > "$work/plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array><string>$bin</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ThrottleInterval</key><integer>1</integer>
  <key>ExitTimeOut</key><integer>10</integer>
  <key>StandardErrorPath</key><string>/var/log/miinii-fand.log</string>
</dict></plist>
PLIST
  chown root:wheel "$work/fand" "$work/plist"
  chmod 755 "$work/fand"
  chmod 644 "$work/plist"
  # Nothing is stopped before all that can fail has been done. mv, as the old one may be running.
  stop
  mv -f "$work/fand" "$bin"
  mv -f "$work/plist" "$plist"
  start
  ;;
*) fail "install or uninstall?" ;;
esac
