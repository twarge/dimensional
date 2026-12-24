#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Prints what each failing test found, from a result bundle. `make test`
# builds quietly, so its log names a failing test but not why.
result="$1"
[ -e "$result" ] || exit 0
xcrun xcresulttool get test-results summary --path "$result" |
  python3 -c 'import json, sys
for f in json.load(sys.stdin).get("testFailures", []):
    print(f.get("testIdentifierString", ""), "\n", f.get("failureText", ""), "\n", file=sys.stderr)'
