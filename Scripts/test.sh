#!/bin/bash
# Runs the test suite.
#
# The tests use Swift Testing. Full Xcode finds its macro plugin on its own; the
# stand-alone Command Line Tools ship the plugin but don't put it on the search
# path, so it is added here when Xcode isn't the active toolchain. (XCTest isn't
# available under the Command Line Tools at all, which is why the suite doesn't
# use it.)
set -euo pipefail
cd "$(dirname "$0")/.."

flags=()
developer_dir="$(xcode-select -p 2>/dev/null || true)"
plugin_dir="$developer_dir/usr/lib/swift/host/plugins/testing"
if [[ "$developer_dir" == */CommandLineTools && -d "$plugin_dir" ]]; then
    flags+=(-Xswiftc -plugin-path -Xswiftc "$plugin_dir")
fi

exec swift test ${flags[@]+"${flags[@]}"} "$@"
