#!/bin/sh -e
# Install the fan helper as a root LaunchDaemon, or remove it with --uninstall.
# The binary goes where only root can write: launchd runs it as root.
cd "$(dirname "$0")/.."
label=io.github.joonhoekim.miinii-fand
# Not under /usr/local, which a user may own on some machines.
bin=/Library/PrivilegedHelperTools/$label
plist=/Library/LaunchDaemons/$label.plist

# Stopping it gives the fans back first. bootout returns before the process is gone.
if sudo launchctl print "system/$label" >/dev/null 2>&1; then
  sudo launchctl bootout "system/$label"
  n=0
  while sudo launchctl print "system/$label" >/dev/null 2>&1; do
    n=$((n + 1))
    [ "$n" -lt 75 ] || { echo "the helper does not stop" >&2; exit 1; }
    sleep 0.2
  done
fi
if [ "$1" = --uninstall ]; then
  if sudo test -e /var/db/miinii-fand.held; then
    echo "the fans were not given back; not removing the helper" >&2
    exit 1
  fi
  sudo rm -f "$plist" "$bin" /var/log/miinii-fand.log /var/run/miinii-fand.lock /var/run/miinii-fand.sock
  echo "removed"
  exit 0
fi

swift build -c release --product miinii-fand
[ -d "${bin%/*}" ] || sudo install -d -o root -g wheel -m 755 "${bin%/*}"
sudo install -o root -g wheel -m 755 "$(swift build -c release --show-bin-path)/miinii-fand" "$bin"
sudo tee "$plist" >/dev/null <<PLIST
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
sudo chown root:wheel "$plist"
sudo chmod 644 "$plist"
sudo launchctl bootstrap system "$plist"
echo "installed"
