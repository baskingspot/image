#!/bin/sh
# The build passes the test binary and default seed. Keep explicit runner
# options in one process so filters, ordering and reports apply globally.
set -eu
if [ "$#" -gt 2 ] || [ -n "${TESTINGX_FILTER-}${TESTINGX_SKIP-}" ]; then
    exec "$@"
fi

# Disjoint module prefixes, with everything else (including new formats)
# in the last process. Wait for every runner even if one fails.
pids=
covered=
for group in '^jxl.,^png.' '^gif.' '^jpeg.,^webp.'; do
    "$@" --filter="$group" &
    pids="$pids $!"
    covered="${covered:+$covered,}$group"
done
status=0
"$@" --skip="$covered" || status=$?
for pid in $pids; do
    wait "$pid" || status=$?
done
exit "$status"
