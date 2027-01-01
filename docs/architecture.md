# Architecture

hardenix is one self-contained bash script, `linuxharden.sh`, that hardens, scans,
patches, and reverts the Linux machine it runs on. ✅ shipped.

There is no central server or agent. The script is driven entirely by CLI flags,
is fully non-interactive with `--yes`, and emits machine-readable results
(`--format json`, report files, exit codes), so a tool such as Ansible can run it
on many machines.

```mermaid
flowchart TB
    subgraph device["The machine"]
        S[linuxharden.sh ✅]
        O[oscap + SSG content]
        B[(/var/lib/linuxharden<br/>backups)]
        REP[reports/*.json · *.html]
        S --> O
        S --> B
        S --> REP
    end

    V[Vendor feeds<br/>OVAL / USN · dnf errata]

    S -- "download, 24h cache" --> V
```

## The layered security model

The engine covers the first three layers of a defense-in-depth stack; the later
layers are out of scope (see `todo.md`):

| Layer | What | How | Status |
|-------|------|-----|--------|
| 1. Compliance hardening | CIS / ANSSI / STIG baseline | `--scan` / `--apply` / `--unapply` via `oscap xccdf eval [--remediate]` | ✅ |
| 1b. Second-opinion audit | Lynis hardening index, warnings | `--scan-lynis` (also inside `--scan`) | ✅ |
| 2. Vulnerability visibility | Known CVEs in installed packages | `--scan-cve` via vendor OVAL feed or `dnf updateinfo` | ✅ |
| 3. Patching | Install security updates only | `--fix-cve`, daily: `--auto-updates` | ✅ |
| 4. Runtime detection | auditd / AIDE / fail2ban modules | not planned | — |
| 5. Drift & alerting | Scheduled scans, trend; notifications 🔜 | `--schedule` (systemd timer) + `history.jsonl` | ✅ / 🔜 |

hardenix deliberately stops there: network segmentation, SIEM, backups, and
incident response are out of scope — it is a *compliance and vulnerability
posture* tool, not a full security stack.

## Core data flows

### Harden one machine (today, ✅)

```
--scan      read-only combined posture scan: compliance (oscap eval) → Lynis
            audit → CVE scan in one run; missing layers (no lynis / no OVAL
            feed) are skipped with a warning; score + HTML/JSON report →
            ./reports/ (--scan-compliance = compliance layer alone, old behavior)
--dry-run   read-only: same compliance eval, prints failing rules by severity
--apply     confirm → pre-hook → BACKUP → baseline scan → (--deadman) arm timer
            → oscap --remediate
            → verification scan → before/after score → post-hook
            → (--deadman) restart the countdown
--unapply   restore configs EXACTLY from backup → reinstall removed packages
            → restore service states → restorecon (SELinux) → rollback hook
```

Safety invariants (enforced in code, documented in
[script-internals.md](script-internals.md)):

- **No mutation without a backup first.** `--apply` always snapshots configs,
  enabled services, and the package list before touching anything.
- **Read-only modes stay read-only.** `--scan`, `--scan-cve`, `--dry-run` write
  only to `./reports/` and a temp dir.
- **Remote hardening is fail-safe.** `--apply --deadman N` arms a systemd
  timer before the first fix that runs `--unapply --yes` after N minutes unless `--confirm`
  cancels it — an SSH lockout reverts itself.
- **Running services are protected.** Active network services (web, DNS,
  mail, file, proxy, …) are detected before apply and their remove/disable rules excluded.

### The golden-image workflow (primary use case)

```
blank server template
   └─ linuxharden.sh --install          # oscap + SSG content
   └─ linuxharden.sh --apply --level 2  # harden to strict baseline
   └─ bake image
        └─ instantiate → layer applications on top
             └─ periodic: --scan (drift) · --scan-cve (new CVEs) · --fix-cve
```

Ordering matters: SSG masks/disables only services **present at apply time**, so
applications installed *after* hardening come up normally. Harden first, then
install apps.

## Repository layout

```
hardenix/
├── linuxharden.sh          # the engine — single-file bash, no framework
├── profiles/               # one YAML per distro: SCAP profile IDs, OVAL feed,
│                           #   backup dirs, exclusions, hooks
├── docs/                   # ← you are here: architecture & internals
├── todo.md                 # single planning doc (Turkish): backlog, tests
├── reports/                # generated scan output (gitignored)
├── README.md / README_TR.md
└── LICENSE                 # GPL v3
```

## Design principles

1. **Single-file engine.** No runtime dependencies beyond bash, python3, and the
   distro's OpenSCAP packages (SCAP content is downloaded from GitHub where the
   distro ships none); python3 replaces `bzip2`/`gzip`/XML tooling so the
   script works on minimal images.
2. **Profiles are data, not code.** Distro differences (package names, SCAP
   datastream path, profile IDs, OVAL feed URL, excluded rules) live in
   `profiles/*.yml`. The script still carries a few distro workarounds of its own
   (PAM quality on Debian, packaged defaults on openSUSE, the CVE evaluators) and
   the Arch fallback.
3. **Everything reversible.** Every mutating path has a recorded inverse (open gaps: `todo.md`);
   `--unapply` restores the *exact* pre-apply state (including deleting files the
   hardening created), keeping only installed applications.
4. **Additive evolution.** Features arrive as new flags/modes phased in
   `todo.md`, each with its own test gate; existing modes are not
   restructured.
