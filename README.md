# hardenix

[![License: GPL v3](https://img.shields.io/badge/license-GPL%20v3-1a1a1a?style=flat-square&labelColor=1a1a1a&color=8a6f3a)](LICENSE)
[![Built with Claude Code](https://img.shields.io/badge/built%20with-Claude%20Code-1a1a1a?style=flat-square&labelColor=1a1a1a&color=d8b66b)](https://claude.com/claude-code)
[![Status](https://img.shields.io/badge/status-active-1a1a1a?style=flat-square&labelColor=1a1a1a&color=4a9e6b)](https://github.com/murat-akpinar/hardenix)
[![Bash](https://img.shields.io/badge/bash-5.0%2B-1a1a1a?style=flat-square&labelColor=1a1a1a&color=4eaa25&logo=gnubash&logoColor=white)](https://www.gnu.org/software/bash/)
[![OpenSCAP](https://img.shields.io/badge/OpenSCAP-1.3%2B-1a1a1a?style=flat-square&labelColor=1a1a1a&color=cc0000)](https://www.open-scap.org)
[![Python](https://img.shields.io/badge/Python-3.8%2B-1a1a1a?style=flat-square&labelColor=1a1a1a&color=3776ab&logo=python&logoColor=white)](https://www.python.org)
[![Distros](https://img.shields.io/badge/distros-9%20supported-1a1a1a?style=flat-square&labelColor=1a1a1a&color=e95420)](https://github.com/murat-akpinar/hardenix/tree/main/profiles)

> Turkish version: [README_TR.md](README_TR.md)

OpenSCAP-based Linux hardening **and vulnerability management** tool. A single
script handles three complementary layers of security from one YAML profile:

1. **Compliance hardening** — CIS / ANSSI / STIG configuration baselines (`--scan-compliance`, `--apply`).
2. **Security auditing** — Lynis second-opinion audit with a 0-100 hardening index (`--scan-lynis`).
3. **Vulnerability management** — known-CVE scanning against vendor OVAL feeds and
   security patching (`--scan-cve`, `--fix-cve`).

Plain `--scan` runs all read-only layers in one go.

![Posture box of a stock Ubuntu 24.04: compliance 67.8 %, Lynis 59/100, 1385 known CVEs, failing rules in one column per severity](docs/images/scan.png)

*The box `--scan` ends with, reprinted by `--last`: a stock Ubuntu 24.04 before hardening.*

Built for the **golden-image workflow**: harden a blank server template, bake it
into your base image, then layer applications on top.

---

## Quick start

```bash
git clone https://github.com/murat-akpinar/hardenix.git && cd hardenix

sudo ./linuxharden.sh --install     # 1. install the scan engines (once)
sudo ./linuxharden.sh --scan        # 2. where do we stand?
sudo ./linuxharden.sh --dry-run     # 3. what would --apply change?
sudo ./linuxharden.sh --apply       # 4. harden — takes a backup first
sudo ./linuxharden.sh --unapply     #    changed your mind? roll it back
```

Hardening a machine you reach over SSH? Add **`--deadman 15`** so it reverts
itself if the changes lock you out — see
[safe remote hardening](#safe-remote-hardening-dead-man-switch).

Five modes and five options cover almost every run, and that is exactly what
`--help` prints. The complete surface is one command away:

```bash
./linuxharden.sh --help        # the everyday set — fits one screen
./linuxharden.sh --help all    # every mode and option, grouped
```

---

## What it does

| Layer | The question it answers | Modes |
|-------|-------------------------|-------|
| **Compliance hardening** | Is this box configured to a recognised baseline? | `--apply` · `--unapply` · `--scan-compliance` |
| **Security audit** | What does a second, independent engine think? | `--scan-lynis` |
| **Vulnerability management** | Which installed packages have published CVEs? | `--scan-cve` · `--fix-cve` |

`--scan` runs all three read-only layers in one pass and ends with a single
posture box. A missing engine is skipped with a warning instead of failing the
run; `--min-score` gates the compliance score, `--fail-on` the known CVEs.

### Hardening — `--apply` / `--unapply`

- Backs up **before** the first change, then re-scans and reports the
  before/after score
- `--unapply` restores the **exact** pre-apply state: configs byte-for-byte,
  service enable/disable state, and the packages hardening removed. Packages it
  *added* — and OpenSCAP itself — are kept: this reverts settings, it does not
  uninstall applications
- `--dry-run` lists the failing rules by severity and changes nothing
- `--level 1` = basic, `--level 2` = strict (default)

### Vulnerability management — `--scan-cve` / `--fix-cve`

- Checks installed packages against the vendor OVAL feed (e.g. Canonical USN);
  RHEL rebuilds use native `dnf updateinfo` instead, which does not over-report
- Severity-grouped summary + HTML report; `--fix-cve` installs **only** the
  security updates, then verifies

### Audit — `--scan-lynis`

- [Lynis](https://github.com/CISOfy/lynis) hardening index (0-100), warnings and
  suggestions — an OpenSCAP-independent second opinion, and the only audit engine
  available on Arch

### Safety

- **Dead-man switch** (`--deadman <min>` / `--confirm`) — auto-reverts unless you
  confirm you still have access. This is what makes hardening over SSH survivable.
- **Pre-flight checks** — before `--apply` touches anything it checks disk space for
  the backup, that `/etc` is writable and that no other process holds the package
  manager (e.g. `unattended-upgrades`); any failure stops it with the system unchanged.
- **SSH lockout warning** — the baseline sets `PermitRootLogin no`, so hardening a
  box you reached as root over SSH closes the door you came in through. `--apply`
  and `--dry-run` say so by name before the prompt, and check whether any non-root
  account with `sudo`/`wheel` **and** an SSH key would survive it. If none would,
  they say the console is the only way back.
- **Running-service protection** — detects active services (**web,
  DNS, mail, FTP, proxy**, LDAP, SNMP, DHCP, TFTP, rsync, CUPS, NFS/SMB, autofs) and
  offers to exclude the rules that would remove or disable them; an enabled ufw
  firewall is kept the same way
- **Firewall warning** — if firewalld is off and the baseline may turn it on,
  `--apply` and `--dry-run` list the listening ports that would become unreachable
- **sudo lockout protection** — level 2 comments out every `NOPASSWD` sudoers entry.
  If nobody could become root afterwards (typical on cloud images), the rule is
  excluded; otherwise `--apply` and `--dry-run` name the accounts that are affected
- **Read-only means read-only** — every scan mode and `--dry-run` write nothing
  to the system
- `--yes` for unattended runs, `--min-score <N>` to gate a pipeline

### Built in

Per-profile **exclusions** (rules / services / paths), **hooks** (pre-hardening /
post-hardening / on-rollback), and an **XCCDF tailoring** file generated from the
profile.

---

## Supported Distributions

`--level 2` (default) selects the strict baseline; `--level 1` selects the basic one.

| Distribution | Level 2 — strict (default) | Level 1 — basic (`--level 1`) | Engine |
|--------------|----------------------------|-------------------------------|--------|
| Ubuntu 22.04 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| Ubuntu 24.04 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| Debian 12 | ANSSI BP-028 Enhanced | Standard | SSG |
| RHEL 9 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| Rocky Linux 9 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| AlmaLinux 9 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| Fedora | OSPP | Standard | SSG |
| openSUSE Leap 15 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| Arch Linux | sysctl + SSH hardening + Lynis audit | — | Bash fallback |

> Debian ships no CIS profile in SSG, so it uses ANSSI BP28; the Fedora profile uses OSPP.
> Here `--level 2` means "strict baseline" and `--level 1` means "light baseline".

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

- Detects the distro and package manager (`apt-get` / `dnf` / `zypper` / `pacman`)
- Enables the `universe` repo on Ubuntu
- Installs `openscap` and the appropriate SSG package for the distro
- Downloads SCAP content from GitHub for distros whose repos are too old (e.g. Ubuntu 24.04 lacks `ssg-ubuntu2404-ds.xml` in `ssg-debderived` 0.1.71)
- Installs Lynis for the second-opinion audit (best-effort; retry alone with `--install-lynis`)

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

### Safe remote hardening (dead-man switch)

When hardening a box you reach over SSH, arm the dead-man switch so it reverts
itself if the changes lock you out:

```bash
# Apply, then auto-revert in 10 min unless you confirm you still have access
sudo ./linuxharden.sh --apply --deadman 10

# Still logged in? Keep the changes and cancel the auto-revert:
sudo ./linuxharden.sh --confirm
```

The timer is armed before the first fix (no timer, no apply) and the countdown restarts
when the apply ends. It survives a reboot (a deadline missed while down reverts at
boot), so keep the script where you ran it from. While it is pending, `--apply` without `--deadman` is refused.

### Automation / CI

```bash
# Unattended apply (no prompts) — e.g. in a Packer/cloud-init build
sudo ./linuxharden.sh --apply --level 2 --yes

# Fail the pipeline if compliance drops below a threshold
sudo ./linuxharden.sh --scan --min-score 90 || echo "below baseline — blocking deploy"

# Fail the pipeline if a high or critical CVE is pending
sudo ./linuxharden.sh --scan-cve --fail-on high
```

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
| `--last` | Reprints the last scan's box from disk — no scan is run |
| `--diff` | Lists which rules the apply behind the `latest` backup fixed (fail → pass) and broke (pass → fail), from its before/after scans — no scan is run |
| `--level <1\|2>` | Hardening level: `1` = CIS Level 1 (basic), `2` = CIS Level 2 (strict, default) |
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
| `--min-score <N>` | Exit `2` if the compliance score is below N (CI gate) |
| `--fail-on <severity>` | Exit `2` if a pending CVE is at least `critical` \| `high` \| `medium` \| `low` (CI gate; `--scan`, `--scan-cve` and `--schedule` only, not on Arch) |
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
  arch_fallback: false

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
│   ├── perms.jsonl             # Log and home dot file permissions
│   ├── services_enabled.txt    # Enabled services at backup time
│   ├── services_enabled_after.txt  # …and right after the remediation
│   ├── packages.txt            # Installed packages at backup time
│   ├── packages_removed.txt    # What the remediation removed
│   ├── before_revert_*.tar.gz  # Config files as --unapply found them
│   ├── manifest.conf           # Metadata (distro, profile, hook info)
│   ├── profile.yml             # Copy of the profile at that time
│   ├── pre_hardening.arf       # Scan before applying
│   └── post_hardening.arf      # Scan after applying
└── latest -> 20260524_153000/  # Symlink used by --unapply / --uninstall
```

`--unapply` restores the system to its **exact** pre-apply state:

- Config files are restored *exactly* — files the hardening **created** in a
  backed-up directory are removed (a plain `tar x` would leave them behind).
  Files added there after the apply are kept; backups made before v1.11.6 cannot
  tell them apart and remove them too.
- Password aging (min/max/warn/inactive days) is restored; passwords are not touched.
- Packages the hardening **removed** are reinstalled.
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
| `scan_<date>.json` | Summary: pass/fail counts, score, failed rule list |
| `cve_<date>.html` | CVE/OVAL report from `--scan-cve` |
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
Arch has no compliance score, and its `--scan` writes no line.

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
the distro archive (Docker, GitLab, local `.deb`s) are named in a warning: the
vendor feed does not know them, so neither does the scan. Each CVE row also
names the affected package (`glib2.0`, `kernel`, …): a CVE id is vendor-neutral,
and looking one up on the web often lands on another vendor's page. The scan ends with
whether **automatic security updates** really run (unattended-upgrades /
dnf-automatic): "enabled" in config is not enough — it warns when the last run is
more than 7 days old, or when it runs on package lists that have not been refreshed
for more than 7 days (it then has nothing to install and still "succeeds").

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
    On dnf5 (current Fedora) they are common, kernel and openssl included: a warning
    gives their number, the report lists them, and `--fail-on` counts each by its own
    severity.
- On dnf5, a repository that cannot be reached fails the scan, even one marked
  `skip_if_unavailable`: its advisories would be missing without notice. `--fix-cve`
  warns and installs what the other repositories offer; if they offer nothing, it
  exits `1` instead of saying "up to date".

> Pair this with [scheduled runs](#scheduled-scans) to catch the steady stream of new CVEs, and use
> `--fail-on` / `--min-score` to gate deployments in CI.

---

## Test Results

End-to-end runs (scan → apply → unapply → CVE scan) on real machines:

### Ubuntu 24.04.4 LTS
- Kernel `6.8.0-generic` · oscap 1.3.9 · profile `cis_level2_server` / `cis_level1_server`
- **`--scan` (baseline, Level 2):** 65.2 % — 242 pass / 129 fail
- **`--apply --level 1`:** 68.5 % → **93.7 %** (+25.2)
- **`--unapply`:** restores config exactly + reinstalls removed packages
- **`--scan-cve`** (Canonical USN OVAL): 0 CVEs on a fully-patched box (matches `apt`).
  Detection verified by downgrading `curl` → **8 advisories / 27 CVEs** caught;
  **`--fix-cve`** patched them → back to 0.
- **v1.2.0 (Lynis) validation run:**
  - **`--install`** set up OpenSCAP + SSG + **Lynis** in one shot
  - **`--scan` (combined):** compliance 65.5 % + Lynis hardening index **58/100**
    + 340 known CVEs in a single run; `--min-score 99` exited 2 with all three
    layers still executed (the gate is enforced last)
  - **`--apply --level 1 --deadman 15`:** 68.5 % → **93.4 %**; `--confirm`
    cancelled the timer; `--unapply` → 67.0 %
  - Stale-report guard: with lynis broken mid-cycle, `--scan-lynis` failed
    loudly (exit 1) instead of re-printing the previous index

### Rocky Linux 9.8 (Blue Onyx)
- Kernel `5.14.0-687.10.1.el9_8` · oscap 1.3.13 · profile `cis` / `cis_server_l1`
- **`--scan` (baseline, Level 2):** 47.4 % — 191 failing rules
- **`--apply --level 1`:** 58.7 % → **98.1 %** (+39.4)
- **`--scan-cve`** (native `dnf updateinfo` errata): **39 CVEs / 7 advisories**
  (34 Important · 5 Moderate) — OVAL is not used on RHEL rebuilds (it over-reports).
- **v1.2.0 (Lynis) validation run:**
  - **`--install` without EPEL:** degrades gracefully — warning + EPEL hint,
    **exit 0** (compliance/CVE features unaffected); after `epel-release`,
    `--install-lynis` installed Lynis 3.1.7
  - **`--scan` (combined):** compliance 47.1 % + Lynis hardening index **66/100**
    + CVEs via native `dnf updateinfo` in a single run

> Numbers vary with how up to date the machine is; CVE counts reflect pending
> vendor security advisories at scan time.

---

## Warnings

> **Root privileges required.** The script must be run with `sudo`.

- `--apply` may modify SSH settings and system services. When hardening over SSH,
  use **`--apply --deadman <min>`** so the box reverts itself if you get locked out.
- A **reboot is recommended** after `--unapply` for a complete rollback.
- `--uninstall` reverts hardening **first**, then removes OpenSCAP packages.
- Arch Linux has no SSG support; basic `sysctl` + SSH hardening is applied instead.
- `--dry-run` and `--scan` / `--scan-cve` write nothing to the system and are safe to use.
