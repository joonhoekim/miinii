#!/bin/sh -e
# Install the fan helper as a root LaunchDaemon, or remove it with --uninstall.
# The app's menu does the same with what build-app.sh puts in the app.
cd "$(dirname "$0")/.."
root=$(cat scripts/fand-root.sh)
if [ "$1" = --uninstall ]; then
  sudo /bin/sh -c "$root" fand-root uninstall
  echo "removed"
else
  scripts/build-app.sh
  helper=$PWD/dist/miinii.app/Contents/Helpers/miinii-fand
  sudo /bin/sh -c "$root" fand-root install "$helper" "$(shasum -a 256 "$helper" | cut -c1-64)"
  echo "installed"
fi
