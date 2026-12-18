#!/bin/sh
# One pass over all sources, counting the last line even without a newline.
set -eu
. tools/sources.sh
sources | tr '\n' '\0' | xargs -0 awk -v limit="$size_limit" '
    function check() {
        if (lines > limit) {
            printf "%s: %d lines, over the %d-line limit: split it\n", file, lines, limit
            failed = 1
        }
    }
    FNR == 1 { check(); file = FILENAME }
    { lines = FNR }
    END { check(); exit failed }
' >&2
