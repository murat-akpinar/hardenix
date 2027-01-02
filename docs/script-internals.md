# linuxharden.sh — Internals

Single bash file (~2100 lines, `set -euo pipefail`), version in `SCRIPT_VERSION`.
Everything below is implemented and tested (✅). Line references drift; function
names are stable.

## Execution pipeline

Every invocation runs the same spine (`main()` at the bottom of the file):

```
main()
 ├─ parse_args()                # flags → MODE + runtime flags; validation
 │                              #   --help / usage errors exit here, before the
 │                              #   banner, so they start at the top of the screen
 ├─ banner()                    # version banner (one line below 30 rows)
 ├─ check_root()
 ├─ detect_distro()             # /etc/os-release → DISTRO_ID, DISTRO_VERSION;
 │                              #   prints applied level from STATE_FILE if present
 ├─ resolve_profile()           # pick profiles/${DISTRO_ID}-${DISTRO_VERSION}.yml
 │                              #   (or --conf override); fallback name variants.
 │                              #   Reads local files only — downloads nothing
 ├─ [--install/--install-openscap/--install-lynis → run_install_deps(component); exit]
 ├─ [--last     → run_show_last();    exit]   # reads REPORT_DIR only
 ├─ [--diff     → run_diff();         exit]   # reads the `latest` backup only
 ├─ [--confirm  → run_confirm();      exit]
 ├─ [--unschedule → run_unschedule(); exit]
 ├─ check_pyyaml() + parse_conf()     # YAML → PKG_MANAGER, XML_PATH, PROFILE_ID,
 │                                    #   OVAL_URL, BACKUP_DIRS, EXCLUSION_*, HOOK_*
 ├─ XCCDF prep — skipped for unapply/uninstall/scan-cve/fix-cve/auto-updates/scan-lynis:
 │    ├─ detect_active_services()     # --apply only (scan must stay honest)
 │    ├─ check_dependencies()  ├─ validate_profile()
 │    ├─ limit_severity()             # --only-severity
 │    └─ setup_tailoring()
 └─ dispatch: run_scan_full (--scan) | run_scan (--scan-compliance)
              | run_scan_lynis | run_scan_cve | run_fix_cve | run_apply
              | run_unapply | run_uninstall | run_schedule | run_auto_updates
              | run_*_arch
```

`parse_args()` validates before anything runs: a second, different mode is a hard
error (`--scan --apply` must never silently apply), a value-taking option with no
value is a hard error (a bare `shift` past the end would otherwise kill the script
silently under `set -e`), and any usage error exits **non-zero** so a typo'd flag
fails CI instead of looking like a clean run. `--dry-run` with any mode but `--apply`
is a hard error too: ignoring it made `--unapply --dry-run --yes` a real revert.

### Help is tiered

30 flags on one screen is the same overwhelm problem as a 180-line scan, so the
help has two levels and errors have neither:

| Entry point | Function | Output |
|-------------|----------|--------|
| `--help`, no args | `usage()` | 5 modes, 5 options, 3 examples — **22 rows**, fits a 24-row console |
| `--help all` (or `full`) | `usage_full()` | every flag, grouped: modes · options · single layer · reporting/CI · tuning · levels · examples · exit codes |
| `--version` | `parse_args()` | `$SCRIPT_VERSION` alone on one line, exit 0 — before banner and root check, so deploy tooling can read it |
| unknown flag, no mode | `usage_error()` | the error, one line of modes, one line pointing at `--help` |

`usage_error()` deliberately does **not** print the help: on a console with no
scrollback a 22-line dump would scroll the error message itself off the top, which
is the one line the operator needs. `usage()` still takes an exit code (`usage 1`
for a bare invocation); `usage_full()` is always `0`.

Anything added to `usage_full()` must also land in the `Parameters` tables of
`docs/usage.md` and `docs/usage_TR.md` — those are the same list in a different medium.

### Exit codes

| Code | Meaning |
|------|---------|
| `0` | Success, `--help` included |
| `1` | Usage error, missing dependency, no usable backup, backup failure, patch failure, oscap failure or watchdog timeout, pre-flight failure, package manager busy, a prompt with no answer on stdin (no `--yes`), `--fail-on` without a complete CVE scan |
| `2` | `--min-score N` gate: compliance score below the threshold; `--fail-on` gate: a pending CVE at or above the severity |

`--apply` returns `0` on success regardless of `--deadman`.

Key dispatch subtleties:

- **Service protection runs only for `--apply`.** `--scan`/`--scan-compliance` are
  read-only, so they report the true compliance state without offering exclusions.
- **CVE and Lynis modes skip XCCDF/profile validation** — they need only oscap+feed
  or `lynis`, never the SCAP datastream/profile.
- **Optional layers of `--scan` are non-fatal.** `run_scan_lynis`/`run_scan_cve`
  are invoked in a subshell there, so a stale Lynis report or an unreachable OVAL
  feed degrades to a warning instead of aborting the posture scan — and, worse,
  skipping the `--min-score` gate that runs last. Called directly they still
  hard-fail. With `--fail-on` a missing CVE result exits 1 at the end instead.
## Modes

### `--scan-compliance` / `--dry-run` (read-only)

`run_scan()`: `oscap xccdf eval` against the datastream (`scap.xml_path`) with the
active profile, results to `$REPORT_DIR/scan_<ts>.arf`. `arf_counts()` is the one
place that counts ARF results: the score is `pass/(pass+fail+unverified)`, where
unverified is any result that is not pass, fail, `notapplicable`, `notchecked`,
`notselected` or `informational` (`error`, `unknown`, anything new). Reports: HTML via
`oscap-report`, JSON summary via `generate_json_report()` (`--format html|json|both`).
`--min-score N` exits non-zero below the threshold (CI gate). `--dry-run` is the
same evaluation but prints failing rules grouped by severity and applies nothing.
This is the old single-engine `--scan` behavior, kept under its own flag.

### `--scan` (`run_scan_full()`) — combined posture scan

Runs every read-only layer in one call, in order:

1. **Compliance** — `run_scan()` (above), with `DEFER_MIN_SCORE=true` so a low
   score doesn't short-circuit the remaining layers.
2. **Lynis** — `run_scan_lynis()` (below) if `lynis` is on `PATH`; otherwise
   `log_warn`s "Lynis not installed — skipping audit layer (enable with
   `--install-lynis`)" and moves on. That warning arrives minutes in, once
   compliance has finished, so `check_dependencies()` also reports the whole
   engine set up front — `Engines: oscap 1.3.9 · lynis 3.0.9`, or a warning
   naming `--install-lynis` when Lynis is absent. Absent Lynis stays a warning
   everywhere: it must never fail a compliance run.
3. **CVE** — `run_scan_cve()` if the package manager is `dnf`/`yum` or
   `scap.oval_url` is set; otherwise `log_warn`s "No OVAL feed configured
   (scap.oval_url) — skipping CVE layer."

It then prints **one posture box** (`print_posture_summary()`) carrying all three
headline numbers, the worst failing rules and the report path — see *Terminal-aware
output* below. In this mode the per-layer summary boxes are suppressed
(`COMBINED_SCAN=true`); the single-layer flags keep theirs.

The optional layers run through `run_layer()`: a subshell with `set -e` on, so a
layer stops at its first failed step and becomes a warning. `( layer ) || warn`
would switch `set -e` off for everything the layer calls.

Because that is a subshell, the layers cannot report back through
globals. Each writes `key=value` lines to `POSTURE_STATS` (a file under `TMP_DIR`)
via `stat_put()`, and the posture box reads that file.

`--min-score` is enforced **once, at the end**, against the compliance ARF
(`LAST_SCAN_ARF`) — deferring it is what lets the Lynis/CVE layers run even on a
failing compliance score, and it still gates the compliance score only, never the
Lynis index or CVE count. `--fail-on` gates the CVEs right after it; both print
their message before the run exits (see `--scan-cve`).

### `--last` (`run_show_last()`) — replay, never re-scan

Reads the newest `scan_*.arf` in `REPORT_DIR` plus its `.stats` sidecar and
reprints the posture box. 0.02 s against 60 s for a real `--scan`, measured on
Ubuntu 24.04.

The sidecar is why the box is complete: `POSTURE_STATS` lives in `TMP_DIR` and
dies with the process, so `run_scan_full()` copies it to `<arf>.stats` and also
records `scan_distro`, `scan_level` and `scan_epoch` there — a replayed box must
show what was scanned, not what the machine looks like now. Without a sidecar
(a scan from before this existed) the box still prints, with Lynis and CVE shown
as unavailable.

Staleness is stated above the box and again in its title (`· 3d ago`), and past
24 h the wording turns into a warning. That is deliberate: this repo already
treats silently reprinting an old Lynis index as a defect, and a cached score
mistaken for the current one is the most expensive misreading the tool could
cause. Dispatched before profile/oscap/PyYAML setup, since it needs none of it.

### `--diff` (`run_diff()`) — what the apply changed, rule by rule

Compares `pre_hardening.arf` and `post_hardening.arf` in the backup `latest` points
to. Regressions (pass → fail) come first, then fixes (fail → pass), each with
severity and title; every other transition (`error`, `notapplicable`, `absent` = the
rule is in one file only, …) is counted, and so are the unchanged rules. On a TTY the
lists are trimmed to the screen, regressions last to go; `--full` or a pipe prints all.

`latest` stays on the first apply until the box is unapplied, so a second `--apply`
is not what `--diff` shows. A missing, empty or unparsable ARF, or one without rule
results, exits 1: it must never read as "no changes". Regressions do not change the
exit code. Dispatched next to `--last`, for the same reason.

### `--schedule` / `--unschedule` (`run_schedule()` / `run_unschedule()`)

`hardenix-scan.{service,timer}` in `/etc/systemd/system`, running `--scan --yes` with
the options given to `--schedule`. The scan stays read-only; only these two modes write.

- **Root-only copies.** Script and profile are copied to
  `/var/lib/linuxharden/scheduled/` (0700) and the unit runs those. Running the checkout
  itself would give root, on every run, to whoever can write to it. An updated hardenix
  therefore needs `--schedule` again. `install(1)` replaces the file, so a scan that is
  running keeps reading the old one.
- **Checked first.** The mode goes through the same dependency and profile checks as
  `--scan`, and `systemd-analyze calendar` validates the expression, before anything is
  written. Quotes, backslashes and control characters are refused (they would end up in
  the unit file); `%` and `$` are escaped. If a later step fails,
  everything is removed, a previous schedule included.
- **Not part of the hardening.** The units are left out of backups, of the file lists
  and of the saved service states, like the dead-man units: `--unapply` neither removes
  a schedule nor brings back a removed one. `--uninstall` removes it.
- Exit codes are those of `--scan`; any non-zero one leaves the service `failed`.

### `--scan-lynis` (`run_scan_lynis()`)

Exits early ("run `--install-lynis` first") if `lynis` isn't installed. Runs
`lynis audit system --quiet --no-colors`, then reads the hardening index and
counts from the report Lynis writes to `/var/log/lynis-report.dat`
(`LYNIS_REPORT_DAT`): `print_lynis_summary()` extracts `hardening_index=` via
`awk`, and counts `warning[]=` / `suggestion[]=` lines, printing the warnings
themselves. The raw `.dat` is copied to `./reports/lynis_<ts>.dat` for retention —
same convention as the compliance/CVE report files. Skipped (with a warning, not a
hard failure) when called as a layer of `--scan`; hard-fails only when invoked
directly via `--scan-lynis`.

### `--apply` (`run_apply()`)

```
preflight_apply()                       # disk, /etc + backup dir writable, pkg lock → exit 1
                                        # (no default route → warning only)
warn + confirm()                        # ASSUME_YES-aware
→ run_hook(pre_hardening)
→ create_backup()                       # see Backup contract below
→ pre-hardening scan  → pre_hardening.arf  → baseline score
→ [--deadman N → arm_deadman(N)]        # cannot arm → abort, nothing changed
→ oscap xccdf eval --remediate ×2       # the actual hardening; oscap evaluates all
                                        #   rules before fixing any, so pass 2 catches what
                                        #   pass 1's own changes made applicable or failing
→ post-hardening scan → post_hardening.arf → verification score
→ print_improvement(before, after) + remaining failing rules
→ run_hook(post_hardening)
→ echo level > STATE_FILE               # /var/lib/linuxharden/applied_level;
                                        #   "<level> (incomplete)" from just before the first change
→ [--deadman N → arm_deadman(N) again: countdown restarts]
```

Both scans and the remediation write their ARF/stderr **into the backup dir**, so
every backup is a self-documenting before/after record.

**A dropped SSH session does not stop a change.** After the confirmation,
`--apply`, `--unapply` and `--uninstall` call `survive_hangup()`: SIGHUP and
SIGPIPE are ignored and output goes through `tee -p`, which keeps draining when
the terminal or pipe is gone. The run finishes and the run log records it. Every
other signal (and a hangup in any other mode) ends the log with 128 + signal.
`cleanup()` first TERMs and waits for whatever is still running in the
background, so Ctrl-C or TERM stops `oscap` and its fix scripts too.
That can cut a package transaction short, so `--unapply` runs
`dpkg --configure -a` before reinstalling when `dpkg --audit` reports anything.
`cleanup()` closes every pipe fd above 2 before it waits for `tee`: `set -e`
exiting inside a redirected command leaves bash's saved copy of the relay open.

### Dead-man switch (`arm_deadman()` / `run_confirm()`)

`hardenix-deadman.{service,timer}` in `/etc/systemd/system`, excluded from backups.
The revert runs root-only copies (0600) in `/var/lib/linuxharden/deadman/`: the
script, and the profile of this run (`--conf` or not) as `profiles/<id>-<version>.yml`.
The checkout may be moved or deleted after `--apply`; `cancel_deadman()` removes the copies.
Armed after the backup and **before** remediation (no timer, no apply); the countdown
restarts when the apply ends. The deadline is absolute (`OnCalendar` + `Persistent`,
because `daemon-reload` restarts `OnActiveSec`, which only covers a clock set back).
Unit files survive a reboot; a deadline missed while down reverts at boot.
`RefuseManualStop=yes` keeps `needrestart` from killing a running revert.

`--apply`, `--unapply`, `--uninstall` and `--confirm` share a `flock` on
`/var/lib/linuxharden/lock`; the timed revert waits for it, the others refuse.
`--confirm` or a successful `--unapply` removes the units. While a switch is pending,
`--apply` without `--deadman` is refused.

### `--unapply` (`run_unapply()` → `revert_hardening()`)

Restores the **exact** pre-apply state from `${BACKUP_BASE}/latest`, or from
`--from <timestamp>`. `latest` stays on the backup of the unhardened system: an
apply on an already hardened box (`STATE_FILE` present) takes a backup but does not
move it, so stacked applies still revert to the original state. The value must match
`^[0-9]{8}_[0-9]{6}$` (it becomes a path root restores over `/etc`), `latest` and
the dead-man unit are left alone, and a miss lists the backups that exist
(`--keep` may have pruned the one asked for).

Without `--from` it refuses (exit 1, nothing changed) when no apply is recorded
(`STATE_FILE` absent): the old backup would overwrite every edit made since. A
pending dead-man switch overrides that (`needs_revert()`). An incomplete revert
prints the `--from` command to retry with. `--uninstall` skips the revert instead.

Before the first change `save_current_configs()` archives the same paths as they are
now to `before_revert_<ts>.tar.gz` inside the backup used (0600, pruned with it). If
that fails it asks; `--yes`, so also the dead-man revert, goes on without the copy.

1. **Configs — exact restore.** `configs.tar.gz` is extracted to a staging dir;
   for each backed-up path, files the hardening *created* (like
   `/etc/modprobe.d/cramfs.conf`) are deleted: absent from the backup and listed in
   `files_after.txt`, so a file added after the apply (an app's
   `logrotate.d` entry, the admin's `sudoers.d` drop-in) stays. Backups without
   that list (before v1.11.6, or a first apply that died) delete every file the backup
   does not hold and say so. A repeated apply keeps the list and notes what exists
   before it changes anything (`files_pending.txt`); if it dies, files newer than that
   note are deleted too. The first apply to finish after a dead one writes the missing
   list (everything that exists then) and `packages_removed.txt`, so later files
   stay (before v1.29.11 no list was ever written). Packages the apply added stay, so their files stay too
   if they are exactly as shipped (`pkg_pristine()`: dpkg conffiles, the ucf registry,
   rpm digests). A package file the hardening wrote to is still deleted: Rocky's
   `/etc/authselect/*` belongs to `authselect-libs` and points at the hardening profile. Then originals are copied back with `cp -a`. A plain `tar x` would
   leave hardening drop-ins behind — this is the core trick. A single file that did
   not exist at backup time (`absent_paths.txt`, e.g. `/etc/cron.allow`) is deleted
   unless a package owns it; a directory that did not exist (`/etc/audit`, when the
   apply installed auditd) goes through the same file-by-file check, but keeps every
   package-owned file, even one the hardening wrote to: without `auditd.conf` the next
   apply writes one that lacks `log_file` (before v1.20.3 such a directory was skipped,
   and the audit rules stayed). Last, new `/dev/null` links (unit masks) and new
   dangling links are removed, under the same list; other new links stay, they may enable a later app.
   On apt distros `/var/lib/pam` and `/usr/share/pam-configs` go back together with
   `/etc/pam.d`: with a stale record `pam-auth-update` takes the missing lines for
   an admin's edit and leaves the next apply without faillock and pwquality (before
   v1.20.1; a backup made by an older version still has this gap). A profile owned by a
   package that stays (`pwquality`) is kept, off and marked as seen; the next apply
   turns it on again when `accounts_password_pam_retry` needs it (`enable_pwquality()`).
   **Password aging** (min/max/warn/inactive) is put back with `chage`, only for
   accounts whose values differ; hashes and expiry dates are never recorded.
   **Login shells and password locks** that the remediation changed (CIS closes the shell of system accounts
   and locks their password) come back with `usermod -s` / `-U`, from `accounts_changed.txt`, only while the
   account is still as the apply left it. An account that had an empty password stays locked. A backup made
   before v1.29.12 has no such list.
   **Members of `sugroup` and `shadow`**, which the fixes empty, are added back with `gpasswd -a`, from
   `groups_removed.txt`. A backup made before v1.29.13 has no such list.
   **Account files** (`/etc/passwd`, `shadow`, `group`, `gshadow` and their `-` copies): only mode and owner
   are put back, from `account_perms.txt`. Matters on openSUSE, where `/etc/shadow` starts as `640 root:shadow`.
   **Log, init and boot file permissions** (`/var/log`, `/boot`, `journalctl`, home directories and their dot
   files) come from `perms.jsonl`: only modes made stricter since the backup are
   given back, owner and group must still match, and no symlink is followed. So do the `/etc` paths the
   hardening only tightens (`crypttab`, `ipsec.*`, `iptables`, `nftables`, `shells`, apt sources): as
   `config_dirs` entries, an edit made after the apply would be lost.
   Config an install script wrote for a package the apply added (postfix `main.cf`, `/etc/aide`, `/etc/ufw`,
   `/etc/default/exim4`) stays too (`pkg_generated()`): `dpkg` does not list it, but it belongs to the package.
2. **SELinux contexts.** On enforcing systems (RHEL family) a tar/cp restore
   mislabels files, which can freeze boot; `restorecon -RF` is run over every
   restored path. If it fails, the revert ends as INCOMPLETE and says not to reboot.
   The policy store is never backed up: a profile that lists `/etc/selinux` gets
   `/etc/selinux/config` only. Restored from an archive by the dead-man service, the
   store had labels `restorecon` could not read, and Fedora froze at boot (before v1.28.3).
3. **Packages.** `only_in backup_pkgs current_pkgs` (locale-independent `comm`) → reinstall what hardening
   removed, limited to `packages_removed.txt` (written when the apply finishes),
   so what something else removed later (old kernels) stays removed. Without
   that list every missing package is reinstalled. Packages hardening *added* (and OpenSCAP itself) are kept — unapply
   reverts settings, it does not uninstall applications (`--uninstall` does).
   Their config files are in no backup, so on apt and dnf `restore_added_conffiles()` puts the
   shipped version back where the hardening changed the file or step 1 deleted it
   (`auditd.conf`, `pwquality.conf`, Rocky's `aide.conf`). It downloads the package and
   extracts only that file: a reinstall would run its scripts. An `.rpm` must carry a
   valid signature, because `dnf` does not check one it only downloads. A failed download is reported and
   makes the revert incomplete. A conffile that was already missing before the apply
   stays missing (its package is in `packages.txt`).
   An edited config file of a *removed* package outside `backup.config_dirs` comes back too: rpm keeps
   it as `<file>.rpmsave`, and `restore_rpmsave()` moves that over the shipped file (dnf, zypper).
   apt needs nothing: a removed package keeps its conffiles.
4. **Boot and group.** apt: `update-grub`, zypper: `grub2-mkconfig`, when the restore changed `/etc/default/grub`
   (retried by the next `--unapply` if it fails). dnf: the arguments in
   `kernel_args.txt` are removed with `grubby`, replaced values come back, and an
   argument no longer present is left alone. The `/etc/kernel/cmdline` that `grubby`
   creates stays, with the original arguments: without it, a kernel installed before the
   next reboot would copy the hardened ones from `/proc/cmdline`. `sugroup` is removed if the apply
   created it (`sugroup_created`) and it has no members. SELinux file context rules in
   `fcontext_added.txt` (SSG adds them with `semanage fcontext`) are deleted with it, and a
   changed one gets its old type back; a rule changed again since is left alone.
5. **Services.** Re-enable what was enabled before and is not now (unmask first —
   hardening may have masked it). Disable only what the *remediation* enabled
   (`services_enabled_after.txt` − `services_enabled.txt`) and is still enabled, so
   a service installed after the apply is never touched; backups without the
   after-list skip this half. Then start what ran at backup time
   (`services_active.txt`), is enabled and is not running now: the restored configs already
   show a stopped service as enabled (`apport`). The state before the first change is also on disk
   (`pending_services.txt` and its siblings for kernel arguments, fcontext rules,
   `sugroup`, its and `shadow`'s members, account shells and locks). An apply that finishes the remediation turns it into the lists above
   and removes it; if the apply died, `--unapply` or the next apply does, so
   whatever was added since it started counts as the apply's work, a service
   you enabled yourself after the crash included. Lists come from `enabled_services()`
   (`list-unit-files --state=enabled`); before v1.10.1 they came from
   `list-units --state=enabled`, which is always empty — older backups restore
   no service state.
6. **Reload.** Kernel settings first: a key that `sysctl.conf` or `sysctl.d` set during the
   apply and changed at runtime (`sysctl_changed.txt`, from the `sysctl -a` snapshot
   `sysctl_before.txt`) gets its old value back if it still holds the hardened one; a
   write the kernel refuses is a warning, a reboot clears it. Then `sysctl --system`, `systemctl daemon-reload`, restart
   sshd/ssh/auditd/postfix; run the `on_rollback` hook recorded in the backup's
   `manifest.conf`; set `STATE_FILE` back to its value at backup time (normally: none).

A failed config, password-aging, package or service enable-state step does not stop the
later ones, but the run ends with "Revert INCOMPLETE" and exit 1. If configs did not come back,
`STATE_FILE` is kept, so a later apply cannot take that state as the original.
A service that will not stop or start is only a warning (auditd refuses a manual stop), as
is one no longer installed.

Without `--conf`, `--unapply` and `--uninstall` read the `profile.yml` saved with the backup,
so the `config_dirs` and service exclusions match what was archived. On apt and zypper
`grub_pending` is written before the first file is restored and removed once `grub.cfg` is
right, so a killed revert regenerates it on the next run.

A reboot is recommended afterwards for kernel-level settings.

### `--scan-cve` (`run_scan_cve()`)

Two engines, chosen by package manager:

| Family | Engine | Why |
|--------|--------|-----|
| `dnf`/`yum` (RHEL, Rocky, Alma, Amazon) | `dnf updateinfo list cves --security`; dnf5 is refused | Red Hat's OVAL feed over-reports on rebuilds; native errata are authoritative |
| Debian | `eval_debian_oval()`: the OVAL feed against `dpkg` source versions | The feed names source packages; oscap looks for a binary of that name and reports 0 |
| `apt-get` (Ubuntu) | `oscap oval eval` against `scap.oval_url` | Vendor OVAL (e.g. Canonical USN) is the authoritative source |
| `zypper` (openSUSE) | `eval_suse_oval()` against `scap.oval_url` | oscap needs over 2 GB for the feed, and the feed rejects the Leap 16 signing keys |

**Downloads** that run as root afterwards go over HTTPS on every redirect hop.
`https_get()` (python3) enforces it for the SSG zip, which must also match the
release's `.sha512` (catches corruption, not a replaced release).

The OVAL path (`scan_cve_oval()`): feed is downloaded with curl (`https_get()` without it), decompressed
by **python3** (`bz2`/`gzip` modules — no external binaries), cached under
`./reports/oval-feed/` and reused if younger than 24 h — `--refresh-feed` skips
the cache. Downloads are HTTPS-only (redirects included) and the decompressed feed
is renamed into place, so a broken download is never cached. Ubuntu defines one
`class="patch"` per USN; Debian and SUSE define one `class="vulnerability"` per
CVE (Debian carries the CVE only as a `<reference source="CVE">`, SUSE's
Important/Moderate are folded into High/Medium) — the summary reads both.

`eval_suse_oval()` reads the feed twice with `iterparse` (16 MB of memory) and compares
versions with `rpm.vercmp`. The feed only counts packages signed with the Leap 15 key,
which made every Leap 16 verdict "false", so any signature is accepted. The verdicts
matched oscap's on all 36 061 definitions of the 16.0 and 16.1 feeds (2026-12-31, with
outdated packages installed). An unknown test type or the feed of another release is an
error. On dnf,
a failed `updateinfo` query is an error, not an empty "0 CVEs" report.

Amazon Linux locks its repositories to the installed release, so a box that is behind
sees no newer advisory. `DNF_SEC_OPTS` (`--releasever=latest`, set in `detect_distro()`)
goes to every security query and to the `--fix-cve` upgrade there.

dnf4's `list cves` prints an advisory's references, not its name: RLSA and RHSA on
Rocky, only CVEs on Amazon Linux. The advisory count therefore comes from a second
query, `updateinfo list --security`; if either query fails, the scan fails.

Results are summarized
**CVE-centric** (severity-grouped; the advisory/USN shown as the fix reference),
full detail in `cve_<ts>.html` (Debian, openSUSE: only the `.xml` verdicts). `class="patch"` advisories (USN/DSA) are listed
first, one row each (worst severity, CVE count), capped at 10 rows on a terminal:
a kernel USN alone can fill the whole CVE budget. On apt, `third_party_packages()`
then names installed packages that no `Origin: Ubuntu|Debian` list in
`/var/lib/apt/lists/` ships — read from apt's own files, no network — because the
vendor feed cannot cover them. On dnf, `third_party_packages_rpm()` names packages
whose RPM vendor is neither the distro's (the owner of `/etc/os-release`) nor
`Fedora Project`: EPEL publishes security errata, so it is covered while its repo is
enabled (packages left from a disabled EPEL are not flagged). Each CVE row carries the affected package: Ubuntu's
`<criterion comment="glib2.0 source package in noble …">` (`kernel` /
`livepatch` for those USN/LSN kinds), Debian's `<product>`. On openSUSE it is the installed
package that matched, which `eval_suse_oval()` writes to the `packages` attribute of each verdict;
when several match, the row shows the shortest name and `(+N)`. dnf rows do the same with the packages
to update; `?` means that dnf named none.

`report_auto_updates()` closes every `--scan-cve`: apt checks that
`unattended-upgrades` is installed, `APT::Periodic::Unattended-Upgrade` is not
`0` (`apt-config dump`), and dates the last run from
`/var/lib/apt/periodic/unattended-upgrades-stamp`. That stamp is written after a failed
install too, and `apt-daily-upgrade.service` never ends "failed"; `apt.systemd.daily`
then writes `upgrade-stamp` on success only, so a missing or older `upgrade-stamp`
means a failed run, or one started by hand (which never writes it). A run that stops
earlier (dpkg lock, broken packages, failed download) writes neither stamp and shows up
as old after 7 days. A stopped `apt-daily-upgrade.timer` is warned about too. Then it checks the package lists'
age (`update-success-stamp`, touched by every successful `apt-get update`): a run
on stale lists finds nothing to install and still reports success; dnf looks for an enabled
`dnf-automatic-install.timer` or `dnf-automatic.timer` (the latter counts only
with `apply_updates` set to `yes`, `true`, `on` or `1`) and dates it from `LastTriggerUSec`.
That is a start, not a success, so a failed service (until the next reboot) and a
stopped timer are warned about separately. Off, never run, failed,
stopped, or last run > 7 days ago → `log_warn`. On dnf and zypper `hardenix-updates.timer`
(`--auto-updates`) is looked at first; zypper has no other mechanism.

**`--fail-on <critical|high|medium|low>`** (`enforce_fail_on()`): exit 2 when a
pending CVE is at least that severe. A severity, not a CVSS number: dnf gives only
a word. `--scan` and `--scan-cve` only; any other mode exits 1.

- With the flag set, the summary parsers append
  `cve_gate=<critical> <high> <medium> <low> <unrated>` to `POSTURE_STATS`, from the
  ratings they already hold. On OVAL that is the rating the listing shows
  (`cvss_severity`, then `priority`, then the advisory's; a CVSS of `none` falls
  back to `priority`), plus the advisory's own
  rating when it names no CVE. dnf's CVE list omits advisories without a CVE.
- Unrated CVEs (dnf `Unknown`, Ubuntu `Untriaged`, everything in Debian's feed)
  produce a warning with their number and never a hit. `Negligible` is rated, below `low`.
  When no pending CVE is rated critical to low but some are unrated, there is no verdict: exit 1.
- No `cve_gate` line = no verdict = exit 1, which outranks exit 2. It is withheld when
  the scan failed, or when oscap returned `error`, `unknown` or `not evaluated` for an
  advisory, or evaluated nothing.
- dnf then runs with `LC_ALL=C` (it translates the severity words) and
  `*.skip_if_unavailable=False` (a skipped repo hides its advisories). Every dnf scan runs that way: Amazon Linux ships
  `skip_if_unavailable=True`, and before v1.27.0 an unreachable repo read as 0 CVEs there.

### `--fix-cve` (`run_fix_cve()`)

`security_updates()` lists pending *security-only* updates per package manager
(`apt-get -s dist-upgrade` grep — `dist-upgrade`, because a kernel fix installs a
new ABI package that `upgrade` keeps back, and `-t <codename>-security`, because
once `-updates` carries a newer build than the security fix the candidate's
`Inst` line no longer names a security pocket; `dnf updateinfo list security`;
`zypper list-patches --category security`). A failed metadata refresh (apt: `Error-Mode=any`, since
`apt-get update` otherwise exits 0) warns and still installs what is listed;
with an empty list, or a failed query, it exits 1 instead of reporting "up to
date". On dnf the refresh runs with `*.skip_if_unavailable=False`, so a skipped repo
counts as a failed refresh. Installs only those, then recommends re-running `--scan-cve` to
verify. The scan→fix→rescan loop is the intended usage. Before the
confirmation it prints `uname -r` and the incoming kernel (`linux-image-<ver>` on
apt, `kernel-<ver>` on dnf; zypper patch names carry no version, so only the
running kernel). Ubuntu's kernel USNs test the *running* kernel ("Is kernel
'linux' running?"), so kernel CVEs stay listed until the reboot. zypper's informational
exit codes are not failures: `103` (zypper patched itself) triggers a second
`zypper patch`, `102` is success with a reboot pending.

### `--auto-updates on|off` (`run_auto_updates()`)

- **apt**: installs `unattended-upgrades` when missing, writes
  `/etc/apt/apt.conf.d/hardenix-updates` (letters sort after the distro's numbers, so it
  wins) and starts the two `apt-daily*` timers. The allowed origins are not touched.
- **dnf, zypper**: `hardenix-updates.{service,timer}` in `/etc/systemd/system`. Not
  `dnf-automatic`: its default installs every update, on Amazon Linux it would search the
  locked release and find nothing, and zypper has no counterpart. The upgrade skips an
  unreachable repo, then a strict refresh makes the run end as failed.
- If a step fails, what was written is removed and the run exits 1.
- Not part of the hardening: files named `hardenix-*` (`OWN_FILES`) are left out of backups,
  file lists and service states, so `--unapply` neither removes nor brings them back.
  `--uninstall` leaves them too, and says so: ending patching in silence would be worse.

### `--install` / `--install-openscap` / `--install-lynis` / `--uninstall`

All three install flags dispatch to `run_install_deps(component)` with
`component` = `all` | `openscap` | `lynis`. `--install` (`all`): detects the
package manager, enables Ubuntu `universe` if needed, installs `openscap` + the
distro's SSG package (where repos ship no/old content, e.g. Ubuntu 24.04,
`install_ssg_from_github()` fetches the SCAP datastream from the ComplianceAsCode
releases), then installs Lynis. Rocky 8/9/10 and AlmaLinux 8/10 content is only in
the distro package, so there it stops before the download and names the `dnf`
command that restores the file. `--install-openscap` runs only the OpenSCAP/SSG
half; `--install-lynis` runs only the Lynis half.

Lynis installation itself is `install_lynis_pkg(strict)`: `strict=true` (only via
`--install-lynis`) makes a failed install a hard error (`exit 1`); `strict=false`
(the Lynis leg of plain `--install`) logs a warning and **continues** — Lynis is a
second-opinion layer and its absence must not break the core OpenSCAP setup. On
RHEL family (`dnf`/`yum`) a failed install prints an EPEL hint (`dnf install -y
epel-release`), since Lynis isn't in the base repos there; `--with-epel` enables
EPEL first (`dnf`/`yum` only, third-party repo, so never by default).

`--uninstall` reverts hardening **first** (same path as `--unapply`), then removes
the OpenSCAP/SSG packages **and** Lynis (if installed).

## Backup contract

Written by `create_backup()` before any mutation; consumed by `revert_hardening()`:

```
/var/lib/linuxharden/<YYYYmmdd_HHMMSS>/
├── configs.tar.gz          # profile's backup.config_dirs (minus exclusions.paths)
├── absent_paths.txt        # config_dirs entries that did not exist
├── password_aging.txt      # name:min:max:warn:inactive (0600, no hashes)
├── accounts_changed.txt    # name:shell|lock:old:new, what the apply changed; no hashes
├── groups_removed.txt      # group:user, members of sugroup and shadow the apply removed
├── account_perms.txt       # mode and owner of /etc/passwd, shadow, group, gshadow; never their content
├── perms.jsonl             # modes under /var/log and /boot, of journalctl, home dot files and some /etc paths (0600)
├── packages_removed.txt    # what the remediation removed
├── kernel_args.txt         # dnf: added<TAB>replaced kernel arguments, only if any
├── fcontext_added.txt      # SELinux: added<TAB>replaced local file context rules, only if any
├── sugroup_created         # marker, only if the apply created the group
├── services_enabled.txt    # enabled units (minus exclusions.services)
├── services_enabled_after.txt  # same, right after remediation
├── services_active.txt     # running units at backup time
├── pending_*               # only while an apply is unfinished: state before it
├── files_before.txt        # files and links under config_dirs
├── files_after.txt         # same, right after remediation and the post hook
├── files_pending.txt       # only while a repeated apply is unfinished: files before it
├── packages.txt            # installed-package snapshot
├── before_revert_<ts>.tar.gz  # configs as --unapply found them (only after a revert)
├── manifest.conf           # distro, profile IDs, env, xml_path, rollback hook, prior level
├── profile.yml             # the profile used, frozen at apply time; read by unapply
├── sysctl_before.txt       # `sysctl -a` at backup time
├── sysctl_changed.txt      # runtime values the apply changed: key, old, new
├── pre_hardening.arf       # scan before  ┐ self-documenting
├── remediation{1,2}.arf    # the two passes│ before/after
└── post_hardening.arf      # scan after   ┘ record
/var/lib/linuxharden/latest → newest backup of the unhardened system (used by unapply/uninstall)
/var/lib/linuxharden/applied_level   # STATE_FILE — shown in the banner
```

Each backup directory is 0700: `configs.tar.gz` holds the SSH host private keys and
`sudoers`. `lock_down_backups()` tightens the ones made before v1.11.5, in every mode.

**The archive is verified before the first mutation.** `revert_hardening()` deletes
files that exist now but are absent from `configs.tar.gz`, so a silently partial
archive would turn `--unapply` into a config shredder. `create_backup()` therefore
treats `tar` exit ≥ 2 as fatal, re-reads the archive with `tar tzf`, and asserts
that every path it meant to archive is actually present. Any of those failing
returns non-zero and `run_apply()` aborts while the system is still untouched.

The same applies to the queries: a failed or empty `systemctl list-unit-files` or package
list aborts the apply. `run_apply()` calls `create_backup()` inside `if !`, where bash
ignores `set -e`, so each step in it returns on its own failure.
Every function called from `if`, `||` or `&&` follows that rule, and a query whose output
is read through `< <(…)` is captured first when an empty answer would read as "nothing to do".

`prune_backups()` keeps the newest `--keep N` (default 5) and never touches the
directory `latest` resolves to, whatever its age — that is the one `--unapply`
would use.

`prune_reports()` does the same for `REPORT_DIR`, per report kind, after a run
wrote its report: newest `--keep N` runs (default 30), matched by the exact
`<kind>_<date>_<time>.<ext>` names. `--scan*` stays read-only towards the system;
it only removes hardenix's own old reports.

### `history.jsonl` (`append_history()`) — one line per scan run

`--scan`, `--scan-compliance`, `--scan-cve` and `--scan-lynis` append `timestamp` (UTC),
`version`, `mode`, `level`, `score`, `cve_count` and `lynis_index` to
`REPORT_DIR/history.jsonl`. Dry runs, and applies do not.
`prune_reports()` never matches the name.

- The numbers come from `POSTURE_STATS`, created empty for every run, so an earlier
  run cannot leak in. A number no layer recorded is `null`, never 0; so is the score
  when no rule passed or failed. `level` is `1`, `2` or `"stig"`, and
  `null` for the CVE and Lynis scans.
- It runs from the EXIT trap (`cleanup()`): a failed or interrupted scan and a
  `--min-score` exit 2 are recorded too. A run that stops before the scan starts
  (no root, bad profile, missing oscap) is not.
- A failed append is a warning on stderr; the exit code stays that of the scan.

**Rule for contributors:** any new mutation must be captured here *and* reverted
in `revert_hardening()` — extend both sides, additively. The profile's
`backup.config_dirs` is the other half: a path the remediation writes but the
profile does not list simply stays applied after `--unapply`. That was measured
on a VM (58 files, 40 rules stuck) before the profiles were extended.

## Profiles (`profiles/*.yml`)

Selected by trying, in order, `${DISTRO_ID}-${DISTRO_VERSION}.yml`,
`${DISTRO_ID}-${DISTRO_VERSION_MAJOR}.yml` — or
forced via `--conf`. Parsed by `parse_conf()` (python3 +
PyYAML) into globals:

| Section | Drives |
|---------|--------|
| `meta` | distro identity |
| `packages` | package manager, oscap + SSG package names |
| `scap.xml_path` | SCAP datastream location |
| `scap.oval_url` | CVE feed for `--scan-cve` (OVAL engines only) |
| `scap.profiles.production` / `.development` / `.stig` | XCCDF profile ID for `--level 2` / `--level 1` / `--level stig`. A missing `development` falls back to `production`; a missing `stig` is an error |
| `backup.config_dirs` | what `create_backup()` archives |
| `exclusions.rules/services/paths` | tailoring + backup filters |
| `hooks.pre_hardening/post_hardening/on_rollback` | user extension points |

## Tailoring & service protection

`setup_tailoring()` turns `exclusions.rules` into a standards-compliant **XCCDF
tailoring file** (generated by embedded python3): a custom profile
`xccdf_linuxharden.custom_profile_tailored` that `extends` the base profile with
`<select selected="false"/>` per excluded rule. Rule IDs are validated against the
datastream first — typos produce a warning instead of being silently ignored.
Duplicates are removed, because oscap rejects a file that names a rule twice. If the
file cannot be written the run stops: the untailored profile would apply the excluded
rules, including the ones excluded to prevent a lockout.

The two remediation passes use a second file, written by the same `write_tailoring()`, which
also deselects `NO_FIX_RULES` (`rpm_verify_*`). Their fix runs `dnf reinstall` or
`rpm --restore`, and in the second pass that reverted the sysctl and banner fixes of the first
one. The before and after scans keep the rules, so they still show as failed.

`limit_severity()` (`--only-severity high`, apply and dry-run only) adds every selected
rule of another severity to `EXCLUSION_RULES`. It runs before `protect_sudo()`, so the
lockout checks skip rules that will not run. A severity it does not know counts as "not
high" and is printed with its raw text. A profile without a `high` rule is an error. The
label in `STATE_FILE` gets `, high severity only`.

`detect_active_services()` (apply-only) checks a table of units (NFS, autofs,
Samba, Apache, nginx, BIND, dnsmasq, DHCP, Dovecot, vsftpd, TFTP, Squid, OpenLDAP, SNMP,
CUPS, rsync; socket units count); for each active one it offers (TTY) or auto-applies (non-TTY /
`--yes`) exclusion of the exact `package_*_removed` / `service_*_disabled` rules,
so hardening never kills a serving workload. Rule IDs absent from the datastream
are dropped. A new service is one `label|units|rules` line in that table. An
enabled ufw (`ufw status`) is protected the same way: ufw is not removed and
`nftables.service`, which would flush its rules, is not enabled. The nftables
loopback rule is excluded too: without an `inet filter` table it cannot pass, and
each apply would only dump the live ruleset to `/etc/inet-filter.rules`.

`protect_sudo()` runs after profile validation, before the tailoring is written. If
the profile selects `sudo_remove_nopasswd` or `sudo_require_authentication`, it asks
`sudo -l -U` which accounts keep a full entry without `NOPASSWD`, have a password for it
and can get in (`can_login()`: a key in the files `sshd` reads, or their own password where `sshd -T` says
`passwordauthentication yes` or there is no `sshd`). None, and root has no password either: the rule is excluded. Otherwise it warns.
On openSUSE every account has `(ALL) ALL`, but with `targetpw` sudo asks for root's
password, so there it is root's password that counts.

`seed_packaged_defaults()` (zypper) runs before the first fix. openSUSE keeps its
defaults in `/usr/etc`, and a file in `/etc` replaces the packaged one completely. A
fix that writes one line to a missing `/etc/login.defs` or `/etc/chrony.conf` would
drop all other defaults, time servers included. So the packaged file is copied first;
`--unapply` removes the copy.

`ensure_audit_rules()` (dnf) runs there too. Since audit 4 (EL10) `augenrules` is in the
package `audit-rules`, which `audit` only recommends, and the AlmaLinux 10 cloud image
lacks it. No SSG rule installs it, so every audit rule would fail to apply.

`protect_ssh_keys()` follows `protect_sudo()`, on systems with `update-crypto-policies`. If the profile
selects a rule that sets a non-DEFAULT policy (STIG: FIPS, which refuses ed25519 and `sk-`
keys), it reads each account's key files (`user_keys()`: `AuthorizedKeysFile` from
`sshd -T -C user=…`, `.ssh/authorized_keys` without it). Three rules set it: `configure_crypto_policy`,
`crypto_policy_not_overridden` (EL9, EL10) and `fips_custom_stig_sub_policy` (EL9, hardcoded
`FIPS:STIG`). No account has both an RSA or ECDSA key and full sudo that survives the sudo rules still
selected (`full_sudo()`, also used by `warn_ssh_lockout()`): all of them are excluded. Otherwise it warns if any account has an ed25519 or `sk-` key.

`warn_unseen_logins()` prints next to `warn_ssh_lockout()`, before the prompt and in `--dry-run`,
what no guard checks: accounts from a running `sssd`, `nslcd`, `winbind` or `ypbind`, keys from
`AuthorizedKeysCommand`, certificates from `TrustedUserCAKeys`, or an `sshd -T` that fails. It looks
at running services, not `nsswitch.conf`: Rocky lists `sss` there without using it.

`protect_su()` follows. `use_pam_wheel_group_for_su` (CIS, group `var_pam_wheel_group_for_su`) and
`use_pam_wheel_for_su` (EL STIG, `wheel`) leave `su` to one group, and `ensure_pam_wheel_group_empty`
empties the CIS one. If root has a password, and some account can log in but none keeps full sudo or
stays in the group, the su rule is excluded: `su` with root's password is then the only way to root.

`protect_password_age()` comes next. The CIS, STIG and ANSSI rules for existing accounts
(`accounts_password_set_max_life_existing`, `..._max_life_root`, `accounts_set_post_pw_existing`) run `chage`
on `/etc/shadow`. If root or an account with sudo has a password that is older than the new limit, or
reaches it within 7 days, all of them are excluded; without that it would have to be changed at the next
login, which a remote command cannot do, and later the account locks. Accounts without sudo are only named.

`warn_firewalld()` covers the opposite case on dnf/zypper systems: firewalld is
off and `service_firewalld_enabled` is not excluded, so the apply may turn it on.
Before the prompt (and in `--dry-run`) it lists the listening ports the default
zone would block. It only warns; no port is opened and no rule is excluded.

## Terminal-aware output

The tool is often read on the machine's own console, where there is no scrollback:
a `--scan` that prints 180 lines is eight screens the operator cannot page back
through. So listings are sized to the terminal.

`detect_term_rows()` sets `TERM_ROWS` **once, from `main()`**. It must not be
called from inside `$( )`: command substitution replaces stdout with a pipe, so
`-t 1` is false there and every listing looks unbounded — the first version of
this feature was silently inert for exactly that reason, and only a real pty
caught it.

| Context | `TERM_ROWS` | Behaviour |
|---------|-------------|-----------|
| Terminal | rows from `tput lines`, else `stty size`, else 24 | listings trimmed, banner collapses below 30 rows |
| Pipe / redirect / CI | `0` | nothing trimmed — logs and reports stay complete |
| `--full` | `term_height()` returns `0` | nothing trimmed on a terminal either |

The posture box costs 15 rows of chrome (blank line, two borders, **four** layer
rows — Compliance, Failing, Lynis, CVE — two separators, the `… +N more` line and
the report path), so `run_scan_full()` hands `print_posture_summary()` a listing
budget of `TERM_ROWS - 15`. Change the number of fixed rows and that constant
moves with it, or the box stops fitting the screen it exists for.

The **Failing** row breaks the fail count down by severity. It is computed from
the same `failed` list the listing below uses, which is why the ARF is parsed
before anything prints. Its tail is truncated to `W - 23` columns so a four-digit
count in every band cannot push the right border out of alignment.

The box width `W` follows the terminal: `70` off a TTY, else
`min(max(TERM_COLS - 10, 40), 110)`. 70 is the floor because 62 was measurably
too narrow — a Rocky 9.8 baseline (193 failures, three-digit counts) clipped both
the title and the severity tail. At 70 the whole box is `W + 8 = 78` columns and
still lands inside an 80-column console; the 110 cap stops a very wide terminal
from stretching the box past the point where the eye can track a row. Everything
that draws — `row()`, `sep()`, the title, the rule-name clip, the report path —
is already expressed in terms of `W`, so the width is the only knob.

### The failing-rule listing has two layouts

**Severity columns** — one column per severity present, side by side, each headed
`HIGH (4)` / `MEDIUM (94)` / … This is the layout on a wide terminal, and it is
what makes the height independent of how lopsided the severity mix is (medium is
routinely 75% of every failure).

**Single column** — the flat, severity-ordered list, used when the columns would
stop carrying information.

The switch is `cell >= MIN_CELL` where `cell = (W - 3*(n-1)) // n` for `n`
severities present and `MIN_CELL = 20`. That threshold comes from measurement:
rule names run 28 median / 41 p90 / 48 max characters, and below ~20 columns a
cell shows a prefix that several rules share — `sshd_disable_…` alone matches
five. So the columns appear where they help and get out of the way where they
would lie:

| Terminal | `W` | cell (4 severities) | Layout |
|----------|-----|---------------------|--------|
| 80 | 70 | 15 | single column |
| 120 | 110 | 25 | 4 columns |
| 160 | 150 | 35 | 4 columns, ~87% of names untruncated |
| 200 | 190 | 45 | 4 columns, ~98% untruncated |
| pipe / CI | 70 | 15 | single column, **every** rule listed |

Each column is capped at the same row budget and gets its own `… +N more`, so
the box height stays bounded no matter how many rules fail. Off a TTY the width
is the 70-column floor, which lands below `MIN_CELL` — that is deliberate: logs
and CI output keep the flat list with nothing dropped.

`print_failing_rules()` and the two CVE summaries take a row budget; `0` means
unlimited and keeps the original grouped-by-severity layout. With a budget they
switch to a flat, severity-ordered list ending in `… +N more`, because the
per-severity banners cost three rows each that a short console cannot spare.

## Conventions that keep it safe

- Text from outside (feeds, package names, tool output, datastream titles) passes `strip_ctl()`, or the same filter in the Python listings, before it is printed. `_logf()` strips control characters from every log line.

- **Every printed command must run when pasted.** Recovery hints use `$SELF_CMD`
  (`bash <abs path>/linuxharden.sh`), never `basename "$0"` — that yields a bare
  `linuxharden.sh` whatever the invocation, and the tool is not on `$PATH`, so
  every hint used to print a command that failed with *command not found*. The
  same rule killed a hardcoded `apt-get install --reinstall` on dnf/zypper
  systems, a `--install-lynis` hint that cannot succeed on RHEL without EPEL, and
  a manual SSG install snippet containing a literal `X.X.XX`. Package-manager
  commands in messages come from `$PKG_MANAGER` or sit inside a branch that has
  already tested it.
- All prompts go through `confirm()`, which honors `--yes` (`ASSUME_YES`) and
  non-TTY execution — the script is CI-safe by construction.
- All output goes through `log_info/warn/error/section`; long operations get a
  `_spin` spinner around a background PID.
- **Run log.** `open_run_log()` (right after `check_root`) creates
  `/var/lib/linuxharden/logs/run-<ts>-<pid>.log` (0700 dir, 0600 file, newest 100 kept;
  not `/var/log`, which is group-writable on Ubuntu and made every path check racy);
  the `log_*` functions append each status line to it via `_logf()`, colour
  stripped and timestamped, and the EXIT trap writes the exit code. Only status
  lines: stdout is deliberately never `tee`'d, since a pipe there flips every
  `-t 1` check (`_spin`, terminal sizing). Interactive
  `confirm()` answers are logged too. Failing to open the log
  never fails the run.
- `trap cleanup EXIT` removes `TMP_DIR`, created on demand by `ensure_tmpdir()`
  via `mktemp -d`. The scratch path must stay unpredictable — the script runs as
  root, and a symlink pre-planted at a guessable `/tmp` name would redirect root's
  writes. `install_ssg_from_github()` follows the same rule for its download dir.
- **`oscap` exit codes**: `oscap_check()` accepts only `0` (all pass) and `2`
  (some rules fail). Anything else stops the run with exit 1 and the tail of
  oscap's stderr, even if a results file was written.
- **A held package manager is caught up front** (`pkg_lock_holder()`: apt by the
  process holding `/var/lib/dpkg/lock*`, dnf/yum by process name — dnf keeps no
  lock file open between transactions — zypper by `/run/zypp.pid`). Fatal for `--apply`, `--fix-cve`, `--install*`; **warning only** for
  `--unapply`/`--uninstall`, because the dead-man revert runs unattended and its
  config restore needs no package manager.
- **Every `oscap` eval runs under a watchdog** (`oscap_wd()`: coreutils
  `timeout -k 30`, `--timeout <min>`, default 60, `0` = no limit). OpenSCAP 1.3.9 was
  seen deadlocked in its probe layer with SIGTERM swallowed — without the
  watchdog `--scan` hung forever under cron. `oscap_check()` turns 124/137 into
  exit 1 with a phase-specific message; inside `--apply` it says what state the
  box is in (unchanged / partially hardened / fully applied, backup path), and a
  requested `--deadman` is still armed once remediation has started.
- Verification gates for changes: `bash -n`, shellcheck, and the smoke cycle in
  `todo.md` (scan → dry-run → apply L1 → scan → unapply → scan on a
  snapshot-restorable VM; Ubuntu 24.04 L2 baseline ≈ 65 %).
