#!/bin/sh
# Builds guard/cmu/modules/uiterm/payload/systemApp.js.patched from YOUR OWN stock v74 systemApp.js.
# The stock file (Johnson Controls / Mazda) is not distributed in this repository; only the diff is.
# Usage: sh guard/tools/make-uiterm-payload.sh <path-to-stock>/jci/gui/apps/system/js/systemApp.js
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
PAY="$HERE/../cmu/modules/uiterm/payload"
SRC="${1:-$HERE/../../stock/v74/jci/gui/apps/system/js/systemApp.js}"
[ -f "$SRC" ] || { echo "stock systemApp.js not found: $SRC" >&2; exit 1; }
patch -s -o "$PAY/systemApp.js.patched" "$SRC" "$PAY/systemApp-terminal.diff"
got=$(md5sum "$PAY/systemApp.js.patched" | cut -d' ' -f1)
[ "$got" = "a9cdde3ecde4647183d1e4d6575978a7" ] || { echo "md5 mismatch ($got): is your stock file v74.00.324?" >&2; rm -f "$PAY/systemApp.js.patched"; exit 1; }
echo "OK: $PAY/systemApp.js.patched (md5 $got)"
