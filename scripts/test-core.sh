#!/bin/sh
# Local equivalent of the Linux job in .github/workflows/build-unsigned-ios.yml.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
swift test --package-path "$root/Packages/FTMSKit"
