#!/bin/bash
set -eu
swiftc -DCASTROOM_TEST -O -module-cache-path build/cache mac/{Stream,Adaptive,Transport,Pairing,Library,Preview,Relay}.swift tests/device/main.swift -o build/receiver-test
