## [unreleased]

### 🚀 Features

- *(scan)* Fit the posture scan on one console screen ([a69b948](https://github.com/murat-akpinar/hardenix/commit/a69b9480826c65dd7caa71f2c76246f2223c7d03))
hardenix is often read on the machine's own console, where there is no scrollback. `--scan` printed 183 lines — roughly eight screens on a 24-row terminal — and the operator could not page back through them.
- *(fix-cve)* Say when a patched kernel is not live yet ([a688793](https://github.com/murat-akpinar/hardenix/commit/a6887936a502d7ffaac8fc7b3339185d3e822898))
On the Rocky 9.8 VM --fix-cve patched 156 packages and reported success, but --scan-cve still listed 93 CVEs afterwards, which reads like the patching failed. It had not: `dnf check-update --security` was clean and the box was simply still running kernel 687.10.1 while 687.39.1 sat installed. The count was right; the message was missing.
- Add --keep, --refresh-feed and a profile/distro mismatch warning ([9ea084f](https://github.com/murat-akpinar/hardenix/commit/9ea084fe02487957c0654a7f67c9e8059de01436))
The three gaps the full-feature sweep turned up, each verified on both VMs.
- Tier the help output so --help fits one screen ([a841ca9](https://github.com/murat-akpinar/hardenix/commit/a841ca90a8175abeff092f62ca4c6d13179ee07a))
23 flags on one screen was the same overwhelm problem as a 180-line scan: --help printed 44 rows plus the banner, two screens on a 24-row console with no scrollback. A usage error was worse — it dumped the whole help below the error, pushing the one line the operator actually needed off the top.
- *(scan)* Report every engine up front and break failures down by severity ([78b45f3](https://github.com/murat-akpinar/hardenix/commit/78b45f3eb103f9ad6d6f4dcf0f40d5a22adade91))
Two gaps the VM sweep surfaced.
- Warn before SSH lockout and size the posture box to the terminal ([a4662a8](https://github.com/murat-akpinar/hardenix/commit/a4662a8d5624e1b896a4c4f7605ecb2622539a2f))
Two things a remote operator could not see.
- *(scan)* Lay the failing rules out in severity columns on a wide terminal ([4642eb1](https://github.com/murat-akpinar/hardenix/commit/4642eb145084aede20d02939ae9d491268ce34d0))
One column per severity, each headed with its own count and carrying its own "… +N more", so the box height stops following whichever severity dominates — medium is routinely 75% of every failure, and a flat list spends all its rows there before reaching anything else.
- Add --last, move reports to a fixed path, add --with-epel ([96de285](https://github.com/murat-akpinar/hardenix/commit/96de28508ffbc6b270fa6fe1b539cb7b8c68ceb3))
--scan always re-scanned, so seeing the previous result again cost a full run: 60 s on Ubuntu, minutes on Rocky. --last reprints the last posture box from disk in 0.02 s and runs no scan at all.
- *(scan-cve)* List fixing advisories first and flag packages the feed cannot cover ([3bbdab6](https://github.com/murat-akpinar/hardenix/commit/3bbdab66f621604c9345757b0f0944c1f5ff05e8))
On a live Ubuntu 24.04 GitLab server --scan-cve found 1427 CVEs in 42 USNs, 1302 of them in three kernel advisories: all 40 rows of the CVE list were kernel CVEs and OpenSSH, sudo, curl and Bind were hidden in "+1387 more".
- *(scan-cve)* Report whether automatic security updates actually run ([cdbb41e](https://github.com/murat-akpinar/hardenix/commit/cdbb41e7b11999dff3033597e158124fd6675aa1))
A live Ubuntu server had APT::Periodic::Unattended-Upgrade "1" and an enabled apt-daily-upgrade.timer, yet its unattended-upgrades stamp was 199 days old and 80 security updates were pending. "Enabled" in config said nothing.
- *(fix-cve)* Name the running and the incoming kernel before installing ([a40635f](https://github.com/murat-akpinar/hardenix/commit/a40635fdb97936419a7a00375f384f208bfc85b0))
--fix-cve prints the full package list capped at 40 rows, so a kernel update was easy to miss although it is the one change that needs a reboot. It now prints "Running kernel" (uname -r) and "Kernel update" (linux-image-<ver> on apt, kernel-<ver> on dnf) before the confirmation.
- Add --version and stop capping the full cve list at 40 rows ([e9f6fda](https://github.com/murat-akpinar/hardenix/commit/e9f6fdaafe0d17965165a1e2b0a7bb97db6dc9b3))
- --version prints SCRIPT_VERSION alone on one line and exits 0, before the   banner and the root check, so deploy tooling can read it (the todo.md P0   item the web UI plan depends on). - cve_list_budget() documents 0 as unlimited for a pipe and --full, but both   CVE summaries fell back to 40 rows; they now print every CVE.
- *(scan)* Kill hung oscap runs after --timeout minutes ([0d64a16](https://github.com/murat-akpinar/hardenix/commit/0d64a163b732efa68dd69bc81dc7df80726f87de))
OpenSCAP 1.3.9 can deadlock in its probe layer and swallow SIGTERM, which left --scan hanging forever under cron. Every oscap eval now runs under coreutils timeout (-k 30). On expiry the script exits 1 with a phase-specific message; mid-apply it states whether the box is unchanged, partially hardened or fully applied, and still arms a requested --deadman.
- *(apply)* Add pre-flight checks and --unapply --from ([2f93096](https://github.com/murat-akpinar/hardenix/commit/2f930966f3629c7fdbab7e68e17f30fcc20eb383))
--apply now refuses to start, with the system unchanged, when the backup location lacks space, /etc or the backup dir is not writable, or another process holds the package manager; a missing default route only warns. The package-lock check is fatal for --fix-cve and --install*, but only a warning for --unapply/--uninstall so the unattended dead-man revert can still restore configs.
- *(scan)* Write a per-run log to /var/log/hardenix ([05dc087](https://github.com/murat-akpinar/hardenix/commit/05dc087380b781e0e24cc590e2c5e522139e57bb))
Every root run appends its status lines, confirm() answers, result counts and exit code, colour-stripped and timestamped, to /var/log/hardenix/run-<ts>-<pid>.log (0700 dir, 0600 files, newest 100 kept). Stdout is deliberately not tee'd so TTY detection is unchanged. Failing to open the log never fails the run.
- *(scan)* Prune old reports, newest 30 of each kind or --keep N ([b921bb9](https://github.com/murat-akpinar/hardenix/commit/b921bb9adba531e199c9184c816cc660b979af6b))
- *(apply)* Warn before the baseline turns firewalld on ([b172434](https://github.com/murat-akpinar/hardenix/commit/b1724344e7d6dfa937c258ef61cce23f0d067629))
- *(scan)* Add --diff to list the rules an apply fixed or broke ([1b61a94](https://github.com/murat-akpinar/hardenix/commit/1b61a94bc1e3f6fe59cacc49b9ca485b3f31d79c))
Compares the before and after scans stored in the latest backup, regressions first. Read-only; a missing, empty or unparsable result exits 1.
- *(scan)* Append score, cve count and lynis index to history.jsonl ([796c59f](https://github.com/murat-akpinar/hardenix/commit/796c59fc5ca79addfe3e2461ad670d674e693310))
One JSON line per --scan, --scan-compliance, --scan-cve and --scan-lynis run, in the report directory. A number that was not measured is null, never 0. A failed append warns and keeps the exit code of the scan.
- *(scan-cve)* Add --fail-on to exit 2 on severe pending cves ([a3b660f](https://github.com/murat-akpinar/hardenix/commit/a3b660f4baad414b89a46f47358287cc2cf63d85))
A severity word instead of a CVSS number, because dnf updateinfo gives nothing else. A failed or incomplete CVE scan exits 1, also inside --scan. CVEs without a known severity are reported in a warning and not counted.
- *(scan)* Add --schedule and --unschedule for a recurring systemd scan ([7a2dd48](https://github.com/murat-akpinar/hardenix/commit/7a2dd48ad8db08c7d7cfb4724d60e2d86619832c))
- *(scan-cve)* Name packages from outside the distro on dnf systems ([a646560](https://github.com/murat-akpinar/hardenix/commit/a646560a888d80ae0a22fdb46ac45cb498b40223))
- *(apply)* Add the DISA STIG baseline as --level stig ([1e5b6c7](https://github.com/murat-akpinar/hardenix/commit/1e5b6c7317a1a1792ec2847d1c87e932735e2923))
- *(profiles)* Add Debian 13 and RHEL, Rocky and AlmaLinux 10 ([259d3c2](https://github.com/murat-akpinar/hardenix/commit/259d3c2931988dc24565b6278d1376ca7506f6f1))
Debian 13 uses the CIS benchmark, which SSG now has for it. The EL10 profiles also support --level stig.
- *(profiles)* Add RHEL, Rocky and AlmaLinux 8 and Amazon Linux 2023 ([517e62f](https://github.com/murat-akpinar/hardenix/commit/517e62fef74d4e9438d892fc52531a7d551b055c))
EL8 also supports --level stig. --install now pulls in python3, which EL8 does not ship by default.
- *(profiles)* Replace openSUSE Leap 15 with Leap 16.0 and 16.1 ([4bae075](https://github.com/murat-akpinar/hardenix/commit/4bae075fed194464758d53e43e926164c7f3dc52))
Leap 15 is end of life and its profile IDs no longer exist in SSG. Leap 16 has a single SSG baseline, used for both levels; rules whose fix removes sudo, blocks USB keyboards, stops auditd or kills the apply are excluded.
- *(apply)* Add --only-severity high to apply only the high-severity rules ([9d24c58](https://github.com/murat-akpinar/hardenix/commit/9d24c5839bb9065e9b0532753b8e4ea83d059bbd))
Every other rule the profile selects goes into the exclusions, so the sudo, SSH and firewalld checks know what will not run.
- *(install)* Add --auto-updates to install security updates every day ([5e2ec67](https://github.com/murat-akpinar/hardenix/commit/5e2ec67ceb6ebbfc6938693133c974b9e96e442b))
apt uses unattended-upgrades; dnf and zypper get hardenix-updates.timer. Also stop --fix-cve and --scan-cve from reading an unreachable dnf repo as "up to date" or 0 CVEs where skip_if_unavailable is on (Amazon Linux).
- *(apply)* Support --apply on Ubuntu 22.04 ([8ab72bf](https://github.com/murat-akpinar/hardenix/commit/8ab72bf3344b91876d53b1d66a281b4133b5046b))
OpenSCAP 1.2.17 remediates current SSG content correctly, so the 1.3 requirement is gone. --unapply now also removes /etc/inet-filter.rules on 22.04.

### 🐛 Bug Fixes

- Repair defects found in a full script review ([294e1cf](https://github.com/murat-akpinar/hardenix/commit/294e1cfda8c251dbef3bc5870e836d4abccee4a6))
Eleven defects, each reproduced and re-verified on the Ubuntu 24.04.4 and Rocky 9.8 test VMs.
- *(profiles)* Back up every path the remediation writes ([1834aac](https://github.com/murat-akpinar/hardenix/commit/1834aacf4ca067e0b285ef604568a6285be07bf4))
--unapply deletes and restores only what backup.config_dirs covers, so anything the hardening wrote outside that list simply stayed applied. Only ubuntu-24.04.yml had the extended list; the other eight profiles still carried the original ~12 paths.
- Make every command the tool prints actually runnable ([7a2c043](https://github.com/murat-akpinar/hardenix/commit/7a2c043cc10af3f49818224a6ad6a3b651a986a6))
"Retry later with: sudo linuxharden.sh --install-lynis" never worked — the tool is not on $PATH. basename "$0" yields a bare linuxharden.sh whatever the invocation (measured: bash t.sh, ./t.sh and bash /tmp/t.sh all give "t.sh"), so every printed recovery command failed with command not found. It was used in 11 places, and inconsistently: one said "sudo bash", the other ten did not.
- *(scan-cve)* Count debian/suse oval definitions and harden the cve layer ([53516b9](https://github.com/murat-akpinar/hardenix/commit/53516b9c972a213b71ccc9793553575cfdf0a7e4))
- --scan-cve summary counted only class="patch" definitions (Ubuntu USN);   Debian and SUSE use class="vulnerability" and always reported 0 CVEs.   Debian carries the CVE only as <reference source="CVE">; SUSE's   Important/Moderate fold into High/Medium so the posture box counts them. - --fix-cve on apt lists updates via a dist-upgrade simulation; upgrade keeps   the new kernel ABI package back, so kernel fixes were never offered. - zypper exit 102/103 are informational, not failures; 103 re-runs the patch. - dnf: a failed updateinfo query is an error, not an empty "0 CVEs" report. - OVAL feed download is HTTPS-only and a broken decompress is never cached.
- *(fix-cve)* Install security fixes that -updates has since superseded ([36961c7](https://github.com/murat-akpinar/hardenix/commit/36961c7c4925963cb3dddd4b95859394b52b230e))
On a clean Ubuntu 24.04 VM --fix-cve left glib2.0 (9 CVEs) and sqlite3 unpatched. The fixes sit in noble-security (glib 2.80.0-6ubuntu3.9), but noble-updates carries a newer 3.10, so apt's candidate comes from -updates only and its Inst line never says "security": the package was skipped.
- *(scan-cve)* Warn when automatic updates run on stale package lists ([083f541](https://github.com/murat-akpinar/hardenix/commit/083f5415e3f362c7f3920ceb72cd037f1e5ae881))
On a VM that is up only minutes per boot, unattended-upgrades ran and reported success, yet installed nothing: apt-daily.timer (12 h random delay, re-rolled at every boot by the first NTP sync) never fired, so the package lists were two months old. Refreshing the lists made the same run install everything, kernel included.
- *(scan-cve)* Refuse cve modes when the profile targets another distro ([b0cd40a](https://github.com/murat-akpinar/hardenix/commit/b0cd40a112a5d22863b359349751895591334575))
- *(unapply)* Restore service enable state ([27597a9](https://github.com/murat-akpinar/hardenix/commit/27597a9be9cde0e650fdcb7ea18bb56dbdb5dea3))
Backups recorded services with `systemctl list-units --state=enabled`, which matches the active state and is always empty, so --unapply never restored service state. Use list-unit-files instead, and record the enabled set again right after remediation: --unapply now disables only what the remediation enabled, never a service enabled after the apply. Backups taken before this release carry no service state.
- *(scan)* Refuse a symlinked or foreign-owned run log directory ([447fd03](https://github.com/murat-akpinar/hardenix/commit/447fd032fb2502202e10ff3829e0473beecdbaee))
/var/log is group-writable on Ubuntu (root:syslog 0775), so a member of syslog could pre-plant /var/log/hardenix as a symlink and redirect root's log writes. Skip logging unless the directory is a real root-owned dir, create the file with noclobber, and prune only regular files.
- *(scan)* Write the run log through one exclusively opened descriptor ([a6d2e68](https://github.com/murat-akpinar/hardenix/commit/a6d2e685ac6ffe536e3b6f44a7c1a2c3ce0cceb4))
The previous hardening still re-resolved the log path on every append and chmod'ed the directory after checking it, so swapping /var/log/hardenix for a symlink after the check could redirect root's appends or chmod another directory. Create the directory with mkdir -m 700 (no chmod), accept an existing one only if root-owned and not group/other-writable, open the file once with noclobber (O_EXCL) and write only to that descriptor.
- *(scan)* Move the run log to /var/lib/linuxharden/logs ([4412a41](https://github.com/murat-akpinar/hardenix/commit/4412a4187337ff9e75c3b46d731493df612a99bf))
/var/log is root:syslog 0775 on Ubuntu, and no path check inside a directory another user can write to is race-free: bash noclobber still opens an existing non-regular target, so a swapped-in symlink to a block device could be written as root. Every directory above /var/lib/linuxharden/logs is root's, which removes the race instead of narrowing it; the symlink and ownership checks go away with it.
- Stop pipefail from turning a grep -q match into a miss ([a2675c6](https://github.com/murat-akpinar/hardenix/commit/a2675c624f2b4991e756e2d2c6dc1558133bc029))
- *(unapply)* Do not write through authselect symlinks while restoring ([8e2fc6b](https://github.com/murat-akpinar/hardenix/commit/8e2fc6b888e22161dc964f4c079c2f6fba3e2d3b))
Apply can turn /etc/pam.d files and /etc/nsswitch.conf into authselect links. The restore wrote through them and then removed their targets, leaving PAM dangling and every login refused. Replace the destination instead, and back up nsswitch.conf.
- *(unapply)* Restore the original state in full and report failures ([ea19e2d](https://github.com/murat-akpinar/hardenix/commit/ea19e2d8166f5c541eb2b75375e840ac9d5f1d1e))
- keep `latest` on the unhardened backup when applying again, so a plain   --unapply reverts every apply and --keep never prunes the original - remove files, unit masks and dangling links the hardening created - restore password aging (min/max/warn/inactive), never hashes or expiry - exit 1 with "Revert INCOMPLETE" when configs, password aging or packages   could not be restored - compare package and service lists independently of the locale
- Keep backups root-only and refuse --dry-run outside --apply ([96ff5e8](https://github.com/murat-akpinar/hardenix/commit/96ff5e83f11468323386c4741b7cd9fb9fe3798e))
Backup directories were 0755 with a 0644 archive holding the SSH host private keys and sudoers, so any local user could read them. They are now 0700, and existing ones are tightened on every run.
- *(unapply)* Keep files added after the apply ([a085002](https://github.com/murat-akpinar/hardenix/commit/a08500210eb2a6a3bc7224d8b09c62fd2efdaf87))
- *(apply)* Arm the dead-man switch before remediation ([e78be29](https://github.com/murat-akpinar/hardenix/commit/e78be2992d7eb964ef9e4bd6cd24e6255798492f))
The switch was armed only after a finished apply, as a transient timer: an SSH drop during remediation left no revert, a reboot lost it, and every daemon-reload restarted its countdown.
- *(scan-cve)* Do not report up to date when the package manager fails ([461bdcf](https://github.com/murat-akpinar/hardenix/commit/461bdcfd0fbe7625ffc4702e1699c73d571cf512))
- *(apply)* Stop when oscap fails instead of reporting success ([d41ee9c](https://github.com/murat-akpinar/hardenix/commit/d41ee9c5c7e7c8f3e78960a7e1f7734d99cd6288))
- *(apply)* Run remediation twice so one apply converges ([9c3d5f3](https://github.com/murat-akpinar/hardenix/commit/9c3d5f3e78f2e170665c86cb0113612fc5891940))
- *(apply)* Finish the run when the ssh session drops ([f375768](https://github.com/murat-akpinar/hardenix/commit/f375768150e8009fcf2e8487f68406c7806405d7))
- *(apply)* Do not hang when a run fails after the relay starts ([dd385a7](https://github.com/murat-akpinar/hardenix/commit/dd385a77b086e02359aaff577fe08100cc6bfe16))
- *(apply)* Ask before the arch path changes anything and arm --deadman there ([28aeb53](https://github.com/murat-akpinar/hardenix/commit/28aeb53fa57deb565f9041b5dcae974fef774ae1))
- *(unapply)* Keep files added after an arch apply ([bb14129](https://github.com/murat-akpinar/hardenix/commit/bb141290e88c41fe5b044d49b0ba890472530334))
- *(apply)* Stop oscap when the run is interrupted ([200a8cc](https://github.com/murat-akpinar/hardenix/commit/200a8ccf58e37a0538a8c4d27e37fadc9b82b45d))
- *(unapply)* Finish an interrupted dpkg run before reinstalling ([456efcd](https://github.com/murat-akpinar/hardenix/commit/456efcdd884c9fcbdd422a7f459fa08204ef07ee))
- *(apply)* Revert the dead-man switch with the profile that was applied ([a71f747](https://github.com/murat-akpinar/hardenix/commit/a71f74723414d974c41b164b249ef0db81cc777b))
- *(install)* Verify the ssg download and keep it on https ([5dbc28c](https://github.com/murat-akpinar/hardenix/commit/5dbc28c5341f3dc887fb5a8691d6d7428d028ceb))
- *(scan-cve)* Keep the feed download on https without curl ([9ab400c](https://github.com/murat-akpinar/hardenix/commit/9ab400ccb7db11ba79a4c4d6f0ae80df3949306f))
- *(apply)* Fail when a prompt gets no answer ([5812511](https://github.com/murat-akpinar/hardenix/commit/5812511f02d2e613467acf1560fc7d2c842c629f))
- *(apply)* Protect more running services from removal ([7b961dc](https://github.com/murat-akpinar/hardenix/commit/7b961dc6220f4615ae32a8cd5932b4771be0d4f1))
- *(unapply)* Restore log and init file permissions ([c640a5a](https://github.com/murat-akpinar/hardenix/commit/c640a5a1c0f0b86348c0269fbad5bfd1b6a98920))
- *(unapply)* Restore sysv rc links ([910cdd9](https://github.com/murat-akpinar/hardenix/commit/910cdd9907a953ce414dc787b3c0982e8e423ac3))
- *(unapply)* Reinstall only the packages the apply removed ([1b1a3e9](https://github.com/murat-akpinar/hardenix/commit/1b1a3e9ec2a706225e1d3017619ded077b067298))
- *(scan-cve)* Stop listing installed updates as pending in --fix-cve ([4d671ca](https://github.com/murat-akpinar/hardenix/commit/4d671caef3402d1a442f28d43634d3c4240ebc47))
- *(scan)* Strip control characters from outside text before printing ([f69df67](https://github.com/murat-akpinar/hardenix/commit/f69df67f7c6e4f6042f6f2e380c27ce4d3e7b18e))
- *(profiles)* One fedora profile for every release ([4356aa6](https://github.com/murat-akpinar/hardenix/commit/4356aa68e54c26767fd7a94311aa811c4584606b))
- *(unapply)* Restore grub arguments and sugroup, keep an enabled ufw ([d8e68c7](https://github.com/murat-akpinar/hardenix/commit/d8e68c7d96f3c3325243ae89e42c20f786ce3852))
- *(scan-cve)* Read cves from dnf5 advisories instead of reporting 0 ([bcd0c9c](https://github.com/murat-akpinar/hardenix/commit/bcd0c9c69cd6f69e6714bf2a7a826427d0d96678))
dnf5 takes "cves" for an advisory name, and Fedora tags no reference as a CVE, so --with-cve is empty too. Collect the ids from the advisory JSON, fail on unrecognised output, and let --fail-on work on dnf5.
- *(scan-cve)* List pending security updates on dnf5 in --fix-cve ([6e9327c](https://github.com/murat-akpinar/hardenix/commit/6e9327c3854ecbcd931badf3aad69fde03196355))
dnf5 reads "security" as an advisory name, so --fix-cve listed nothing and reported the system as up to date. Read the JSON advisory list instead and fail on an empty or unknown one. A repository dnf5 would skip now counts as a failed refresh.
- *(apply)* Keep a way to become root after level 2, count debian cves ([ced7afa](https://github.com/murat-akpinar/hardenix/commit/ced7afa758929d30d7526cd9216d567f9c50c238))
- level 2 comments out NOPASSWD sudoers entries; when nobody could become   root afterwards the rule is excluded, otherwise the accounts are named - debian: exclude the rules that make sudo unusable (mode 4110, noexec) - debian: match the feed by source package version instead of oscap, which   reported 0 cves with security updates pending - unapply also disables timers and sockets the hardening enabled - lynis no longer makes a scan write to /etc/lvm - say that a killed oscap may have run out of memory - dnf4: no false reboot notice when the kernel package is absent
- *(unapply)* Save current configs first and refuse when nothing is hardened ([1318758](https://github.com/murat-akpinar/hardenix/commit/1318758af878e9d5152bf379a64ee0c8f6a0f94a))
- *(unapply)* Restore pam-auth-update state so the next apply enforces pam rules ([b25987e](https://github.com/murat-akpinar/hardenix/commit/b25987e07bb702e4b53053c8c3148f3d98578d9f))
Restoring /etc/pam.d alone left /var/lib/pam and the cac_* profiles behind. pam-auth-update then took the missing lines for a local edit, and a second apply on Ubuntu stayed at 93.2 % without faillock and pwquality.
- *(unapply)* Keep unchanged config files of packages that stay installed ([0dcb1e6](https://github.com/murat-akpinar/hardenix/commit/0dcb1e6886d6199c17457dcbd2dfbff80bf1612e))
- *(unapply)* Remove hardening files from directories the apply created ([5ac43e3](https://github.com/murat-akpinar/hardenix/commit/5ac43e33a878bcdb3cde81db3c415f038516dae1))
- *(unapply)* Restore packaged config files of packages the apply added ([1009d93](https://github.com/murat-akpinar/hardenix/commit/1009d936bd84171f22eb4323d39bc545eed8c189))
- *(unapply)* Restore packaged config files on dnf systems too ([f7c555c](https://github.com/murat-akpinar/hardenix/commit/f7c555c7e89d7a62f7284acc95bdd12055a92dab))
- *(apply)* Stop rewriting inet-filter.rules when ufw is active ([b745067](https://github.com/murat-akpinar/hardenix/commit/b745067fdb7d24eb338451f0bc7d0e38bea7e0f7))
- *(scan)* Accept spaces in --report-dir ([9534768](https://github.com/murat-akpinar/hardenix/commit/9534768cc0e0570b925011df4992d4840901e022))
- *(unapply)* Keep the AppArmor local files of added packages ([9a492bd](https://github.com/murat-akpinar/hardenix/commit/9a492bd2d2bf58e0750d27285d694392cd8c96e8))
- *(install)* Unpack only the needed file from the SSG release ([dba549a](https://github.com/murat-akpinar/hardenix/commit/dba549adc8b4ef44b47850d3b24a4fc40f240f67))
The whole release is 2.7 GB unpacked. Where /tmp is in RAM, the default since Debian 13, a 2 GB machine ran out of space and --install failed.
- *(unapply)* Restore boot file modes, packaged sysctl files and EL10 configs ([ddcb701](https://github.com/murat-akpinar/hardenix/commit/ddcb7019fcf0d77d5b70a308cf30322aa10bdbe8))
- /boot: System.map, grub.cfg and grubenv stayed at mode 600 - Debian and Ubuntu: the remediation comments out lines in   /usr/lib/sysctl.d, which was not in the backup - rpm 4.19: rpm2archive writes to stdout, so the packaged config files   could not be put back and --unapply ended incomplete
- *(unapply)* Restore edited config files of packages the hardening removed ([f03643f](https://github.com/murat-akpinar/hardenix/commit/f03643f92e9eb33e019c0cfe66318224031c810c))
rpm keeps an edited config file of a removed package as <file>.rpmsave and the reinstall brings the shipped one, so settings outside backup.config_dirs were lost: the STIG baseline removes tuned, and the chosen tuned profile was gone.
- *(scan-cve)* Count advisories, not their references, on dnf4 ([3bef9e9](https://github.com/murat-akpinar/hardenix/commit/3bef9e9201f9faeb9cdb425833aa7996b7eeb51a))
dnf4's CVE list prints the references of an advisory instead of its name, so the summary showed 0 advisories on Amazon Linux and twice the number on Rocky. Count them from updateinfo list --security; a failure of that query fails the scan.
- *(install)* Stop before the SSG download when only the distro package has the file ([3a6625e](https://github.com/murat-akpinar/hardenix/commit/3a6625ed9efb1998105ddec63a41744323afa322))
Rocky 8/9/10 and AlmaLinux 8/10 datastreams are not in the upstream release. Name the reinstall command instead, also in the missing-content hint of a scan.
- *(scan-cve)* Warn when the last dnf-automatic run failed or its timer is stopped ([9d3c458](https://github.com/murat-akpinar/hardenix/commit/9d3c458d8e56bafd0af706dcb8cb9cd377142661))
LastTriggerUSec is when the run started, so a run that failed every night was reported as on. apply_updates = on was also read as off on dnf4.
- *(scan-cve)* Warn when the last unattended-upgrades run failed or its timer is stopped ([f7812ac](https://github.com/murat-akpinar/hardenix/commit/f7812ac9e9fef9b5881bd05343eeb3569fe57f18))
unattended-upgrades-stamp is written after a failed install too, so a run that failed every night was reported as on. Compare it with upgrade-stamp, which apt.systemd.daily writes on success only.
- *(scan)* Read numeric options with a leading zero as decimal ([dc32444](https://github.com/murat-akpinar/hardenix/commit/dc32444374cbc70b3eb47021af8ec3e87a5ed020))
Bash took --min-score 08 or 090 as invalid octal and the gate passed at any score; --keep 010 kept 8 backups. --min-score above 100 is now rejected.
- *(install)* Make --install and scans work on Ubuntu 22.04 and minimal Ubuntu ([00ea023](https://github.com/murat-akpinar/hardenix/commit/00ea0230abed3dc9d2e9d634295184aa52847d22))
The 22.04 profile named openscap-utils, a package 22.04 does not have, and its oscap 1.2.17 was rejected. Scans now run with it; --apply still needs 1.3+.
- *(unapply)* Restore every config file the remediation writes ([30fa4ee](https://github.com/murat-akpinar/hardenix/commit/30fa4ee449b28eab54e6dc71865e79ecacc2ed29))
Compare each profile's SSG fixes with its backup list and add what was missing, postfix main.cf above all. Paths that are only tightened go to perms.jsonl. Exclude the rules that delete Kerberos keytabs and that send root's mail to a placeholder address. Keep the postfix, AIDE and ufw config an install script wrote when the apply added the package.
- *(unapply)* Keep the defaults file of an exim4 the apply installed ([5a7bd83](https://github.com/murat-akpinar/hardenix/commit/5a7bd835eb0daaab043ceca0268f9208632428cf))
- *(scan-cve)* Keep --fix-cve alive when more than 40 packages are pending ([03cd087](https://github.com/murat-akpinar/hardenix/commit/03cd08712fff1778ca6e3c384ebc10a04e52045e))
- *(apply)* Install audit-rules so the audit rules apply on AlmaLinux 10 ([8d9e5c7](https://github.com/murat-akpinar/hardenix/commit/8d9e5c72c6c84f90f690d1bf61bb27d1187dfeaf))
- *(unapply)* Never restore the SELinux policy store, which froze Fedora at boot ([7b97be2](https://github.com/murat-akpinar/hardenix/commit/7b97be2fbde5ee39db12c2d9a8f905f622543121))
- *(unapply)* Restore the mode and owner of /etc/shadow on openSUSE Leap ([3eac063](https://github.com/murat-akpinar/hardenix/commit/3eac0638690cd582875cf7f197dabb5e585954ab))
- *(scan-cve)* Count only real advisories on Debian and openSUSE Leap ([872ed06](https://github.com/murat-akpinar/hardenix/commit/872ed06e6a685749137f2f9a0ff9ae46581fe7e6))
- *(scan-cve)* Show the affected package of each CVE on openSUSE Leap ([8711657](https://github.com/murat-akpinar/hardenix/commit/8711657fd5bf164c730134c5b6a45c50b6604ff9))
- *(scan-cve)* Show the affected package of each CVE on dnf systems ([0f64cf5](https://github.com/murat-akpinar/hardenix/commit/0f64cf5276b27062041b0fb319179a3ca09e0ae7))
- *(profiles)* Leave requiretty out of debian 12 level 2 ([c2e9dc5](https://github.com/murat-akpinar/hardenix/commit/c2e9dc5cca2d1d05342577cf9baeebdc64c70804))
- *(apply)* Never remediate rpm_verify rules and back up /usr/lib files ([7d03aa4](https://github.com/murat-akpinar/hardenix/commit/7d03aa40a6aa3b0dbc4730d2ab518e100fd6df06))
SSG fixes those rules with dnf reinstall or rpm --restore. In the second remediation pass that reverted the sysctl and banner fixes of the first one. The scans still report the rules.
- *(unapply)* Remove selinux file context rules the apply added ([f30f4f8](https://github.com/murat-akpinar/hardenix/commit/f30f4f8b0ef99e5d7a411e0c2124cfbe51af5074))
- *(apply)* Exclude every fips crypto policy rule when only ed25519 keys exist ([d245c24](https://github.com/murat-akpinar/hardenix/commit/d245c248ff16219297f8ebcedd0a54cef67b5afb))
- *(apply)* Keep password aging from shutting out an admin with an old password ([9caa865](https://github.com/murat-akpinar/hardenix/commit/9caa865e40b56a5f11ea6d6a88e6d6aefcc0a556))
The existing-account rules expire such a password at once, so an SSH key login runs no command. They are now excluded when root or a sudo account is affected.
- *(apply)* Warn about the ssh lockout under sudo ([f04b58e](https://github.com/murat-akpinar/hardenix/commit/f04b58ec48abb41db873072f7adf04567d6a2000))
sudo drops SSH_CONNECTION, so the warning never showed. It no longer asks whether the session is SSH, and it counts admins by sudo rights rather than the sudo/wheel group, which missed grants from sudoers.d.
- *(apply)* Require one account that can both log in and use sudo ([bfa0cc7](https://github.com/murat-akpinar/hardenix/commit/bfa0cc741558228b39e615d1869bc4be0dd8174f))
- *(apply)* Keep su open when it is the only way to root ([77bb3e4](https://github.com/murat-akpinar/hardenix/commit/77bb3e4f3e79a1ab466d5448c9d60c7f104f1186))
- *(apply)* Read sshd's key files and say which logins the lockout checks miss ([a0e1893](https://github.com/murat-akpinar/hardenix/commit/a0e18936c46140c30b18ea8571b88b7ecd3c137f))
- *(unapply)* Keep later files when a repeated apply died midway ([ae7a20b](https://github.com/murat-akpinar/hardenix/commit/ae7a20b452dc2220ab4ef120ec326dc93e0b31bf))
- *(apply)* Run the dead-man revert from a root-only copy ([1c25cac](https://github.com/murat-akpinar/hardenix/commit/1c25cacedff1a21bd4b3790bd8f42c721c7d8b48))
- *(unapply)* Undo the services and settings of an apply that died ([30ea008](https://github.com/murat-akpinar/hardenix/commit/30ea0083b73ab946df4b76027b1801355007142e))
- *(backup)* Stop the apply when the service or package list cannot be read ([c254a00](https://github.com/murat-akpinar/hardenix/commit/c254a0087a8430afdfa2ca0fb8abd6cbd752d0d8))
- *(scan)* Stop on failed steps that set -e could not catch ([f706b52](https://github.com/murat-akpinar/hardenix/commit/f706b527bde0693deb19375207e5a980e81796ce))
- *(unapply)* Keep files added after an apply that stopped early or died ([db41b25](https://github.com/murat-akpinar/hardenix/commit/db41b25a4a9efadf66f4e9fab279b70d1b83ea76))
- *(unapply)* Restore shells and password locks of system accounts ([13c6a42](https://github.com/murat-akpinar/hardenix/commit/13c6a42336c719c3945432957a8dfbecd67f1e84))
- *(unapply)* Restore emptied sugroup and shadow group members ([5b1ab28](https://github.com/murat-akpinar/hardenix/commit/5b1ab28d7fd6426de3350af3b87be4c9941e7505))
- *(unapply)* Report failed restore steps and undo what a reload leaves live ([e70f854](https://github.com/murat-akpinar/hardenix/commit/e70f8543bb13abda696208d8da4b131d19c7e489))
- *(unapply)* Start the services the apply stopped ([fb06d1a](https://github.com/murat-akpinar/hardenix/commit/fb06d1a6a62db2d474017d5edfa142935987c1da))
- *(scan)* Count error and unrecognized results against the score ([9b785e7](https://github.com/murat-akpinar/hardenix/commit/9b785e782a18750332757464c53a4edc057c6cad))

### 🚜 Refactor

- *(profiles)* [**breaking**] Remove the arch linux fallback ([6e40d35](https://github.com/murat-akpinar/hardenix/commit/6e40d3527a3a7867bc4221220ef8a86d4f210328))
Arch has no SSG content, and the fallback was never run on a real machine. An unknown packages.manager is now refused instead of doing nothing.
- *(profiles)* [**breaking**] Remove fedora and dnf5 support ([ab686e3](https://github.com/murat-akpinar/hardenix/commit/ab686e374cb133accf7961b2423b266b781a34e2))
Fedora is rarely run as a server. dnf5 was only there, and answers the security queries differently, so the script now refuses it.

### 📚 Documentation

- Add v1.2.0 lynis validation results to test sections ([7adabb0](https://github.com/murat-akpinar/hardenix/commit/7adabb00b5e0abad1eddc46f2fc2d53500c9f8ac))
- Merge the todo/ plans into a single todo.md ([ffbb515](https://github.com/murat-akpinar/hardenix/commit/ffbb515f0999133d3e2edbb2ccbfc5c1fb044b8a))
The four files under todo/ carried three problems: a finished plan taking up 817 lines of step-by-step instructions, a roadmap that marked FAZ 2 complete when five of its six items were never implemented, and a test procedure split away from the plan whose gates it defines.
- Rewrite CLAUDE.md as the in-repo rulebook ([ced1b38](https://github.com/murat-akpinar/hardenix/commit/ced1b389febf6a080ccf3ce0c8893fac30b8ee92))
CLAUDE.md pointed at four rulebooks under .rules/ that do not exist in the repository - the directory was gitignored, so the rules had no history and no presence on a fresh checkout. The rules now live in CLAUDE.md itself.
- Document exit codes, backup verification and profile lookup ([1ed568a](https://github.com/murat-akpinar/hardenix/commit/1ed568af880c88065c4e774286080cd77f531272))
- Both READMEs gain an exit-code table: usage errors are now 1, the --min-score   gate is 2, and --apply is 0 with or without --deadman. - Record that create_backup() verifies the archive before the first mutation and   that the optional --scan layers degrade instead of aborting. - Describe the three-candidate profile lookup and why rolling releases need the   bare <id>.yml form. - Correct the pipeline diagram: detect_distro(), not banner(), prints the applied   level. - Replace the YOUR_GITHUB_USER placeholder, fix the distro badge (9, not 8), and   drop exclusions.users from the sample profile — parse_conf() never read it.
- Document --full and the one-screen posture output ([f4c3a5b](https://github.com/murat-akpinar/hardenix/commit/f4c3a5b59505d49ae281c315f0d9426eb086fba4))
Both READMEs gain a "Console-friendly output" section with the posture box and the terminal-vs-pipe rule; `--full` joins the parameter tables. script-internals gains a "Terminal-aware output" section, including why `detect_term_rows()` must run outside command substitution.
- Note the reboot caveat and the OVAL feed cache ([269ff1d](https://github.com/murat-akpinar/hardenix/commit/269ff1dc662777947b9f4ea08d5543cc14a8bddc))
A kernel fix is not live until reboot, so --scan-cve keeps reporting those CVEs until then — accurate, not stale. Also documents that the feed is cached for 24 h and how to force a refresh.
- Record the post-reboot CVE verification ([fa96c49](https://github.com/murat-akpinar/hardenix/commit/fa96c499d6592e30ce925a9f3239c24fd3d8ba52))
- Check off the exit-code contract, record the MaxAuthTries lockout ([646036e](https://github.com/murat-akpinar/hardenix/commit/646036e35324690b1b8ca9e06731058cd7a5a2cb))
The exit-code contract shipped in v1.2.1 — both READMEs and script-internals carry the table and usage errors return 1 — but the todo entry was never ticked. An unchecked done item is the same bug as a checked undone one.
- Trim claude.md and fix stale version facts ([d1c27ee](https://github.com/murat-akpinar/hardenix/commit/d1c27ee9a356e9122a6428f434d5fc3cf9ce6a12))
- Reconcile todo.md with the code as of v1.8.4 ([c725951](https://github.com/murat-akpinar/hardenix/commit/c7259515ce20f739a447cc7ec5824fa672e5a1dd))
- Add the end-of-item summary format to CLAUDE.md ([9bbd567](https://github.com/murat-akpinar/hardenix/commit/9bbd567dcf4aa0e5173d26d26fdcaffec8de4481))
- Add failure, output and second-apply rules to CLAUDE.md ([b7c45cb](https://github.com/murat-akpinar/hardenix/commit/b7c45cbf82acdaafb298f58381d85176e9a06270))
- Record the 2026-12-29 smoke cycle findings ([22bcc8b](https://github.com/murat-akpinar/hardenix/commit/22bcc8b7a91b9c86e351be59a2fca66f3932e71b))
- Verify the rocky unapply fix and record review findings ([1ea217d](https://github.com/murat-akpinar/hardenix/commit/1ea217d1c422408b2ccfc05114445a8a6a9e553a))
- Add the pending vm test checklist ([3a38d90](https://github.com/murat-akpinar/hardenix/commit/3a38d90d41003c173755f75b5cfb0ce98cf9086c))
- Add a posture box screenshot and refresh stale notes ([2314a95](https://github.com/murat-akpinar/hardenix/commit/2314a9569ce037c45bde90a948a2b277ba5018f0))
- Show the hardenix banner in the screenshot ([350a8fc](https://github.com/murat-akpinar/hardenix/commit/350a8fc7d3fbc7a4fc13247711ce79868a0fa881))
- Shorten the readme and move the reference to docs/usage.md ([a14dfe0](https://github.com/murat-akpinar/hardenix/commit/a14dfe022656289f9737703a606b2289753829d1))
- Correct the cause of the leftover audit rules in the backlog ([e7f20ca](https://github.com/murat-akpinar/hardenix/commit/e7f20caea1120978a19a3ae8da33fd413a50fcd5))
- *(unapply)* Explain why /etc/kernel/cmdline stays ([15c4697](https://github.com/murat-akpinar/hardenix/commit/15c4697a813a8d5a01dffc8a0d902ac4dbf58bee))
- Move scan notifications to the end of the backlog ([881b9ef](https://github.com/murat-akpinar/hardenix/commit/881b9ef23768bb245ec28535535b2aa3c83cb74a))
- *(profiles)* Record Ubuntu 22.04 as verified at every level ([4b83ac1](https://github.com/murat-akpinar/hardenix/commit/4b83ac130f95d73cc80f328aff811ec80dff7db9))
- Drop the web UI plan, the script stays on each machine ([274600c](https://github.com/murat-akpinar/hardenix/commit/274600c47b76d81e616d5ae07e29c595f1873a4d))
- Add a test results page and link it from the READMEs ([42f7120](https://github.com/murat-akpinar/hardenix/commit/42f7120122705237b59f7897117473fad01b223e))
- *(profiles)* Keep Debian 12 on ANSSI instead of moving it to CIS ([c22f03b](https://github.com/murat-akpinar/hardenix/commit/c22f03b1cd2a3ba094e868cf6aabc74770227449))
- *(scan)* Explain why debian 12 level 1 stops at 86 % ([11ef30e](https://github.com/murat-akpinar/hardenix/commit/11ef30ebff65069e24fccd9fd922cced3672e409))
- Link the ssg issues reported upstream ([608cf27](https://github.com/murat-akpinar/hardenix/commit/608cf278bc213dbd37f0afb146e2b17aaf150621))
- Rewrite the backlog around one goal and state the known gaps ([f24d7c6](https://github.com/murat-akpinar/hardenix/commit/f24d7c6d40ed483922e13c61a061e02990e49632))
- State that the dead-apply run added no fcontext rule ([44aa54d](https://github.com/murat-akpinar/hardenix/commit/44aa54dcbc557e902323872bd242609d36497d23))
- Record the unapply error handling results ([5d0fbb5](https://github.com/murat-akpinar/hardenix/commit/5d0fbb5c4226ffaf6c3d701349fc8593774c1433))
- Record rhel as untested instead of an open item ([6ec8aa6](https://github.com/murat-akpinar/hardenix/commit/6ec8aa617308f5e359ebedacf105fd90f7ded305))

### 🎨 Styling

- *(profiles)* Translate remaining comments to english ([226504e](https://github.com/murat-akpinar/hardenix/commit/226504eb0d7161c7037b931f4e40e58b743398b9))
CLAUDE.md makes English the language of everything that lands in the repo, with todo.md as the sole exception; eight profiles still carried Turkish comments.

### 🧪 Testing

- *(profiles)* Check profile and rule ids against ssg datastreams ([7f38b0f](https://github.com/murat-akpinar/hardenix/commit/7f38b0f8aef4a07c65178a6e09ed7803b56870e3))
- Record the alma 9 stig run with an rsa admin key ([9e420ea](https://github.com/murat-akpinar/hardenix/commit/9e420ea5375a3f95d157e3941cd632d41b54085e))

### ⚙️ Miscellaneous Tasks

- Add doc-link checker and git-cliff config ([37bc6d9](https://github.com/murat-akpinar/hardenix/commit/37bc6d98d64b441b865929e054dec3df2280c3f0))
check-docs.py verifies that every relative Markdown link and anchor in the repo resolves; the docs cross-reference each other heavily and nothing caught a broken link before. cliff.toml generates CHANGELOG.md from the conventional commit history (v1.2.0 is already tagged).
- Mark linuxharden.sh executable ([e3bae2b](https://github.com/murat-akpinar/hardenix/commit/e3bae2b1ab282a596f0527e32c261e9769907b9c))
- Add vscode settings for todo.md formatting ([7319c62](https://github.com/murat-akpinar/hardenix/commit/7319c62dc4c0cedbe136e467ce9c5192f58111f0))
- Run bash -n, shellcheck and doc-link gates on push and pr ([b8c671f](https://github.com/murat-akpinar/hardenix/commit/b8c671f4696a901e2d5648f87e03d039f0cf1442))
- Keep CLAUDE.md local ([310e2c1](https://github.com/murat-akpinar/hardenix/commit/310e2c1b93ab21c922ebdaf8a626e39492f20743))
- Remove the github actions workflow ([a1c510d](https://github.com/murat-akpinar/hardenix/commit/a1c510d2e731130bdea84251b98657c9753e5072))
## [1.2.0] - 2026-07-06

### 🚀 Features

- Prefer local profiles/ directory before fetching from GitHub ([6f335bf](https://github.com/murat-akpinar/hardenix/commit/6f335bf87502552841bd25ea5f88c6c67b51915c))
When resolving a distro profile, the script now first checks profiles/<name>.yml relative to its own location. Only if the file is absent does it fall back to downloading from GitHub. This makes the script work fully offline when the profiles directory is present.
- Dry-run now lists all failing rules with severity and title ([8be1243](https://github.com/murat-akpinar/hardenix/commit/8be1243657d1e7a3c71f8ebec0c3bc01115078b3))
Instead of raw grep output, parse the ARF with Python and print a sorted table (high → medium → low) showing rule ID, severity, and title for every failing rule, followed by the scan summary.
- Split --install (deps) and --apply (hardening) modes ([8d22dbf](https://github.com/murat-akpinar/hardenix/commit/8d22dbf716b187ba7663ce4582080436453fda12))
--install now installs OpenSCAP + SCAP content for the detected distro, including automatic GitHub download of SSG when distro repos lack content (e.g. Ubuntu 24.04 ssg-ubuntu2404-ds.xml). --apply replaces the old --install and applies the hardening profile. --dry-run implies --apply.
- Introduce --unapply and redefine --uninstall ([8990723](https://github.com/murat-akpinar/hardenix/commit/89907234bd91cc582f6a62c5cb905d101b292e16))
Split the lifecycle into two symmetric pairs:   --install  / --uninstall  → package lifecycle (OpenSCAP + SCAP content)   --apply    / --unapply    → hardening lifecycle (backup-based config restore)
- Add --level flag, NFS/SMB protection, and profile cleanup ([466f236](https://github.com/murat-akpinar/hardenix/commit/466f2361d2612c8e6e34eecff8579b76fab37cb4))
Hardening level selection: - Add --level <1|2> as a friendly alias for picking the CIS baseline   (1 = Level 1 basic, 2 = Level 2 strict). Maps onto the existing   profile keys, takes precedence over --env, and stays backward compatible. - Show the active level in detect output and the apply summary.
- Unapply now reverts package and service-mask changes ([93f467f](https://github.com/murat-akpinar/hardenix/commit/93f467f30873e9867a49c3f07cf99012ba29a06b))
Hardening via oscap --remediate removes/installs packages and masks services, none of which the config-file backup captured — so --unapply left the system partially hardened. Now:
- *(detect)* Protect running Apache/nginx from hardening (FAZ 1) ([453f79a](https://github.com/murat-akpinar/hardenix/commit/453f79af77c41236f657f74f5bd9baf57a00f518))
Extends detect_active_services to also detect a running web server (apache2/httpd, nginx) and, like the existing NFS/SMB handling, offer to exclude the rules that would remove the package or disable the service. Prevents hardening from taking down a live web server. Messaging generalized from "NFS/SMB" to "active services".
- Add --yes and --min-score for non-interactive/CI use (FAZ 4) ([e55ed5a](https://github.com/murat-akpinar/hardenix/commit/e55ed5a135afcddb259e3c436897fd2b8551811e))
- --yes / --non-interactive: skip the apply/unapply/uninstall   confirmation prompts and auto-accept service-exclusion, via a new   confirm() helper. Enables automation and unattended runs. - --min-score N: after --scan, exit 2 if the compliance score is   below N — a CI/build gate.
- Add --scan-cve OVAL vulnerability scanning (FAZ 5) ([da5785a](https://github.com/murat-akpinar/hardenix/commit/da5785a74c105d64f53ce9a7775c0e4d3d0b836c))
New self-contained mode that scans installed packages for known CVEs using the vendor OVAL feed (separate from XCCDF/CIS compliance):
- Add --fix-cve security patching (FAZ 6) ([53d912f](https://github.com/murat-akpinar/hardenix/commit/53d912f4fa6603cd72860b7ff34b6a825a5e55f2))
Completes the CVE loop (scan -> fix -> rescan). --fix-cve refreshes package metadata, lists packages with a pending *security* update (apt/dnf/zypper), confirms (honors --yes), and installs only those. Arch/pacman has no security-only channel, so it is skipped with a hint.
- Add dead-man switch for safe remote hardening (FAZ 3) ([5c87b01](https://github.com/murat-akpinar/hardenix/commit/5c87b0133dd8f82ee73d1095c39a547259eb2e74))
--apply --deadman <min> schedules a transient systemd timer that runs --unapply --yes after <min>. If hardening locks you out, the box reverts itself; if you can still log in, --confirm cancels the timer and keeps the changes. Falls back gracefully when systemd-run is absent.
- *(scan-cve)* CVE-centric summary listing the CVE IDs ([8bdd044](https://github.com/murat-akpinar/hardenix/commit/8bdd044d9c9b315dc9a2aeedf496da5b848d2d27))
People search by CVE, not USN — so the summary now lists the actual CVE IDs (worst severity first), each with the USN that fixes it as a reference. The box reports vulnerable CVE count + fixing-advisory count; per-CVE severity drives the breakdown. Capped at 40 with a pointer to the HTML report for the rest.
- *(scan-cve)* Native dnf updateinfo backend for RHEL family ([47c3a45](https://github.com/murat-akpinar/hardenix/commit/47c3a45f81a5ed459fb8a090cd9a14e527017d1e))
OVAL is inaccurate on RHEL rebuilds — Red Hat's feed gates on redhat-release (absent on Rocky/Alma) and version strings differ, so it over-reports massively (1763 false "vulnerable" defs on Rocky 9.8). --scan-cve now dispatches by package manager: dnf/yum use the vendor's native updateinfo errata (RLSA/RHSA/ALSA + CVEs), apt/zypper keep the OVAL path. Same CVE-centric summary for both.
- Banner shows applied hardening state, not selected level ([979bbd7](https://github.com/murat-akpinar/hardenix/commit/979bbd7257b2101aa11e8f13b01c3f13868ce4a2))
The startup line now reports the *applied* level read from a state file (/var/lib/linuxharden/applied_level): "Hardening applied: CIS Level 1 (basic)" with a check once applied, or "Hardening applied: None" (warn marker) on an un-hardened box. --apply writes the level it applied; --unapply/--uninstall clear it. No more misleading green "CIS Level 2" on a fresh system.
- Add OVAL feeds for Ubuntu 22.04 + openSUSE; document Debian gap ([cfe51fb](https://github.com/murat-akpinar/hardenix/commit/cfe51fbbb474789d83e4d67b7fbeeec3e811d2b1))
Other apt/zypper distros hit the same "No OVAL feed" error Rocky did, since only ubuntu-24.04 had a feed. Added (URLs verified reachable): - ubuntu-22.04: Canonical USN OVAL (jammy) - opensuse-leap-15: SUSE OVAL (15.6; pin to your Leap minor) RHEL family (rocky/rhel/alma/fedora) needs none — it uses dnf updateinfo. Debian: www.debian.org OVAL returns 403 to automated fetches and has no stable mirror, so CVE scan stays unavailable there (documented in yml). Also: count FEDORA-* advisories in the dnf summary; clearer error when no feed is configured.
- Add Debian 12 OVAL feed for --scan-cve ([ecdfb75](https://github.com/murat-akpinar/hardenix/commit/ecdfb75bce8d6b85f48674efe72f47d454c5dd43))
The bare .xml path 403s, but the actual file is published as .xml.bz2 under www.debian.org/security/oval/ (verified: 200, valid OVAL). So Debian CVE scanning works after all — added the bookworm feed.
- Add --install-lynis/--install-openscap; --install now includes lynis ([20d217d](https://github.com/murat-akpinar/hardenix/commit/20d217def5a69289210f7d463b20afaee1edb0c2))
- Add --scan-lynis audit mode (hardening index + warnings) ([3ca29aa](https://github.com/murat-akpinar/hardenix/commit/3ca29aaf717364e5d524218a2041a47439d364ff))
- Make --scan a combined posture scan; add --scan-compliance ([57ae09a](https://github.com/murat-akpinar/hardenix/commit/57ae09a8bdd58d8e8236596eeb78a45c5eab7937))
- Remove lynis on --uninstall ([99892c6](https://github.com/murat-akpinar/hardenix/commit/99892c6f5ebd799362d5ada22c2b662b3d1068b3))

### 🐛 Bug Fixes

- Rename VERSION to SCRIPT_VERSION to avoid /etc/os-release collision ([b934758](https://github.com/murat-akpinar/hardenix/commit/b934758aead817d20d0cdd086e92fe4ec7566a79))
`/etc/os-release` exports a `VERSION` variable on most distros (e.g. Ubuntu). Sourcing it inside `detect_distro()` caused bash to throw a readonly variable error because `VERSION` was already declared `readonly` at script startup. Renaming it to `SCRIPT_VERSION` eliminates the name collision.
- Set correct GitHub raw URL for profile downloads ([3f3ba68](https://github.com/murat-akpinar/hardenix/commit/3f3ba687b8bb36ee8e9e39e2c3b0531ec7b8d309))
Replace the YOUR_GITHUB_USER placeholder with the actual repository (murat-akpinar/hardenix) so profile YAMLs can be fetched at runtime.
- Silent exit in check_pyyaml caused by set -e + && return pattern ([184c546](https://github.com/murat-akpinar/hardenix/commit/184c546089fc0488ae0c749442d6bc48ef1a81cd))
`cmd && return` with set -euo pipefail causes a silent exit when cmd fails — set -e triggers before the error message is printed. Changed to `if cmd; then return; fi` which is safe under set -e.
- Create_backup stdout pollution breaks --install, fix box alignment ([fc5f997](https://github.com/murat-akpinar/hardenix/commit/fc5f9970a8cca7a8cc53050d90c6e00578d13d12))
- create_backup: redirect all log_info/log_warn calls to stderr so that   backup_dir=$(create_backup) captures only the path; previously the   variable contained log messages, making every subsequent path   (pre_arf, post_arf, remediation.arf) invalid and breaking --install - print_improvement: replace fixed {'':<35} padding with dynamic   (35-len(val)) so box rows always match the top/bottom border width - print_scan_summary: reduce hardcoded padding from 27 to 25 chars and   fix Score row with dynamic padding to maintain consistent box width
- Replace all [[ ]] && cmd patterns with if forms to prevent set -e silent exit ([11afa7d](https://github.com/murat-akpinar/hardenix/commit/11afa7dbe392a215c76a120652015019e18328a4))
With set -euo pipefail, a [[ condition ]] && action expression exits with the condition's non-zero status when the condition is false, which causes bash to exit silently without executing any error handling. This is the same class of bug that was fixed in check_pyyaml (commit 184c546).
- Improve dependency error messages and add oscap version guard ([0b50887](https://github.com/murat-akpinar/hardenix/commit/0b50887cd725cc8f8658a012e68d6e4147476bd7))
- check_dependencies: when SSG content is missing on apt systems, hint   that packages live in the 'universe' repo and suggest   'add-apt-repository universe && apt-get update' before installing - check_dependencies: add oscap version check; exit with clear error if   version < 1.3 (Ubuntu 22.04 SSG content requires oscap 1.3+; 1.2.x   is from Ubuntu 18.04 repos and cannot parse current datastreams)
- Detect outdated ssg-debderived and show GitHub download instructions ([6a589a6](https://github.com/murat-akpinar/hardenix/commit/6a589a6684db7f69bbd363197a3ba0388ca087bc))
When the SSG package is installed but the expected XML datastream is missing (e.g. Ubuntu 24.04 content requires SSG >= 0.1.73 but distro repos only ship 0.1.71), the previous error was misleading.
- Correct profile inconsistencies across distros ([5715538](https://github.com/murat-akpinar/hardenix/commit/5715538ee6065e10437ea0355d4d6b28e611dc9b))
- Rocky 9, AlmaLinux 9: bump production/staging to CIS L2 (matches RHEL 9) - Ubuntu 22.04, 24.04: add /etc/apparmor.d to backup dirs - Fedora 40: add /etc/selinux to backup dirs - openSUSE Leap 15: clarify ssg-sle15 datastream usage
- Show oscap errors on scan failure and use --results-arf ([79df82e](https://github.com/murat-akpinar/hardenix/commit/79df82e3ad7ccf80d3fced1af29f07ee66a081ae))
- Add missing xccdf:version element to tailoring XML ([608b0bb](https://github.com/murat-akpinar/hardenix/commit/608b0bb54eb67636fb5ff2dd4f7b2ad5aca51dba))
XCCDF 1.2 schema requires version before Profile; oscap was rejecting the tailoring file and producing no scan output.
- Correct tailoring XML element order and version time attribute ([7a5a35f](https://github.com/murat-akpinar/hardenix/commit/7a5a35f3334ee75b18caaaa5681915a2245caed3))
XCCDF 1.2 schema requires benchmark before version, and version must carry a required 'time' attribute.
- Silence spinner on non-TTY and validate --profile against datastream ([3d42a7e](https://github.com/murat-akpinar/hardenix/commit/3d42a7ee5316260f22d7ee9534252bc5abcd758e))
- _spin now prints the message once instead of hundreds of animation   frames when stdout is not a terminal (pipe, CI, log file). - validate_profile rejects an unknown profile ID up front instead of   letting oscap produce an empty result reported as a misleading 0.0%.
- Non-TTY spinner aborted script under set -e ([633d4c2](https://github.com/murat-akpinar/hardenix/commit/633d4c24f8d2d2ee96c07240258ce0d98da7b5a5))
The non-TTY _spin branch returned oscap's exit code (2 when rules fail). As a bare call under `set -euo pipefail` this aborted every scan/apply right after the spinner message. Swallow the wait status and return 0.
- Snapshot only installed (ii) packages on Debian ([0a248a9](https://github.com/murat-akpinar/hardenix/commit/0a248a9b4cc3679867540e70c199373411822602))
dpkg-query -W also lists packages in the 'rc' state (removed but config files kept), so an `apt-get remove` was invisible to the unapply reconcile diff. Filter on install status 'ii'.
- Exact config restore on revert + surface uninstall removal errors ([cbe8d52](https://github.com/murat-akpinar/hardenix/commit/cbe8d52b7443d09be274a3ae52d1ab6ecb248696))
Revert problem: plain `tar x` only overwrites/adds, so files the hardening created inside a backed-up dir (cramfs.conf, new sysctl.d drop-ins, etc.) survived and the system stayed hardened — a scan after --unapply still showed a high score. Now revert extracts to a staging dir and deletes files no longer in the backup before copying the originals back, restoring each path to its exact prior state.
- *(backup)* Expand ubuntu-24.04 backup coverage for full revert (FAZ 2) ([d59e412](https://github.com/murat-akpinar/hardenix/commit/d59e412d507b9f3632499b1b286396b21238affb))
A clean-box apply -> unapply did not return to baseline (65.2% -> 70.4%) because CIS touches config outside the backed-up dirs (e.g. /etc/rsyslog.conf FileCreateMode), so unapply could not revert it. Adds the CIS-touched locations to backup.config_dirs: rsyslog, logrotate, systemd, /etc/default, banners, chrony, cron/at access, hosts.allow/deny, fstab. Non-existent paths are skipped at backup time.
- *(scan-cve)* Decompress OVAL feed via python3, not bunzip2 ([938f6b3](https://github.com/murat-akpinar/hardenix/commit/938f6b32a01f680fcd77b3eecc436973d898dcda))
bzip2/gzip binaries aren't always installed; python3 (already a dependency) handles .bz2/.gz natively, so the feed decompresses without an extra package.
- *(scan-cve)* Exclude inventory definition from CVE counts ([f6fb0b0](https://github.com/murat-akpinar/hardenix/commit/f6fb0b0ca0c0a0777680d30450999956a2eaf3ca))
The OVAL feed's single class="inventory" definition (is-Ubuntu-installed) always evaluates true and was wrongly counted as a vulnerable advisory. Count only class="patch" definitions.
- *(scan-cve)* Align CVE summary box border (inner width 46) ([f36513a](https://github.com/murat-akpinar/hardenix/commit/f36513ac90354cffb28bced27fe3e5f0761fd736))
Top/bottom borders and content lines used mismatched widths so the box did not line up. Normalized to the same 46-char inner width as the compliance Scan Summary box.
- *(profiles)* Correct CIS L2 Server profile id for RHEL 9 family ([34566d1](https://github.com/murat-akpinar/hardenix/commit/34566d102d041b4bd09e7777d3e2f4ec8afe8d6c))
The L2 Server profile in the RHEL/Rocky/Alma 9 datastream is xccdf_org.ssgproject.content_profile_cis (not ..._cis_server_l2), which made --scan/--apply fail with "Profile not found in datastream" on Rocky. Fixed rocky-9, rhel-9 and almalinux-9 (L1 id was correct).
- Only show "Hardening level" for compliance modes ([45fdb24](https://github.com/murat-akpinar/hardenix/commit/45fdb24fb55ebbb43295690143deeba90a5f2f1e))
The banner printed "Hardening level: CIS Level 2 (strict)" for every mode, including --scan-cve / --install where the level is irrelevant — which read like an applied state rather than a selection. Now shown only for scan/apply/unapply.
- *(scan-cve)* Match --scan layout (CVE list on top, summary box last) ([8d94089](https://github.com/murat-akpinar/hardenix/commit/8d94089f801e6f4104989c3d5aedb538514477a9))
Both the OVAL and dnf summaries now print the CVE list first, then the severity line and the summary box at the bottom — consistent with --scan (findings first, score box last) so users see one layout.
- Only run service-protection prompt for --apply, not --scan ([0b96285](https://github.com/murat-akpinar/hardenix/commit/0b96285d5a9e4cec5bbc3d14502d6c229351d0b6))
detect_active_services prompts to exclude rules that would remove/disable a running service — relevant only when applying. --scan is read-only, so prompting (and excluding rules) there was confusing and hid results. Now it runs for apply/apply_arch only; --scan reports full compliance.
- Prevent SELinux boot freeze after unapply (RHEL family) ([a6d7828](https://github.com/murat-akpinar/hardenix/commit/a6d7828f495532a8fe198230c43a3b83220d413e))
A tar/cp config restore does not carry SELinux contexts, so on enforcing systems (Rocky/RHEL/Alma) restored files came back mislabeled — bricking boot with "Failed to initialize SELinux support. Freezing execution." after --unapply + reboot.
- Skip XCCDF prep on Arch fallback (empty xml_path aborted scans) ([951c096](https://github.com/murat-akpinar/hardenix/commit/951c096072683c65c101e49dd192b2c0874cab76))
- Guard against stale lynis report; warn when --min-score is inert ([8322921](https://github.com/murat-akpinar/hardenix/commit/83229218495a1bdbd81266c26a17e52d7ab40580))
- Don't let EXIT trap flip exit status when TMP_DIR absent ([55c3a3e](https://github.com/murat-akpinar/hardenix/commit/55c3a3e2a4ae4f2c5f3ee584cf94b85f3939faeb))
- Force LF for shell scripts and profiles via .gitattributes ([5ae2304](https://github.com/murat-akpinar/hardenix/commit/5ae2304adf9a2423ce7ec47e4580a16800d55a06))

### 🚜 Refactor

- Remove GitHub profile download, resolve from local profiles/ only ([827b0a5](https://github.com/murat-akpinar/hardenix/commit/827b0a583b2d793c390e99011c691573db25361b))
Network fetching during system hardening is a supply chain risk. Profiles ship with the repo, so remote download adds no value. wget is no longer a runtime dependency.
- Extract print_failing_rules(), apply to --scan and --apply ([4c1c47e](https://github.com/murat-akpinar/hardenix/commit/4c1c47e88f687ebcf4511509a391fffc40e696dd))
The grouped HIGH/MEDIUM/LOW/UNKNOWN severity table (previously only in --dry-run) is now a reusable print_failing_rules() function called from:   - --dry-run  (replaces the inline Python block)   - --scan     (replaces the grep|tail -20 verbose stream)   - --apply    (replaces the compact single-line remaining count)
- Remove redundant --env flag in favor of --level ([6fc1351](https://github.com/murat-akpinar/hardenix/commit/6fc1351857532b53fe7d054c47d75bfc970994d1))
The --env flag (production/staging/development) duplicated what --level already does. staging was identical to production in every profile, so only two real baselines existed: strict (level 2) and basic (level 1), both already selectable via --level. ENV_PROFILE is now an internal key driven solely by --level, defaulting to level 2 (strict).
- Remove --profile flag in favor of --level ([c536d51](https://github.com/murat-akpinar/hardenix/commit/c536d519d157d52bba458ba31844bc19ab0cfa89))
The --profile override required a raw XCCDF profile ID, which was clunky and error-prone. --level 1|2 already maps to the correct CIS server profiles from the yml, so --profile is redundant for the common case. validate_profile still guards against a misconfigured profile ID in the yml.
- Unapply reverts settings only; uninstall reverts then removes ([2d3f908](https://github.com/murat-akpinar/hardenix/commit/2d3f908ac5d0405335c01e7f804586fd4b40c547))
Per intended semantics: - --unapply now restores configs, reinstalls packages the hardening   removed, and restores service state — but no longer removes any   package or the OpenSCAP tooling (it must not delete applications). - --uninstall first runs the full settings revert, then removes the   OpenSCAP packages.

### 📚 Documentation

- Update README for --install / --apply split ([1091672](https://github.com/murat-akpinar/hardenix/commit/10916728c90edad7c29e1c73da4feb28ddf24741))
--install now describes dependency installation (OpenSCAP + SCAP content), --apply describes hardening. Usage examples, parameter table, backup section, and hook comments updated in both README.md and README_TR.md.
- Add phased security roadmap (todo/plan.md) ([55c20ec](https://github.com/murat-akpinar/hardenix/commit/55c20ec556235153cdab367d1b27c75a5343e5db))
Splits the planned work into isolated, additive phases (FAZ 0-10), each with its own test gate so changes can be validated incrementally instead of all at once. Covers CIS hardening, running-service protection, rollback safety, dead-man's switch, automation, OVAL-based CVE scanning (--scan-cve), security patching (--fix-cve), extra hardening modules, reporting/drift, distro coverage, and CI.
- Add test procedure with phase acceptance gates (FAZ 0) ([3497e7b](https://github.com/murat-akpinar/hardenix/commit/3497e7b2ee70f5dc90cbafbb58c07c970b7dae70))
Documents the repeatable smoke-test loop, pristine baseline (65.2%), the nohup+poll pattern for remote apply/unapply, and per-phase acceptance criteria. FAZ 0 and FAZ 1 gates verified on a clean Ubuntu 24.04 box.
- Record FAZ 0/1/2/4 status and mask finding ([59039ee](https://github.com/murat-akpinar/hardenix/commit/59039eed706323217e35cddce9bf03874b55f843))
- FAZ 2 validated: expanded backup improved clean apply->unapply from   70.4% to 67.0% (vs 65.2% baseline); residual ~2 rules are packages   unapply intentionally keeps. - Mask finding: hardening a blank system does NOT mask nginx/apache;   installing them afterwards yields a normal active/enabled service.
- Mark FAZ 5 (--scan-cve) done and validated ([5af20d9](https://github.com/murat-akpinar/hardenix/commit/5af20d98aec317d6c169427a079d0faca0878b0a))
Clean box: 0 CVEs (matches apt). Downgraded curl: 8 USNs / 27 CVEs detected, grouped by severity with HTML report.
- Mark FAZ 3 (dead-man switch) done and validated ([2781ead](https://github.com/murat-akpinar/hardenix/commit/2781ead7162badafff469fbd4ba895c25c8def8a))
Auto-revert fired after the timeout (system rescued itself); --confirm cancelled the timer and kept hardening. Both paths verified.
- Update README (EN/TR) for CVE scanning, dead-man switch, automation ([8f88e31](https://github.com/murat-akpinar/hardenix/commit/8f88e3101d8d8a12e7dedd7d60942c2586e4442f))
Documents the new capabilities and removes the dropped --profile flag: - --scan-cve / --fix-cve (OVAL vulnerability management) + a dedicated   CVE section - --deadman / --confirm (safe remote hardening) + examples - --yes / --min-score (automation / CI gating) - running Apache/nginx service protection - exact-restore unapply, packages.txt backup, oval_url in the YAML
- Update CVE example output to CVE-centric format (EN/TR) ([357a92e](https://github.com/murat-akpinar/hardenix/commit/357a92e8a9ad9f253b10c27d244e7754e1022f30))
- Add Test Results section (Ubuntu 24.04 + Rocky 9.8) ([1e5cde4](https://github.com/murat-akpinar/hardenix/commit/1e5cde424c63a4a2754073fe3b4e4f1963f37efb))
Real end-to-end runs with kernel/oscap versions and scores: - Ubuntu 24.04.4: scan 65.2%, apply L1 68.5%->93.7%, scan-cve verified - Rocky 9.8: scan 47.4%, apply L1 58.7%->98.1%, scan-cve 39 CVEs (dnf)
- Add lynis integration plan ([5335f2a](https://github.com/murat-akpinar/hardenix/commit/5335f2a2331051bec7d508c1d7e8b1251691dcfc))
- Document lynis integration; bump version to 1.2.0 ([cff3792](https://github.com/murat-akpinar/hardenix/commit/cff379212b19f16c89306d44bd9deb2b0621ca7e))
- Align remaining --scan/--install text with lynis behavior ([2c1a650](https://github.com/murat-akpinar/hardenix/commit/2c1a650a6a02667adff7e2a05f095ce700c1a1aa))
- Reframe intro as three security layers ([207bbb0](https://github.com/murat-akpinar/hardenix/commit/207bbb0bfbeff1ff65db8ac61b4b4806fda629a7))
- Add stale-report and exit-code checks to VM gate ([128553e](https://github.com/murat-akpinar/hardenix/commit/128553e24f0f15fdefc3756349c4d4657bd130ab))
- Mark lynis plan complete — VM gate passed (ubuntu 24.04 + rocky 9.8) ([684e3fe](https://github.com/murat-akpinar/hardenix/commit/684e3fec51bca65aca304afa6c598886ad61a949))

### 🎨 Styling

- Replace banner ASCII art with HARDENIX lettering ([339420d](https://github.com/murat-akpinar/hardenix/commit/339420d46c00065173eb05cd9af80ae66a592a2e))
- Make --dry-run usable without --install ([84f77f2](https://github.com/murat-akpinar/hardenix/commit/84f77f2aae961ccc12d733013f08d085ed242155))
--dry-run now implies --install when no mode is given, so users can type just: sudo linuxharden.sh --dry-run
- Grouped dry-run output by severity, suppress oscap verbose lines ([f8bd106](https://github.com/murat-akpinar/hardenix/commit/f8bd1067c285aa792b68b52af5bd820a72641488))
Failing rules are now shown in HIGH / MEDIUM / LOW / UNKNOWN sections with separator lines, rule short name and title columns. The per-rule Title/Rule/Result stream from oscap is suppressed (redirected to /dev/null) since the ARF file holds all needed data and the raw stream was noisy.
- Suppress oscap verbose output in --apply, show compact summary ([e6fcd71](https://github.com/murat-akpinar/hardenix/commit/e6fcd7139b9019f9ad97e5c765a6e3d117e0b420))
The Title/Rule/Result stream from oscap is now suppressed during baseline, remediation, and verification scans. After apply, output shows: - before/after score box - pass/fail/score summary box - one-line remaining issues count by severity - hint to run --dry-run for the full list
- Add spinner to oscap scans so users know the script is running ([fa30640](https://github.com/murat-akpinar/hardenix/commit/fa3064047fb3f84b7f998ced7a29157fc78acfcb))
All silent oscap eval calls (dry-run scan, baseline, remediation, and verification) now show an animated |/-\ spinner with a status message while running. The spinner clears itself when done so log output stays clean. Prevents the script from appearing frozen during long scans.

### ⚙️ Miscellaneous Tasks

- Translate remaining user-facing output to English ([e92a801](https://github.com/murat-akpinar/hardenix/commit/e92a80116310267369bf8f74bc513b56cdefdf8b))
The active-service detection prompts/messages and the datastream exclusion warning were in Turkish; translated them (and the service labels) to English for a consistent CLI. Prompt default is now [Y/n].

### 🛡️ Security

- Security phases — CVE management, safe rollback, automation ([36788fc](https://github.com/murat-akpinar/hardenix/commit/36788fc71cfa5535130b09b80d726fc92e1b5105))
Brings the feature/security-phases work into main. Adds a second security layer (vulnerability management) on top of CIS hardening and makes both safer to run, especially remotely.
