#!/usr/bin/env bash
# End-to-end smoke test that replays the walkthrough from the project brief.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOL="$ROOT/integrity-check"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export INTEGRITY_DB="$WORK/db/hashes.db"

LOGDIR="$WORK/log"
mkdir -p "$LOGDIR"
echo "Dec 12 10:00:01 host kernel: boot ok"  > "$LOGDIR/syslog"
echo "Dec 12 10:00:02 host sshd: login ok"   > "$LOGDIR/auth.log"

step() { echo; echo "> $*"; }

step "integrity-check init $LOGDIR"
"$TOOL" init "$LOGDIR"

step "integrity-check check $LOGDIR/auth.log   (expect: Unmodified)"
out="$("$TOOL" check "$LOGDIR/auth.log")"; echo "$out"
grep -q "Status: Unmodified" <<<"$out"

step "simulate tampering of syslog"
echo "Dec 12 10:09:09 host evil: injected" >> "$LOGDIR/syslog"

step "integrity-check check $LOGDIR/syslog   (expect: Modified, exit 1)"
rc=0; out="$("$TOOL" check "$LOGDIR/syslog")" || rc=$?; echo "$out"
[[ $rc -eq 1 ]]
grep -q "Status: Modified (Hash mismatch)" <<<"$out"

step "integrity-check check $LOGDIR   (expect: syslog reported, exit 1)"
rc=0; out="$("$TOOL" check "$LOGDIR")" || rc=$?; echo "$out"
[[ $rc -eq 1 ]]
grep -q "MODIFIED    $LOGDIR/syslog" <<<"$out"

step "integrity-check update $LOGDIR/syslog"
out="$("$TOOL" update "$LOGDIR/syslog")"; echo "$out"
grep -q "Hash updated successfully." <<<"$out"

step "integrity-check check $LOGDIR   (expect: Unmodified)"
out="$("$TOOL" check "$LOGDIR")"; echo "$out"
grep -q "Status: Unmodified" <<<"$out"

echo
echo "Smoke test passed."
