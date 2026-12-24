# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# What the web engine is built with, read by build.sh and tools.sh: the versions, and the SHA-256 of each download.
swift_version=6.4.4
swift_sha256=8ecb914aee986ea04776d845a1c9409293ff125e212945763bb6890756c005e1
swift_wasm_sha256=01e9c7af493f398d545050d5279901fff0fd9f3d0bd2fb345fd5ea862063a734
binaryen_version=version_134.a
binaryen_sha256=59b85a599916ea2956cf2cd83d7daf26911b3aa695c2102bb1daf39b818d732c
# Where tools.sh puts them, and build.sh looks first.
web_tools=${WEB_TOOLS:-$HOME/Library/Developer/dimensional-web}
