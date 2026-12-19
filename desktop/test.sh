#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p dist
swiftc -DTESTING -parse-as-library Engine.swift Tunnel.swift Cloud.swift Idle.swift Automation.swift Studio.swift CloudTests.swift Tests.swift -o dist/tests
node smoke.mjs "${1:-../../RunComfy迁移/实跑/RC-Canoe-Film_00001-audio.mp4}"
