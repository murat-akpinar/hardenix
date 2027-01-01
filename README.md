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

`./linuxharden.sh --help` shows the everyday flags, `--help all` every one of them;
the [parameter list](docs/usage.md#parameters) explains each.

## What it does

| Layer | The question it answers | Modes |
|-------|-------------------------|-------|
| **Compliance hardening** | Is this box configured to a recognised baseline? | `--apply` · `--unapply` · `--scan-compliance` |
| **Security audit** | What does a second, independent engine think? | `--scan-lynis` |
| **Vulnerability management** | Which installed packages have published CVEs? | `--scan-cve` · `--fix-cve` |

`--scan` runs all three read-only layers in one pass and ends with a single
posture box. A missing engine is skipped with a warning instead of failing the
run; `--min-score` gates the compliance score, `--fail-on` the known CVEs.

## Safety

- **Backup first, exact revert** — `--unapply` restores the config files, service states and removed packages.
- **Dead-man switch** — `--deadman <min>` reverts by itself unless you `--confirm` that you still have access.
- **Pre-flight checks** — disk space, a writable `/etc` and a free package manager, before anything changes.
- **Lockout warnings** — SSH root login, `NOPASSWD` sudo and firewalld are checked before the prompt.
- **Running services are protected** — rules that would remove an active web, DNS, mail, … service can be excluded.
- **Scans and `--dry-run` are read-only.**

Details: [What each layer does](docs/usage.md#what-each-layer-does) · [Backup & rollback](docs/usage.md#backup--rollback)

## Supported Distributions

`--level 2` (default) selects the strict baseline; `--level 1` selects the basic one.
`--level stig` selects the DISA STIG on Ubuntu 22.04/24.04 and RHEL/Rocky/AlmaLinux 8, 9 and 10
([read this first](docs/usage.md#disa-stig)).

| Distribution | Level 2 — strict (default) | Level 1 — basic (`--level 1`) | Engine |
|--------------|----------------------------|-------------------------------|--------|
| Ubuntu 22.04 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| Ubuntu 24.04 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| Debian 12 | ANSSI BP-028 Enhanced | Standard | SSG |
| Debian 13 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| RHEL 8, 9, 10 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| Rocky Linux 8, 9, 10 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| AlmaLinux 8, 9, 10 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| Amazon Linux 2023 | CIS Level 2 Server | CIS Level 1 Server | SSG |
| Fedora | OSPP | Standard | SSG |
| openSUSE Leap 16.0, 16.1 | General Purpose OS (STIG-based) | same as level 2 | SSG |
| Arch Linux | sysctl + SSH hardening + Lynis audit | — | Bash fallback |

> Debian 12 still uses ANSSI BP28, from before SSG had a CIS profile for it; the Fedora profile uses OSPP.
> SSG has a single profile for openSUSE Leap 16 ([what it skips](docs/usage.md#opensuse-leap-16)).
> Here `--level 2` means "strict baseline" and `--level 1` means "light baseline".

Level 1 suits most servers; level 2 is for regulated environments and may restrict
some functionality ([comparison](docs/usage.md#hardening-levels)).

## Test results

Compliance score at level 2, before and after `--apply`, on real virtual machines:

| Distribution | Before (%) | After (%) |
|--------------|------------|-----------|
| Ubuntu 22.04 | 64.8 | **96.8** |
| Ubuntu 24.04 | 64.3 | **97.3** |
| Debian 12 | 47.3 | **93.4** |
| Debian 13 | 63.7 | **97.0** |
| Rocky Linux 8 / 9 / 10 | 49.7 / 46.2 / 46.2 | **97.0 / 97.3 / 96.8** |
| AlmaLinux 8 / 9 / 10 | 49.9 / 46.6 / 47.1 | **97.0 / 97.0 / 97.3** |
| Amazon Linux 2023 | 46.8 | **95.6** |
| Fedora 45 | 9.6 | **88.8** |
| openSUSE Leap 16.0 / 16.1 | 37.9 / 37.9 | **70.1 / 69.6** |

In a full cycle the machine is hardened, rebooted, hardened again, reverted and rebooted, and its files are
compared with the original. RHEL and Arch Linux have not been tested on a real machine.
Level 1, STIG, CVE and dead-man results: **[docs/test-results.md](docs/test-results.md)**

## Safe remote hardening (dead-man switch)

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

## Automation / CI

```bash
# Unattended apply (no prompts) — e.g. in a Packer/cloud-init build
sudo ./linuxharden.sh --apply --level 2 --yes

# Fail the pipeline if compliance drops below a threshold
sudo ./linuxharden.sh --scan --min-score 90 || echo "below baseline — blocking deploy"

# Fail the pipeline if a high or critical CVE is pending
sudo ./linuxharden.sh --scan-cve --fail-on high
```

## Documentation

| Topic | Where |
|-------|-------|
| All parameters, exit codes, console output | [Parameters](docs/usage.md#parameters) |
| What a backup holds, what `--unapply` restores | [Backup & rollback](docs/usage.md#backup--rollback) |
| Report files, history, scheduled scans | [Reports](docs/usage.md#reports) |
| CVE feeds, `--fix-cve`, `--fail-on` rules | [CVE scanning](docs/usage.md#cve--vulnerability-scanning) |
| Profile format, exclusions, hooks | [Profile YAML](docs/usage.md#profile-yaml-format) |
| Results on real machines | [docs/test-results.md](docs/test-results.md) |
| How the script works inside | [docs/](docs/README.md) |

## Warnings

> **Root privileges required.** The script must be run with `sudo`.

- `--apply` may modify SSH settings and system services. When hardening over SSH,
  use **`--apply --deadman <min>`** so the box reverts itself if you get locked out.
- A **reboot is recommended** after `--unapply` for a complete rollback.
- `--uninstall` reverts hardening **first**, then removes OpenSCAP packages.
- Arch Linux has no SSG support; basic `sysctl` + SSH hardening is applied instead.
- `--dry-run` and `--scan` / `--scan-cve` write nothing to the system and are safe to use.
