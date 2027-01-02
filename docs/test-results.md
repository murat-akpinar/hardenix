# Test results

Measured on real virtual machines (KVM, official cloud images), not in containers.
Turkish version: [test-results_TR.md](test-results_TR.md).

- [How each machine is tested](#how-each-machine-is-tested)
- [Compliance scores](#compliance-scores)
- [Only the high-severity rules](#only-the-high-severity-rules)
- [Dead-man switch](#dead-man-switch)
- [CVE scan and fix](#cve-scan-and-fix)
- [What stays after `--unapply`](#what-stays-after---unapply)
- [Not tested](#not-tested)

## How each machine is tested

Every run starts from a clean snapshot. A full cycle is:

1. `--install`, then `--scan-compliance` and `--dry-run`. File hashes, modes and owners under
   `/etc` and `/boot`, the package list and the service states are compared before and after:
   a scan must change nothing.
2. `--apply --yes`, then a reboot. SSH login and `sudo` must still work on the hardened machine.
3. A second `--apply`, which must change nothing.
4. `--unapply` (or the dead-man switch), another reboot, and the same comparison with the
   state from step 1.

Runs recorded before v1.28.3 did not all include every step; the sections below name what was seen.

## Compliance scores

"Before" is the stock image, "Reverted" is after `--unapply`. L1 is `--level 1`, L2 is
`--level 2` (default), STIG is `--level stig`. "—" means the number was not recorded.

| Distribution | Level | Before | After `--apply` | Reverted | Script version |
|---|---|---|---|---|---|
| **Ubuntu 22.04** | L1 | 68.0 % | **97.1 %** | — | 1.28.0 |
|  | L2 | 64.8 % | **96.8 %** | 57.6 % | 1.28.0 |
|  | STIG | 46.2 % | **95.4 %** | 33.5 % | 1.28.0 |
| **Ubuntu 24.04** | L1 | 67.8 % | **98.0 %** | 67.4 % | 1.28.4 |
|  | L2 | 64.3 % | **97.3 %** | 57.3 % | 1.28.1 |
|  | STIG | 46.2 % | **95.9 %** | — | 1.22.0 |
| **Debian 12** | L1 | 51.4 % | **86.0 %** | 59.5 % | 1.28.0 |
|  | L2 | 47.3 % | **93.4 %** | 40.6 % | 1.28.7 |
| **Debian 13** | L1 | 66.9 % | **97.9 %** | — | 1.23.0 |
|  | L2 | 63.7 % | **97.0 %** | 56.4 % | 1.28.2 |
| **Rocky Linux 8.10** | L1 | 59.7 % | **97.7 %** | 59.8 % | 1.24.0 |
|  | L2 | 49.7 % | **97.0 %** | 49.8 % | 1.24.0 |
|  | STIG | 31.9 % | **95.0 %** | 35.6 % | 1.24.0 |
| **Rocky Linux 9.9** | L1 | 57.3 % | **98.1 %** | 58.4 % | 1.20.7 |
|  | L2 | 46.2 % | **97.3 %** | 47.3 % | 1.28.8 |
|  | STIG | 38.0 % | **96.3 %** | — | 1.22.0 |
| **Rocky Linux 10.3** | L1 | 56.9 % | **97.6 %** | — | 1.23.0 |
|  | L2 | 46.2 % | **96.8 %** | — | 1.23.0 |
|  | STIG | 37.4 % | **94.5 %** | — | 1.23.0 |
| **AlmaLinux 8.10** | L1 | 60.0 % | **97.7 %** | 59.8 % | 1.28.3 |
|  | L2 | 49.9 % | **97.0 %** | 49.8 % | 1.28.3 ¹ |
|  | STIG | 31.7 % | **95.3 %** | 34.6 % | 1.28.3 ¹ |
| **AlmaLinux 9.9** | L1 | 58.1 % | **98.1 %** | 59.2 % | 1.25.1 |
|  | L2 | 46.6 % | **97.0 %** | 47.8 % | 1.25.1 |
|  | STIG | 37.7 % | **95.8 %** | 44.3 % | 1.25.1 |
| **AlmaLinux 10.3** | L1 | 58.3 % | **98.0 %** | 59.4 % | 1.28.3 |
|  | L2 | 47.1 % | **97.3 %** | 48.4 % | 1.28.3 |
|  | STIG | 37.9 % | **95.4 %** | 44.6 % | 1.28.3 |
| **Amazon Linux 2023** | L1 | 58.8 % | **97.5 %** | 60.9 % | 1.24.0 |
|  | L2 | 46.8 % | **95.6 %** | 48.1 % | 1.28.8 |
| **openSUSE Leap 16.0** | L1 = L2 | 37.9 % | **70.1 %** | 40.6 % | 1.28.4 |
| **openSUSE Leap 16.1** | L1 = L2 | 37.9 % | **69.6 %** | 40.4 % | 1.28.8 |

¹ Ran on the code before the last two fixes of that release (SELinux backup, `audit-rules`).

- **Reverted is not always equal to Before.** `--unapply` keeps the packages the hardening
  installed (auditd, AIDE, pwquality…). They make extra rules applicable, so the score can
  end up higher or lower although the configuration is back.
- **Leap ends around 70 %** because
  many rules have no fix for openSUSE ([details](usage.md#opensuse-leap-16)).
- **Debian 12 L1 stops at 86 %** because its profile (`standard`) has only 43 rules that apply. Five ask for
  separate partitions. The sixth, `service_ntp_enabled`, is a false fail: NTP is enabled and running as
  `ntpsec`, and `ntp.service` is only an alias that the check does not follow (v1.28.7).
- **Debian 12 L2 stops at 93 %**: separate partitions, boot loader passwords, remote syslog and three
  sudo rules need a decision per site. SSG has no fix for `sysctl_kernel_modules_disabled`, and its
  fix for `pam_unix` rounds cannot run after other PAM files were edited.
- L1 and L2 use the same profile on Leap 16.
- **AlmaLinux 9 STIG with only an ed25519 admin key** ends at 95.3 % (v1.28.10): the three rules that set
  the FIPS crypto policy are left out. Up to v1.28.9 one of them was still applied and SSH refused the key.
- **The same machine with an RSA key added** gets all three rules: policy `FIPS:STIG`, 37.9 % → 96.0 %; after a reboot
  the RSA key and sudo work and ed25519 is refused, as the apply warned. A second apply changed no file in `/etc`, and
  after `--unapply` existing account lines were unchanged. The rescan reads 44.2 %: the added packages stay.
- Scores depend on the SCAP content version (0.1.82 / 0.1.83 here) and on the image.

## Only the high-severity rules

`--apply --only-severity high` at level 2, v1.26.0. The score counts only those rules.

| Distribution | Before | After |
|---|---|---|
| Ubuntu 24.04 | 71.4 % | **85.7 %** |
| Debian 13 | 75.0 % | **87.5 %** |
| Rocky Linux 9 | 81.2 % | **87.5 %** |
| openSUSE Leap 16.1 | 50.0 % | **66.7 %** |

On all four, a dry run and a second apply changed nothing, and `--unapply` restored `/etc`,
services and packages exactly.

## Dead-man switch

The timer ran out without `--confirm` and the machine reverted itself on:

| Distribution | Level |
|---|---|
| Ubuntu 22.04 | L2, after a reboot |
| Ubuntu 24.04, Rocky Linux 9, Debian 12 | L2 |
| AlmaLinux 8, AlmaLinux 10 | L1 |
| AlmaLinux 9 | L2, and STIG with fapolicyd running |
| AlmaLinux 8, 9 and 10 | STIG, after a reboot; the SELinux file context rule was removed (v1.28.9) |
| openSUSE Leap 16.0, 16.1 | L1 = L2, on a hardened and rebooted machine |
| Ubuntu 24.04, Rocky Linux 9 | L1, checkout deleted (Ubuntu: run from `/tmp`), then a reboot (v1.29.7) |

## An apply that dies

`kill -9` on the script and its children as the second remediation pass starts, then
`--unapply` (v1.29.8):

- Rocky Linux 9, a first L2 apply: enabled units, boot arguments,
  `sugroup` and the checksums of `sshd_config` and `login.defs` were as before the apply. The
  killed run had added no SELinux file context rule, so that part is covered by unit tests only.
- Ubuntu 24.04, a full L1 apply and then a killed L2 apply: enabled units, `sugroup` and the
  checksums of `sshd_config`, `login.defs` and `/etc/default/grub` were as before the first one.

## A backup query that fails

`systemctl list-unit-files`, then the package query, made to fail with a `PATH` shim (v1.29.9), on Rocky
Linux 9 and Ubuntu 24.04: the apply stopped before any change and `latest` stayed on the earlier backup.
One Ubuntu L1 apply exited 1 after its backup during this test; three more runs passed.

## CVE scan and fix

Machines with the old packages of their image, then `--fix-cve --yes`:

| Distribution | Known CVEs before | After | Notes |
|---|---|---|---|
| AlmaLinux 8 | 276 | **0** | 123 packages, counted after a reboot |
| AlmaLinux 9 | 21 | **0** | |
| AlmaLinux 10 | 251 | 207 | counted before the reboot; not repeated after it |
| Amazon Linux 2023 | 109 | **0** | `openssl`, `curl` and `libxml2` downgraded on purpose (v1.28.6) |
| openSUSE Leap 16.0, 16.1 | 252, 109 | **0** | 17 and 14 packages downgraded on purpose (v1.28.5); the same CVEs, each with the same packages, as zypper's patches |
| Ubuntu 24.04 | 27 | **0** | `curl` downgraded on purpose to check detection |

On AlmaLinux 8 and Amazon Linux 2023 the package shown for every CVE matched dnf's own list (v1.28.6).

CVE numbers depend on the day of the scan and will not repeat exactly.

## Failed steps inside `if` and `||` (v1.29.10)

Rocky Linux 9 and Ubuntu 24.04, L1 apply and unapply; `--scan` also on Debian 13 and openSUSE Leap 16.1.

- `--scan` ran all three layers on Ubuntu 24.04, Debian 13, Leap 16.1 and Rocky 9 (Lynis from EPEL).
- Rocky, `grubby` broken on purpose: `--apply` stopped before any fix; services, `sshd_config`, `login.defs`,
  grub and kernel arguments unchanged.
- Rocky, the query for added packages broken on purpose: `--unapply` exited 1 as incomplete, and
  `--unapply --from` then finished with exit 0.
- Ubuntu, the OVAL feed made unwritable: `--scan-cve` exited 1, `--scan` showed the CVE layer as skipped.
- Both ended with the same services, config files and kernel arguments as before the apply.

Not tried on a VM: a failing `rpm -qc` while restoring `.rpmsave` files (unit test only).

## An apply that dies, then one that finishes (v1.29.11)

A file added under `/etc/sysctl.d` after the second apply, then `--unapply`:

- Rocky Linux 9, first apply stopped before any fix (`grubby` broken) or killed with `kill -9` during the
  fixes: before the fix the added file was deleted in both cases, after it the file stays.
- Ubuntu 24.04, first apply killed: the file stays and the seven packages the killed run removed came back.
- Both, killed case: every package, enabled unit and config checksum from before the apply was back.

## Shells and password locks of system accounts (v1.29.12)

Two accounts added before `--apply --level 1`: one with a shell and a password, one with an empty password.
Before the fix, `--unapply` left the first with `/sbin/nologin` and a locked password (Rocky Linux 9).

After it, on Rocky Linux 9 and Ubuntu 24.04, both after a finished apply (run twice) and after one killed with
`kill -9`: the only difference in shells and password hashes from before the apply was the empty password,
which stays locked with a warning.

## Members of the `sugroup` and `shadow` groups (v1.29.13)

A test account was added to `sugroup` (and to `shadow` on Ubuntu) before `--apply --level 1`. Before the fix,
`--unapply` left both groups empty (Rocky Linux 9, Ubuntu 24.04).

After it, on both, the members in `/etc/group` and `/etc/gshadow` were as before the apply, both after a finished
apply (run twice) and after one killed with `kill -9` once the group was empty.

## Errors and leftovers of `--unapply` (v1.29.14)

Rocky Linux 9 and Ubuntu 24.04, `--apply --level 1` twice with a `--conf` profile that adds a directory to
`config_dirs`; the file in it was then edited and `--unapply` run without `--conf`.

- The file came back, on both.
- With a `systemctl` that refused to disable one enabled unit, the run ended "Revert INCOMPLETE"; the next
  `--unapply --from` completed, and the enabled units were as before the apply.
- Kernel settings the apply changed at runtime (16 keys on Ubuntu, 14 on Rocky) had their old values again.
- Ubuntu: `--unapply` killed with `kill -9` inside `update-grub`; the next run regenerated `grub.cfg`, and its
  kernel lines were as before.
- Left until reboot: on Ubuntu `apport` was not running again, so `kernel.core_pattern` stayed `core`; on Rocky
  the `nf_conntrack` module that `firewalld` loaded stayed loaded.

## Services the apply stopped (v1.29.15)

Rocky Linux 9 and Ubuntu 24.04, `--apply --level 1` twice, then `--unapply`; the running state of every enabled
unit and `kernel.core_pattern` compared with the state before the apply.

- The apply stopped `apport.service` on Ubuntu, `rpcbind.service` and `rpcbind.socket` on Rocky.
- `--unapply` started them again; no difference was left, `core_pattern` included. `apport` staying down under
  v1.29.14 is fixed.

## Results that are neither pass nor fail (v1.29.16)

Baseline `--scan-compliance` on 12 distributions (Ubuntu 22.04/24.04, Debian 12/13, Rocky 8/9/10,
AlmaLinux 8/9/10, Amazon Linux 2023, openSUSE Leap 16.1).

- Only Leap 16.1 had one: `no_shelllogin_for_systemaccounts` returns `error`. Its score went from 37.7 % to
  37.6 % (164 pass, 271 fail, 1 unverified).
- Leap 16.1 `--apply --level 1` and `--unapply`: the error is gone after the apply (69.6 %) and back after the
  unapply, shown in the `--scan` box both times.

## What stays after `--unapply`

- Packages the hardening installed, with their default files. This is deliberate.
- RHEL-family STIG: `$tuned_params` is dropped from the boot line, because `tuned` was removed and
  reinstalled. It returns when a tuned profile that sets kernel options is selected.
- openSUSE: `grub.cfg` is generated again, without the hardening options.
- Ubuntu 22.04: `chrony` stays masked until the package is reinstalled.

## Not tested

- **RHEL 8, 9 and 10:** no subscription image; the profiles share their code with Rocky and AlmaLinux.
- Desktop installs (GDM), physical machines.
