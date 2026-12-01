#!/bin/sh -e
# Run the tests and list how much of each file they reach. The two programs' main files are left out:
# they only tie the tested parts to the system.
cd "$(dirname "$0")/.."
swift test --enable-code-coverage >/dev/null 2>&1
swift test --show-codecov-path 2>/dev/null | xargs plutil -extract data.0.files json -o - |
  /usr/bin/python3 -I -c '
import json, sys
hit = all_ = 0
for f in json.load(sys.stdin):
    if "/Sources/" in f["filename"]:
        s = f["summary"]["lines"]; hit += s["covered"]; all_ += s["count"]
        print("%6.1f%%  %s" % (s["percent"], f["filename"].split("/Sources/")[1]))
print("%6.1f%%  total" % (100 * hit / all_))'
