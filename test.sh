#!/bin/zsh
# Tests typing, corrections and spoken commands against a simulated text box. Needs no permissions.
set -e
cd "${0:A:h}"
[[ -d vendor/tinyasr/include ]] || { echo "Run ./build.sh first"; exit 1; }
out=$(mktemp -d)
swiftc -swift-version 5 -import-objc-header Sources/Bridge.h Tests/main.swift Sources/{Typer,System,Corrections}.swift -o "$out/tests"
"$out/tests" | tee "$out/log"
rm "$out/tests"
grep -q "ALL OK" "$out/log"
