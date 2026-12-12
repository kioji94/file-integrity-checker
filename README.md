# File Integrity Checker

A small, dependency-free Bash tool that detects tampering of log files. It computes a **SHA-256** hash for every file, stores the hashes as a baseline, and on later runs compares the current hashes against that baseline, reporting anything that was modified, deleted or added.

[![GitHub Actions](https://img.shields.io/badge/CI-GitHub%20Actions-2088FF)](.github/workflows/ci.yml)
[![GitLab CI](https://img.shields.io/badge/CI-GitLab%20CI-FC6D26)](.gitlab-ci.yml)

## Features

- Accepts a **single file or a whole directory** (recursive)
- SHA-256 hashing (`sha256sum`, falls back to `shasum -a 256`)
- Baseline stored in a protected database (`chmod 600`, directory `700`)
- Clear reporting: `MODIFIED`, `MISSING`, `NEW`, `UNREADABLE`
- Script-friendly **exit codes** (`0` clean, `1` discrepancies, `2` error)
- Manual re-initialization with `update` or `init --force`
- Handles file names with spaces and special characters
- Automated tests + CI on GitHub Actions and GitLab CI

## Requirements

Bash 4.4+, GNU coreutils (`sha256sum`, `realpath`, `sort`), `find`, `awk`. Present by default on virtually every Linux distribution.

## Installation

```bash
git clone https://github.com/kioji94/file-integrity-checker.git
cd file-integrity-checker
chmod +x integrity-check
sudo install -m 0755 integrity-check /usr/local/bin/integrity-check   # optional
```

## Usage

```text
integrity-check [options] init   [--force] <file|dir>
integrity-check [options] check  <file|dir>
integrity-check [options] update <file|dir>
```

| Command  | What it does |
|----------|--------------|
| `init`   | Computes and stores hashes (first use). Refuses to overwrite an existing baseline unless `--force` is given. |
| `check`  | Recomputes hashes and compares them with the stored ones. |
| `update` | Manual re-initialization: accepts the current content as the new baseline. For a directory, entries of deleted files are dropped. |

| Option | Description |
|--------|-------------|
| `-d, --db <file>` | Hash database location (default: `$INTEGRITY_DB`, else `~/.local/share/integrity-check/hashes.db`) |
| `-f, --force` | With `init`: overwrite an existing baseline |
| `-v, --verbose` | With `check` on a directory: also list unmodified files |
| `-h, --help` / `--version` | Help / version |

### Walkthrough

```console
$ ./integrity-check init /var/log
Hashes stored successfully.
  42 file(s) tracked in /root/.local/share/integrity-check/hashes.db

$ ./integrity-check check /var/log/auth.log
Status: Unmodified

$ ./integrity-check check /var/log/syslog
Status: Modified (Hash mismatch)
  expected: 9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08
  actual:   2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e886266e7ae

$ ./integrity-check check /var/log          # whole directory
MODIFIED    /var/log/syslog
              expected 9f86d081...
              actual   2c26b46b...
MISSING     /var/log/old.log
NEW         /var/log/planted.log

Summary: 39 unmodified, 1 modified, 1 missing, 1 new, 0 unreadable
Status: Discrepancies found (possible tampering)

$ ./integrity-check update /var/log/syslog
Hash updated successfully.
```

> The original brief writes `./integrity-check -check /var/log/auth.log`; the correct form is the `check` sub-command, as above.

### Exit codes

| Code | Meaning |
|------|---------|
| `0` | Everything matches the baseline |
| `1` | Discrepancies found (modified, missing, new, or unreadable files) |
| `2` | Usage or runtime error (bad arguments, no baseline yet, unreadable files during `init`) |

This makes it easy to use in cron jobs and monitoring:

```bash
# /etc/cron.hourly/log-integrity
integrity-check check /var/log/archive || logger -p auth.crit "Log integrity check FAILED"
```

## How it works

1. `init` walks the target (`find -H ... -type f`), hashes each regular file and writes one line per file to the database: `<sha256><TAB><absolute path>`. If any file cannot be read, nothing is stored, so a baseline is never silently partial.
2. `check` recomputes the hashes and compares them with the database entries for that path (or for everything under that directory prefix). Files on disk but not in the database are `NEW`; entries whose file is gone are `MISSING`.
3. `update` replaces the entry (or all entries under a directory) with fresh hashes.

Design choices worth knowing:

- Paths are normalized to absolute form, so `check ./syslog` matches an `init /var/log/syslog` baseline.
- Files are hashed through stdin, so `sha256sum`'s escaping of unusual file names never leaks into the stored digest.
- The database is written to a temp file and moved into place atomically; if the database lives inside the monitored directory, it is excluded from its own checks.
- The database directory is created `700` and the file `600` (`umask 077`). Existing directories you point `--db` at are never `chmod`-ed.
- With `sudo`, `$HOME` is `/root`, so the default database is `/root/.local/share/...`. Use `--db` or `INTEGRITY_DB` to pin an explicit location.

## Security notes and limitations

- **Live logs change legitimately.** An actively written `/var/log/syslog` will show `Modified` as soon as a new line is appended. This tool fits best for **rotated/archived logs** (`/var/log/archive`, `*.gz`) or logs that are sealed after rotation. Run `update` after a legitimate rotation.
- **Protect the baseline.** An attacker who can edit your logs *and* the hash database can defeat the check. Keep the database where the monitored account cannot write: a root-owned directory, read-only or remote media, or a copy shipped to a separate host. Pointing `INTEGRITY_DB` at such a location is a one-line change.
- This is a detection tool, not prevention. Combine it with `chattr +a`, remote log shipping (rsyslog/journald-remote) and `auditd`.
- Database paths containing a TAB or newline character are not supported.

## Testing

```bash
bash tests/run_tests.sh     # 45 assertions covering all commands and edge cases
bash tests/smoke.sh         # replays the walkthrough from the project brief
shellcheck integrity-check tests/*.sh
```

The tests use temporary directories and a temporary database; nothing outside them is touched.

## CI

| Platform | File | Triggers | Jobs |
|----------|------|----------|------|
| GitHub Actions | [`.github/workflows/ci.yml`](.github/workflows/ci.yml) | every `push` and `pull_request` | ShellCheck, tests + smoke test on Ubuntu 22.04 and 24.04 |
| GitLab CI | [`.gitlab-ci.yml`](.gitlab-ci.yml) | every branch push and merge request (no duplicate pipelines) | ShellCheck, tests + smoke test on Ubuntu 22.04/24.04 and Debian 12 |

## Publishing to GitHub and GitLab at the same time

Create an empty repository on each platform, then make a single `git push` update both:

```bash
git init -b main
git add .
git commit -m "feat: file integrity checker with tests and CI"

git remote add origin git@github.com:<user>/file-integrity-checker.git
git remote set-url --add --push origin git@github.com:<user>/file-integrity-checker.git
git remote set-url --add --push origin git@gitlab.com:<user>/file-integrity-checker.git

git push -u origin main      # pushes to both
git remote -v                # verify: one fetch URL, two push URLs
```

Pipelines start automatically on both platforms after the push. Open a branch and a pull/merge request to see the PR/MR pipelines run.

## Project layout

```text
.
├── integrity-check              # the tool
├── tests/
│   ├── run_tests.sh             # test suite
│   └── smoke.sh                 # end-to-end walkthrough from the brief
├── .github/workflows/ci.yml     # GitHub Actions
├── .gitlab-ci.yml               # GitLab CI
├── .gitignore
└── README.md
```

## What this project covers

Cryptographic hashing (SHA-256) and tamper detection, file integrity monitoring concepts, safe Bash scripting (`set -euo pipefail`, quoting, NUL-delimited file lists, atomic writes), exit-code conventions, test automation, and CI on two platforms.
