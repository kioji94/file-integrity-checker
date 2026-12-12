#!/usr/bin/env bash
# Test suite for integrity-check. Plain bash, no external framework.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOL="$ROOT/integrity-check"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

export INTEGRITY_DB="$WORK/db/hashes.db"
LOGS="$WORK/logs"
PASS=0
FAIL=0
OUT=""
RC=0

run() { OUT="$("$@" 2>&1)"; RC=$?; }

ok()   { PASS=$((PASS + 1)); echo "  ok   - $1"; }
nok() {
  local line
  FAIL=$((FAIL + 1)); echo "  FAIL - $1"; echo "         rc=$RC output:"
  while IFS= read -r line; do echo "         | $line"; done <<<"$OUT"
}

assert_rc() { if [[ $RC -eq $1 ]]; then ok "$2"; else nok "$2 (expected rc=$1)"; fi; }
assert_has() { if grep -qF -- "$1" <<<"$OUT"; then ok "$2"; else nok "$2 (missing: $1)"; fi; }
assert_lacks() { if grep -qF -- "$1" <<<"$OUT"; then nok "$2 (unexpected: $1)"; else ok "$2"; fi; }

setup() {
  rm -rf "$LOGS" "$WORK/db"
  mkdir -p "$LOGS/sub"
  printf 'Dec 12 10:00:01 host sshd[1]: Accepted publickey for admin\n' > "$LOGS/syslog"
  printf 'Dec 12 10:00:02 host sudo: admin : TTY=pts/0 ; COMMAND=/bin/ls\n' > "$LOGS/auth.log"
  printf 'app started\napp ready\n' > "$LOGS/sub/app.log"
  printf 'spaces in name\n' > "$LOGS/file with spaces.log"
}

echo "== init =="
setup
run "$TOOL" init "$LOGS"
assert_rc 0 "init directory succeeds"
assert_has "Hashes stored successfully." "init prints success message"
assert_has "4 file(s)" "init counts files recursively"
mode="$(stat -c %a "$INTEGRITY_DB")"
if [[ $mode == "600" ]]; then ok "database mode is 600"; else OUT="mode: $mode"; nok "database mode is 600"; fi
mode="$(stat -c %a "$(dirname "$INTEGRITY_DB")")"
if [[ $mode == "700" ]]; then ok "database directory mode is 700"; else OUT="mode: $mode"; nok "database directory mode is 700"; fi

run "$TOOL" init "$LOGS"
assert_rc 2 "second init is refused"
assert_has "already initialized" "refusal explains why"
run "$TOOL" init --force "$LOGS"
assert_rc 0 "init --force re-initializes"

echo "== known hash =="
setup
printf 'abc' > "$LOGS/abc.txt"
run "$TOOL" init "$LOGS/abc.txt"
if grep -q 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad' "$INTEGRITY_DB"; then
  ok "stores the correct SHA-256 digest"
else
  OUT="$(cat "$INTEGRITY_DB")"; nok "stores the correct SHA-256 digest"
fi

echo "== check: unmodified =="
setup
"$TOOL" init "$LOGS" >/dev/null
run "$TOOL" check "$LOGS"
assert_rc 0 "check directory (clean) exits 0"
assert_has "Status: Unmodified" "check directory (clean) reports Unmodified"
run "$TOOL" check "$LOGS/auth.log"
assert_rc 0 "check single file (clean) exits 0"
assert_has "Status: Unmodified" "check single file (clean) reports Unmodified"

echo "== check: modified =="
echo "Dec 12 10:05:00 host evil: injected line" >> "$LOGS/syslog"
run "$TOOL" check "$LOGS/syslog"
assert_rc 1 "appended line is detected (single file)"
assert_has "Status: Modified (Hash mismatch)" "single file reports hash mismatch"
run "$TOOL" check "$LOGS/auth.log"
assert_rc 0 "untouched file is still Unmodified"
run "$TOOL" check "$LOGS"
assert_rc 1 "directory check exits 1"
assert_has "MODIFIED    $LOGS/syslog" "directory check names the modified file"
assert_lacks "MODIFIED    $LOGS/auth.log" "directory check does not flag clean files"

echo "== check: same-size edit =="
setup
"$TOOL" init "$LOGS" >/dev/null
printf 'Dec 12 10:00:01 host sshd[1]: Accepted publickey for admiN\n' > "$LOGS/syslog"
run "$TOOL" check "$LOGS/syslog"
assert_rc 1 "single-character change is detected"

echo "== check: missing / new =="
setup
"$TOOL" init "$LOGS" >/dev/null
rm "$LOGS/auth.log"
echo "planted" > "$LOGS/new.log"
run "$TOOL" check "$LOGS"
assert_rc 1 "missing + new files give exit 1"
assert_has "MISSING     $LOGS/auth.log" "deleted file reported as MISSING"
assert_has "NEW         $LOGS/new.log" "unknown file reported as NEW"
run "$TOOL" check "$LOGS/auth.log"
assert_rc 1 "single deleted file exits 1"
assert_has "Status: Missing" "single deleted file reports Missing"
run "$TOOL" check "$LOGS/new.log"
assert_rc 1 "untracked single file exits 1"
assert_has "Status: Untracked" "untracked single file reports Untracked"

echo "== names with spaces =="
setup
"$TOOL" init "$LOGS" >/dev/null
echo "tampered" >> "$LOGS/file with spaces.log"
run "$TOOL" check "$LOGS"
assert_has "MODIFIED    $LOGS/file with spaces.log" "file name with spaces handled"

echo "== update =="
setup
"$TOOL" init "$LOGS" >/dev/null
echo "legit rotation" >> "$LOGS/syslog"
run "$TOOL" update "$LOGS/syslog"
assert_rc 0 "update single file exits 0"
assert_has "Hash updated successfully." "update prints success message"
run "$TOOL" check "$LOGS/syslog"
assert_rc 0 "file is Unmodified after update"
rm "$LOGS/auth.log"
echo "x" > "$LOGS/extra.log"
run "$TOOL" update "$LOGS"
assert_rc 0 "update directory exits 0"
run "$TOOL" check "$LOGS"
assert_rc 0 "directory clean after update (deleted dropped, new added)"
rm "$LOGS/extra.log"
run "$TOOL" update "$LOGS/extra.log"
assert_has "Entry removed" "update drops entry of a deleted file"

echo "== relative paths =="
setup
( cd "$LOGS" && "$TOOL" init syslog >/dev/null )
run bash -c "cd '$LOGS' && '$TOOL' check ./syslog"
assert_rc 0 "relative path resolves to the stored absolute path"

echo "== database inside the monitored directory =="
setup
export INTEGRITY_DB="$LOGS/hashes.db"
"$TOOL" init "$LOGS" >/dev/null
run "$TOOL" check "$LOGS"
assert_rc 0 "database file is excluded from its own checks"
export INTEGRITY_DB="$WORK/db/hashes.db"

echo "== --db option =="
setup
run "$TOOL" --db "$WORK/custom.db" init "$LOGS"
assert_rc 0 "--db init succeeds"
if [[ -f "$WORK/custom.db" ]]; then ok "--db database created at requested path"; else OUT=""; nok "--db database created at requested path"; fi

echo "== errors =="
setup
rm -rf "$WORK/db"
run "$TOOL" check "$LOGS"
assert_rc 2 "check before init exits 2"
assert_has "run 'integrity-check init" "check before init explains next step"
run "$TOOL" init "$WORK/does-not-exist"
assert_rc 2 "init on missing path exits 2"
run "$TOOL"
assert_rc 2 "no arguments exits 2"
run "$TOOL" frobnicate "$LOGS"
assert_rc 2 "unknown command exits 2"
run "$TOOL" check
assert_rc 2 "missing path exits 2"
run "$TOOL" --help
assert_rc 0 "--help exits 0"

echo
echo "Passed: $PASS   Failed: $FAIL"
[[ $FAIL -eq 0 ]]
