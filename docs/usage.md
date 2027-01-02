# hardenix — Usage reference

Every flag, file and behaviour in detail. The short version is the
[README](../README.md); Turkish: [usage_TR.md](usage_TR.md).

- [What each layer does](#what-each-layer-does)
- [Installation](#installation)
- [Hardening Levels](#hardening-levels)
- [Usage](#usage)
- [Parameters](#parameters)
- [Profile YAML Format](#profile-yaml-format)
- [Backup & rollback](#backup--rollback)
- [Reports](#reports)
- [CVE / Vulnerability Scanning](#cve--vulnerability-scanning)
- [Test Results](#test-results)

---

## What each layer does

### Hardening — `--apply` / `--unapply`

- Backs up **before** the first change, then re-scans and reports the
  before/after score
- `--unapply` restores the **exact** pre-apply state: configs byte-for-byte,
  service enable/disable state, and the packages hardening removed. Packages it
  *added* — and OpenSCAP itself — are kept: this reverts settings, it does not
  uninstall applications
- `--dry-run` lists the failing rules by severity and changes nothing
- The package verification rules (`rpm_verify_*`) are scanned but never fixed: their fix
  reinstalls packages or resets their permissions, which undoes other hardening and hides
  tampering. If one fails, `rpm -Va` shows which files differ
- `--level 1` = basic, `--level 2` = strict (default)

### Vulnerability management — `--scan-cve` / `--fix-cve`

- Checks installed packages against the vendor OVAL feed (e.g. Canonical USN);
  RHEL rebuilds use native `dnf updateinfo` instead, which does not over-report
- Severity-grouped summary + HTML report; `--fix-cve` installs **only** the
  security updates, then verifies

### Audit — `--scan-lynis`

- [Lynis](https://github.com/CISOfy/lynis) hardening index (0-100), warnings and
  suggestions — an OpenSCAP-independent second opinion

### Safety

> **Check before a remote apply (open issues in v1.28.10):**
> - The admin checks do not see LDAP/SSSD accounts or a non-default `AuthorizedKeysFile`.
>
> Use `--deadman` and keep console access.

- **Password age** — CIS, STIG and ANSSI put an expiry on existing accounts. If root or an admin has a password
  older than that (or within 7 days of it), those rules are left out and the accounts are named; they would
  otherwise be shut out, key or not. Change the password and re-run to apply them. Other accounts with an old
  password are only named: they do expire.
- **Dead-man switch** (`--deadman <min>` / `--confirm`) — auto-reverts unless you
  confirm you still have access. This is what makes hardening over SSH survivable.
- **Pre-flight checks** — before `--apply` touches anything it checks disk space for
  the backup, that `/etc` is writable and that no other process holds the package
  manager (e.g. `unattended-upgrades`); any failure stops it with the system unchanged.
- **SSH lockout warning** — the baseline sets `PermitRootLogin no`, so hardening a
  box you reach as root over SSH closes the door you come in through. While root
  login is still on, `--apply` and `--dry-run` say so by name before the prompt
  (also from the console: `sudo` hides whether the session is SSH), and check
  whether any non-root account would keep full `sudo` **and** can log in (SSH key, or
  password where `sshd` accepts one). If none would, they say the console is the only way back.
- **Running-service protection** — detects active services (**web,
  DNS, mail, FTP, proxy**, LDAP, SNMP, DHCP, TFTP, rsync, CUPS, NFS/SMB, autofs) and
  offers to exclude the rules that would remove or disable them; an enabled ufw
  firewall is kept the same way
- **Firewall warning** — if firewalld is off and the baseline may turn it on,
  `--apply` and `--dry-run` list the listening ports that would become unreachable
- **sudo lockout protection** — level 2 comments out every `NOPASSWD` sudoers entry.
  If no account that can log in (SSH key, or password where `sshd` accepts one) would
  keep full `sudo` and root has no password (typical on cloud images), the rule is
  excluded; otherwise `--apply` and `--dry-run` name the accounts that are affected
- **su lockout protection** — the CIS and STIG baselines let only one group use `su`. If
  root has a password and no account that can log in keeps full `sudo` or stays in that
  group, the su rule is excluded, so that root's password still leads to root
- **What the lockout checks cannot see** — they read local accounts and the key files named by
  `AuthorizedKeysFile`. With a running directory service (SSSD, nslcd, winbind, NIS),
  `AuthorizedKeysCommand` or `TrustedUserCAKeys`, `--apply` and `--dry-run` say that those are
  not checked
- **Read-only means read-only** — every scan mode and `--dry-run` write nothing
  to the system
- `--yes` for unattended runs, `--min-score <N>` to gate a pipeline

### Built in

Per-profile **exclusions** (rules / services / paths), **hooks** (pre-hardening /
post-hardening / on-rollback), and an **XCCDF tailoring** file generated from the
profile.

---

## Installation

```bash
git clone https://github.com/murat-akpinar/hardenix.git
cd hardenix
chmod +x linuxharden.sh

# Install OpenSCAP + SCAP content automatically (works on all supported distros)
sudo ./linuxharden.sh --install
```

`--install` handles the following automatically:

- Detects the distro and package manager (`apt-get` / `dnf` / `zypper`)
- Enables the `universe` repo on Ubuntu
- Installs `openscap` and the appropriate SSG package for the distro
- Downloads SCAP content from GitHub for distros whose repos are too old (e.g. Ubuntu 24.04 lacks `ssg-ubuntu2404-ds.xml` in `ssg-debderived` 0.1.71; Debian 13 has no `ssg-debian13-ds.xml`)
- Installs Lynis for the second-opinion audit (best-effort; retry alone with `--install-lynis`)

---

## Hardening Levels

| | **Level 1** (`--level 1`) | **Level 2** (`--level 2`, default) |
|---|---|---|
| Goal | Basic security for everyday use | High security / regulated environments |
| Impact | Practical, low risk of breakage | May restrict some functionality |
| Examples | Password policy, file permissions | Mandatory auditing (auditd), mount restrictions, extra service removal |
| Typical user | Most servers | Finance, government, sensitive data |

```bash
sudo ./linuxharden.sh --apply --level 1    # basic
sudo ./linuxharden.sh --apply --level 2    # strict (default)
```

> `--level` is the single way to choose the baseline; when omitted it defaults to level 2 (strict).
> Running `--apply` with no level defaults to Level 2 (strict).

### Only the high-severity rules

`--only-severity high` is a first step for a machine where the full baseline is too risky:

```bash
sudo ./linuxharden.sh --dry-run --only-severity high   # what would change?
sudo ./linuxharden.sh --apply --only-severity high
sudo ./linuxharden.sh --unapply                        # reverts it like any other apply
```

- It applies only the rules of the chosen `--level` that SCAP marks `high`: 16 of 510 on Ubuntu 24.04
  and 19 of 401 on Rocky 9 at level 2. The run prints how many rules it leaves out, by severity.
- The scores of that run cover only those rules. `--scan` still measures the whole baseline.
- A `high` rule can need a lower one. On the RHEL family, `no_empty_passwords` stays failed until
  authselect manages PAM, which a `medium` rule sets up. The run lists such rules as failing.
- It works with `--apply` and `--dry-run` only.

### DISA STIG

`--level stig` selects the DISA STIG baseline on Ubuntu 22.04/24.04 and RHEL/Rocky/AlmaLinux 8, 9 and 10.
SSG has none for the other distros; there the option is an error, not a fallback. It is a
separate baseline, not "level 3": use it when a contract or regulation asks for STIG.

It is the most invasive choice. Run `--dry-run --level stig` first and apply with `--deadman`:

- **SSH keys (RHEL family):** the FIPS crypto policy makes SSH refuse ed25519 and security-key
  (`sk-`) keys. If no admin has an RSA or ECDSA key, every rule that sets it is excluded and the run says so.
- **Programs (RHEL family):** `fapolicyd` blocks programs that did not come from a package, for
  every user but root. `usbguard` blocks USB devices plugged in later.
- **sssd (Ubuntu):** the baseline installs and enables `sssd` without a login domain, so
  `sssd.service` shows as failed until you configure one. Local logins keep working.
- **Repositories (RHEL 9 family):** EPEL is disabled, so Lynis no longer gets updates from it.
- **Left out on purpose:** the rule that deletes `/etc/*.keytab` (RHEL 8 family; a domain-joined machine
  would lose its AD/IPA logins) and the one that sends root's mail to a placeholder address (RHEL 9 and 10
  families; also left out of Debian 12 `--level 2` and openSUSE Leap 16).
- **FIPS mode itself is not turned on**, and separate partitions, disk encryption and a boot
  loader password are not set up. Those rules stay failed.
- `--unapply` reverts it like the other levels. An SELinux label rule for `/var/log/faillock`
  stays on the RHEL family; it is harmless. Added packages stay too, and `libreswan` ships
  sysctl defaults that keep ICMP redirects off.

### openSUSE Leap 16

SSG has one profile for Leap 16, "General Purpose Operating System", built from the
STIG rules. `--level 1` and `--level 2` both use it. It is not a DISA STIG, so
`--level stig` stops with an error. Expect a score around 70 %: many rules have no
automatic fix for openSUSE.

The profile leaves out rules that break a Leap system, each explained in
`profiles/opensuse-leap-16.*.yml`:

| Rule | Why |
|------|-----|
| `sudoers_validate_passwd` | Creates an `/etc/sudoers` that hides `/usr/etc/sudoers`: nobody has sudo any more |
| `service_usbguard_enabled`, `package_usbguard_installed` | No policy is written, so every USB device is blocked, the console keyboard included |
| `audit_rules_privileged_commands_ssh_keysign` | Names a directory Leap does not have; `auditd` then does not start |
| `audit_rules_system_shutdown` | Kernel panic when auditing fails |
| `require_singleuser_auth`, `require_emergency_target_auth` | The first fix stops the running apply and breaks `rescue.service`; the second edits a packaged unit |
| `banner_etc_issue`, `dconf_gnome_login_banner_text` | The text says the machine belongs to the U.S. Government |

Each minor release has its own profile, because each has its own CVE feed. A newer
release (16.2) needs a new profile file.

---

## Usage

```bash
# 1. Install dependencies (first time only)
sudo ./linuxharden.sh --install

# 2. Preview what would change — does not touch the system
sudo ./linuxharden.sh --dry-run

# 3. Apply hardening (backup → apply → verify)
sudo ./linuxharden.sh --apply

# Choose the hardening level explicitly
sudo ./linuxharden.sh --apply --level 1     # CIS Level 1 (basic)
sudo ./linuxharden.sh --apply --level 2     # CIS Level 2 (strict)

# Revert hardening (restores configs from backup)
sudo ./linuxharden.sh --unapply

# Run a full posture scan (compliance + Lynis audit + CVE)
sudo ./linuxharden.sh --scan

# Generate HTML + JSON report
sudo ./linuxharden.sh --scan --format both

# Lynis audit only (hardening index + warnings)
sudo ./linuxharden.sh --scan-lynis

# Scan installed packages for known CVEs (OVAL feed)
sudo ./linuxharden.sh --scan-cve

# Install available security updates, then re-scan to verify
sudo ./linuxharden.sh --fix-cve
sudo ./linuxharden.sh --scan-cve

# Remove OpenSCAP packages entirely (reverts hardening first)
sudo ./linuxharden.sh --uninstall

# Use a local .yml profile
sudo ./linuxharden.sh --scan --conf ./profiles/ubuntu-22.04.yml
```

Over SSH, use the [dead-man switch](../README.md#safe-remote-hardening-dead-man-switch);
for pipelines see [Automation / CI](../README.md#automation--ci).

---

## Parameters

Split the same way `--help` is: the everyday set first, everything else behind
the fold.

### Everyday

| Parameter | Description |
|-----------|-------------|
| `--install` | Installs the scan engines: OpenSCAP + SCAP content + Lynis |
| `--scan` | Full posture scan: compliance + Lynis audit + known CVEs (missing layers skipped) |
| `--apply` | Applies hardening (backup → apply → verify) |
| `--unapply` | Reverts to the pre-apply state (keeps OpenSCAP installed) |
| `--fix-cve` | Installs only the available security updates |
| `--auto-updates <on\|off>` | Installs security updates every day by itself ([details](#automatic-security-updates)) |
| `--last` | Reprints the last scan's box from disk — no scan is run |
| `--diff` | Lists which rules the apply behind the `latest` backup fixed (fail → pass) and broke (pass → fail), from its before/after scans — no scan is run |
| `--level <1\|2\|stig>` | Hardening level: `1` = CIS Level 1 (basic), `2` = CIS Level 2 (strict, default), `stig` = [DISA STIG](#disa-stig) |
| `--only-severity high` | With `--apply` or `--dry-run`: only the [high-severity rules](#only-the-high-severity-rules) of the level |
| `--dry-run` | Shows what `--apply` would change, grouped by severity — changes nothing. With any other mode it is an error, nothing runs |
| `--yes` | Assumes yes for every prompt (non-interactive / CI) |
| `--deadman <min>` | With `--apply`: auto-revert after `<min>` minutes unless `--confirm` |
| `--confirm` | Keeps the hardening — cancels a pending auto-revert |
| `--from <timestamp>` | With `--unapply`: restore that backup (e.g. `20261204_203042`) instead of `latest` |

<details>
<summary><b>Everything else</b> — single-layer scans, reporting, CI, tuning</summary>

**Run a single layer.** `--scan` already runs all three; reach for these when you
want one of them on its own.

| Parameter | Description |
|-----------|-------------|
| `--scan-compliance` | Compliance scan only (OpenSCAP) |
| `--scan-lynis` | Lynis audit only: hardening index (0-100) + warnings |
| `--scan-cve` | Known-CVE scan only (vendor OVAL feed, or `dnf` errata on RHEL rebuilds) |
| `--schedule <when>` | Runs `--scan` from a systemd timer: `daily`, `weekly` or an [OnCalendar](https://www.freedesktop.org/software/systemd/man/latest/systemd.time.html) expression ([details](#scheduled-scans)) |
| `--unschedule` | Removes that timer; reports are kept |
| `--install-openscap` | Installs only OpenSCAP + SCAP content |
| `--install-lynis` | Installs only Lynis (RHEL family: requires EPEL) |
| `--uninstall` | Reverts hardening, then removes OpenSCAP + SCAP packages |

**Reporting and CI**

| Parameter | Description |
|-----------|-------------|
| `--format <type>` | `html` \| `json` \| `both` (default: html; json with `--schedule`) |
| `--min-score <N>` | Exit `2` if the compliance score is below N (CI gate). A rule OpenSCAP could not decide (`error`, `unknown`) counts against the score |
| `--fail-on <severity>` | Exit `2` if a pending CVE is at least `critical` \| `high` \| `medium` \| `low` (CI gate; `--scan`, `--scan-cve` and `--schedule` only) |
| `--full` | Print every finding instead of trimming the listing to the screen |
| `--version` | Print the version and nothing else — one line, no root needed |

**Tuning**

| Parameter | Description |
|-----------|-------------|
| `--keep <N>` | Keep the newest N backups (default 5) and, on scans and dry runs, the newest N reports of each kind (default 30); `0` keeps all |
| `--timeout <min>` | Kill an oscap run that exceeds N minutes and exit `1` (default 60, `0` disables) |
| `--refresh-feed` | Re-download the OVAL feed instead of using the 24 h cache |
| `--conf <file>` | Use a local .yml profile instead of the bundled one |
| `--report-dir <dir>` | Where reports are written (default `/var/lib/linuxharden/reports`) |
| `--with-epel` | Let `--install` enable EPEL on the RHEL family (Lynis lives there) |

</details>

### Console-friendly output

`--scan` is meant to be read on the machine's own console, where there is no
scrollback. It ends with a **single posture box** carrying all three layers plus
the findings that matter:

```
  ┌─ hardenix 1.5.0 · Ubuntu 24.04.4 LTS · CIS Level 1 (basic) ──────────────┐
  │  Compliance   92.9 %    245 pass · 19 fail                               │
  │  Failing      19        2 high · 12 medium · 5 low                       │
  │  Lynis        58/100    12 warnings · 41 suggestions                     │
  │  CVE          340       8 critical · 44 high · 92 advisories             │
  ├──────────────────────────────────────────────────────────────────────────┤
  │  HIGH    package_telnetd_removed                                         │
  │  HIGH    sshd_disable_root_login                                         │
  │  MEDIUM  mount_option_tmp_nodev                                          │
  │  … +16 more failing rules                                                │
  ├──────────────────────────────────────────────────────────────────────────┤
  │  reports/scan_20260815_141230.html                                       │
  └──────────────────────────────────────────────────────────────────────────┘
```

The **Failing** row breaks the fail count down by severity. It is what makes the
trimmed listing usable: `… +16 more failing rules` on its own tells you nothing
about what is in those 16, and a count of `19 fail` is not something you can act
on — `2 high` is.

On a wide terminal the failing rules are laid out in **one column per severity**,
each with its own count and its own `… +N more`, so the box height no longer
follows whichever severity happens to dominate:

```
  ├────────────────────────────────────────────────────────────────────────┤
  │  HIGH (4)              │ MEDIUM (94)            │ LOW (22)             │
  │  grub2_password        │ account_disable_post…  │ grub2_audit_argument │
  │  grub2_uefi_password   │ accounts_maximum_age…  │ kernel_module_cramf… │
  │  no_empty_passwords…   │ … +92 more             │ … +20 more           │
```

Columns appear only where they stay readable — below 20 characters per cell a
rule name collapses to a prefix several rules share, so a narrow console and
redirected output keep the flat, severity-ordered list. The box is sized to the
terminal, so it always fits one screen, and the ASCII banner collapses to one
line on short terminals.

**Nothing is dropped when output is not a terminal.** Redirect it, pipe it or run
it in CI and the box lists *every* failing rule; `--full` does the same on a
terminal. `--format json` is unaffected either way. Single-layer modes
(`--scan-compliance`, `--scan-lynis`, `--scan-cve`) keep their own summary boxes
and their original grouped-by-severity listing.

### Exit codes

| Code | Meaning |
|------|---------|
| `0` | Success (including `--help`) |
| `1` | Error: usage error, unknown/conflicting flag, missing dependency, no usable backup, no recorded hardening to revert, failed backup, incomplete revert, failed patching, `--fail-on` without a complete CVE scan |
| `2` | `--min-score N` gate: the compliance score is below the threshold; or `--fail-on`: a pending CVE is at or above the severity |

A usage error always exits non-zero, so a typo'd flag fails a pipeline instead of
looking like a clean run. `--apply` exits `0` on success whether or not
`--deadman` was given.

---

## Profile YAML Format

```yaml
meta:
  distro: ubuntu
  version: "22.04"

packages:
  manager: apt-get
  oscap: openscap-utils
  ssg: ssg-base ssg-debderived

scap:
  xml_path: /usr/share/xml/scap/ssg/content/ssg-ubuntu2204-ds.xml
  # Vendor OVAL feed for --scan-cve (Ubuntu USN shown; .bz2/.gz auto-decompressed)
  oval_url: https://security-metadata.canonical.com/oval/com.ubuntu.jammy.usn.oval.xml.bz2
  profiles:
    production:  xccdf_org.ssgproject.content_profile_cis_level2_server  # --level 2
    development: xccdf_org.ssgproject.content_profile_cis_level1_server  # --level 1

backup:
  config_dirs:
    - /etc/ssh
    - /etc/sysctl.d
    - /etc/security
    - /etc/pam.d
    - /var/lib/pam              # apt distros: must go with /etc/pam.d
    - /usr/share/pam-configs    # apt distros: must go with /etc/pam.d

exclusions:
  rules:    []        # XCCDF rule IDs — added to tailoring file
  services: []        # Services to exclude from backup
  paths:    []        # Paths to exclude from backup

hooks:
  pre_hardening:  ""  # Runs before --apply
  post_hardening: ""  # Runs after --apply
  on_rollback:    ""  # Runs during --unapply
```

Do not list `/etc/selinux` in `config_dirs`: a policy store restored from an archive can
freeze the next boot. hardenix backs up only `/etc/selinux/config` then.

---

## Backup & rollback

`--apply` always takes a backup under `/var/lib/linuxharden/<date>/` before making
any changes. The archive is **verified before the first change** — a `tar` failure,
an unreadable archive or a missing path aborts the apply while the system is still
untouched. The newest **5** backups are kept (`--keep N`, `--keep 0` keeps all);
the one `latest` points at is never pruned. Re-applying on a hardened system does not
move `latest`, so `--unapply` always returns to the state before the **first** apply.
Backup directories are root-only (0700): they hold the SSH host private keys and `sudoers`.

```
/var/lib/linuxharden/
├── 20260524_153000/
│   ├── configs.tar.gz          # All backed-up config directories
│   ├── absent_paths.txt        # Config paths that did not exist yet
│   ├── password_aging.txt      # Password aging per account (no hashes)
│   ├── accounts_changed.txt   # Shells and password locks the apply changed (no hashes)
│   ├── groups_removed.txt     # sugroup and shadow members the apply removed
│   ├── account_perms.txt      # Mode and owner of /etc/passwd, shadow, group (not their content)
│   ├── perms.jsonl             # Log, boot, home dot file and some /etc permissions
│   ├── services_enabled.txt    # Enabled services at backup time
│   ├── services_enabled_after.txt  # …and right after the remediation
│   ├── services_active.txt     # Running services at backup time
│   ├── packages.txt            # Installed packages at backup time
│   ├── packages_removed.txt    # What the remediation removed
│   ├── before_revert_*.tar.gz  # Config files as --unapply found them
│   ├── manifest.conf           # Metadata (distro, profile, hook info)
│   ├── profile.yml             # Copy of the profile at that time, used by --unapply
│   ├── sysctl_before.txt       # Kernel settings at backup time
│   ├── pre_hardening.arf       # Scan before applying
│   └── post_hardening.arf      # Scan after applying
└── latest -> 20260524_153000/  # Symlink used by --unapply / --uninstall
```

`--unapply` restores the system to its **exact** pre-apply state:

- Config files are restored *exactly* — files the hardening **created** in a
  backed-up directory are removed (a plain `tar x` would leave them behind).
  Files added there after the apply are kept; backups made before v1.11.6 cannot
  tell them apart and remove them too. Files of packages the hardening added are
  kept as well. If the hardening changed them, apt and dnf systems get the packaged
  version back (this downloads the package). On openSUSE they are removed
  or stay hardened.
- **Later edits are rolled back too.** Every file in a backed-up path returns to its pre-apply content, including
  your own changes made after the apply (`/etc/fstab`, `/etc/default`, repository files). `--unapply` is an undo
  for the days after an apply, not a way to remove hardening months later.
- Kernel settings the hardening changed get their running value back. One the kernel cannot lower stays
  until reboot, with a warning. Backups made before v1.29.14 have no record of them.
- A service the apply stopped is started again if it was running and enabled before. Backups made before
  v1.29.15 have no record of it.
- A service that cannot be enabled or disabled again makes the run end with "Revert INCOMPLETE".
- Password aging (min/max/warn/inactive days) is restored; passwords are not changed.
- Login shells the hardening closed and passwords it locked (system accounts) are restored. An account that
  had an empty password stays locked, with a warning.
- Users the hardening removed from the `sugroup` and `shadow` groups are added back.
- Packages the hardening **removed** are reinstalled, with their edited config files.
- Service enable/disable state is restored (masked units are unmasked first).
- Packages the hardening **added** and OpenSCAP itself are **kept** — `--unapply`
  reverts settings, it does not uninstall applications. Use `--uninstall` to
  revert *and* remove OpenSCAP.
- The config files as they were just before the revert are saved in the backup
  directory. To get an edit of yours back:
  `sudo tar xzf /var/lib/linuxharden/<timestamp>/before_revert_<timestamp>.tar.gz -C / etc/<file>`
- On a system with no recorded hardening it changes nothing and exits 1; name the
  backup with `--from <timestamp>` to restore it anyway.
- If a config file, password aging or a package cannot be restored, it says
  "Revert INCOMPLETE" and exits 1.

---

## Reports

Saved to `/var/lib/linuxharden/reports/` (override with `--report-dir <dir>`).
The location is fixed rather than relative to the working directory, so a cron
or systemd run writes where you expect and `--last` can find yesterday's scan:

| File | Content |
|------|---------|
| `scan_<date>.html` | Visual HTML report (oscap-report) |
| `scan_<date>.arf` | Raw ARF/XML output |
| `scan_<date>.json` | Summary: pass/fail counts, score, failed rule list; `unverified` (count per raw result) and `unverified_rules` for rules that are neither |
| `cve_<date>.html` | CVE/OVAL report from `--scan-cve` (Debian, openSUSE: `.xml` with the verdicts only) |
| `history.jsonl` | One line per scan run: score, CVE count, Lynis index |

Old reports are pruned: the newest 30 runs of each kind (compliance scan, dry run,
CVE, Lynis) are kept, or `--keep N` of them (`--keep 0` keeps all). Only the files
hardenix names this way are removed, also under `--report-dir`.

`history.jsonl` is never pruned. Every `--scan`, `--scan-compliance`, `--scan-cve`
and `--scan-lynis` run appends one line, so you can follow a machine over time:

```json
{"timestamp": "2026-12-30T09:15:02Z", "version": "1.15.0", "mode": "scan", "level": 2, "score": 65.3, "cve_count": 12, "lynis_index": 64}
```

`null` means that number was not measured (the layer did not run, or it failed),
never zero. For example: `jq -r '[.timestamp, .score, .cve_count] | @tsv' history.jsonl`.

Every root run also leaves a plain-text trace in `/var/lib/linuxharden/logs/run-<date>-<pid>.log`
(root-only, newest 100 kept): version, arguments, each status line with a
timestamp, and the exit code — the record of what an apply from cron or the
dead-man timer actually did.

### Scheduled scans

New CVEs are published every day, so a single scan goes stale quickly:

```bash
sudo ./linuxharden.sh --schedule daily --fail-on high        # or weekly, 'Mon 03:00', ...
sudo systemctl start hardenix-scan.service                   # try it now
systemctl status hardenix-scan.service                       # failed = scan error or gate not met
sudo ./linuxharden.sh --unschedule
```

This installs `hardenix-scan.timer`, which runs `--scan --yes` and only reports; it
never changes the hardening or installs updates. `--level`, `--conf`, `--format`,
`--report-dir`, `--keep`, `--timeout`, `--refresh-feed`, `--min-score` and `--fail-on`
are passed on to it. Running `--schedule` again replaces the previous schedule.

- A run starts up to 15 minutes late (random), and a run missed while the machine was
  off is made up at boot.
- With `--min-score` or `--fail-on`, a missed gate makes the service fail, so it shows
  up in `systemctl --failed`. There is no e-mail or webhook notification yet.
- The timer runs a root-only copy of the script and the profile in
  `/var/lib/linuxharden/scheduled/`. **Run `--schedule` again after updating hardenix.**
- `--apply` and `--unapply` leave the timer alone; `--uninstall` removes it.

---

## CVE / Vulnerability Scanning

Compliance hardening reduces attack surface, but it doesn't tell you which
installed packages have **known, published vulnerabilities**. `--scan-cve` covers
that second layer using the same OpenSCAP engine with the vendor's OVAL feed:

```bash
sudo ./linuxharden.sh --scan-cve
```

```
  ┌─ CVE Scan Summary ───────────────────────────┐
  │  Vulnerable CVEs       : 21                   │
  │  Fixing advisories     : 1                    │
  └──────────────────────────────────────────────┘
  8 High  ·  8 Medium  ·  5 Low

  Vulnerable CVEs:
    High      CVE-2026-31676     USN-8373-1
    High      CVE-2026-43284     USN-8373-1
    ...
```

The listing is **CVE-centric** (that's what people search for); the USN is shown
only as the advisory that ships the fix. The full list is in the HTML report.
On Ubuntu/Debian an **advisory list** comes first — one line per update to
install, worst first — because a single kernel advisory can carry 1000+ CVEs and
would otherwise push every other package off the screen. Packages from outside
the distro archive (Docker, GitLab, local `.deb`s and `.rpm`s) are named in a warning,
on dnf systems too: the vendor data does not know them, so neither does the scan.
EPEL packages are not named, because EPEL publishes its own advisories. Each CVE row also
names the affected package (`glib2.0`, `kernel`, …): a CVE id is vendor-neutral,
and looking one up on the web often lands on another vendor's page. The scan ends with
whether **automatic security updates** really run (unattended-upgrades /
dnf-automatic): "enabled" in config is not enough — it warns when the last run is
more than 7 days old, or when it runs on package lists that have not been refreshed
for more than 7 days (it then has nothing to install and still "succeeds"). It
also warns when the last run failed or the timer is not running. On apt, a run you
started by hand (`unattended-upgrade`) looks like a failed one until the next daily run;
elsewhere only runs started by the timer are dated.

- The OVAL feed (`scap.oval_url` in the profile) is downloaded, decompressed with
  Python (no `bzip2`/`gzip` binary needed), and cached for 24h.
- `--fix-cve` then installs only the available **security** updates (kernel
  included) — before asking, it prints the running kernel and the kernel the batch
  installs; re-run
  `--scan-cve` to confirm they're cleared.
- **A kernel fix is not live until you reboot.** `--fix-cve` says so explicitly
  when the machine is still running an older kernel than the one it just
  installed — until the reboot the box remains exposed and `--scan-cve` keeps
  reporting those CVEs. That is accurate, not a stale result.
- Debian CVEs are matched by source package version; CVEs without a fix yet are not
  listed.
- On openSUSE Leap the summary shows no advisory count: the SUSE feed has one entry per CVE and does
  not say how many updates fix them.
- On openSUSE Leap and `dnf` systems, a CVE that affects several installed packages shows one of them
  and `(+N)`; `cve_<ts>.xml` (openSUSE) or `cve_<ts>.txt` (`dnf`) in the report directory lists them all.
- The feed is cached for 24 h; pass **`--refresh-feed`** to re-download it. A
  vendor publishes advisories daily, so a cached feed can be a day behind.
- **`--fail-on <critical|high|medium|low>`** makes `--scan-cve` or `--scan` exit
  `2` when a pending CVE is at least that severe. It takes a severity, not a CVSS
  number, because `dnf` publishes only a word (Important = high, Moderate =
  medium). Ubuntu CVEs count by their CVSS severity where the feed has one, as in
  the listing, not by Ubuntu's own priority; Negligible is below `low`.
  - A CVE **without a known severity is not counted**; a warning says how many
    there were. If none has one, the run exits `1`: no verdict. Debian's feed
    carries no severities, so any pending CVE does that there.
  - A failed or incomplete CVE scan exits `1`, in `--scan` too.
  - On `dnf`, security advisories that name no CVE are not listed, so not counted.
- On Amazon Linux, whose repositories are locked to the installed release, `--scan-cve`
  and `--fix-cve` use the latest release (`--releasever=latest`). The locked view would
  show no pending CVE.
- On dnf systems, a repository that cannot be reached fails the scan, even one marked
  `skip_if_unavailable`: its advisories would be missing without notice. `--fix-cve`
  warns and installs what the other repositories offer; if they offer nothing, it
  exits `1` instead of saying "up to date".

### Automatic security updates

`--fix-cve` helps only when someone runs it. To have security updates installed every day:

```bash
sudo ./linuxharden.sh --auto-updates on
sudo ./linuxharden.sh --auto-updates off     # removes what "on" set up
```

- **Ubuntu, Debian**: installs `unattended-upgrades` if needed and turns it on. What it may
  install stays with the distro's `50unattended-upgrades` (security updates by default; on
  Debian also stable point releases).
- **dnf systems, openSUSE**: a systemd timer (`hardenix-updates.timer`, 06:00 plus up to an
  hour of random delay) installs the same updates as `--fix-cve`. If a repository is
  unreachable, the others are still patched, but the run counts as failed.
- `--scan-cve` and `--scan` end with whether it really works. Failures also show up in
  `systemctl --failed` on dnf and zypper systems.
- An update can restart the service it touches. **It never reboots**: a kernel fix waits
  for your reboot.
- `off` keeps the `unattended-upgrades` package and the distro's own settings, so on Ubuntu,
  where updates are on by default, they stay on.
- `--apply`, `--unapply` and `--uninstall` leave it alone.

> Pair this with [scheduled runs](#scheduled-scans) to catch the steady stream of new CVEs, and use
> `--fail-on` / `--min-score` to gate deployments in CI.

---

## Test Results

Scores before and after `--apply` and `--unapply` for every distribution tested on a real VM,
CVE and dead-man results, and what has not been tested: [test-results.md](test-results.md).
