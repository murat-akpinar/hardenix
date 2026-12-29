# CLAUDE.md

Working rules for AI agents. Decisions live in [docs/](docs/README.md) and
[todo.md](todo.md) — read those when a task touches them, not up front.

**hardenix** — OpenSCAP-based Linux hardening + CVE management. One bash script
(`linuxharden.sh`, version in `SCRIPT_VERSION`) driven by per-distro YAML profiles.
Layers: compliance (`--scan-compliance` / `--apply` / `--unapply`), Lynis audit
(`--scan-lynis`), CVE (`--scan-cve` / `--fix-cve`); `--scan` = combined posture.
A fleet web UI (FastAPI + Celery, `webui/`) is planned: todo.md § 3.

Chat with the maintainer in **Turkish**. Everything committed is **English**,
except `todo.md` (Turkish planning).

## Hard invariants — never break without an explicit decision

1. **Runs as root on live systems.** `--scan*` and `--dry-run` are strictly
   read-only. A scan that writes to the target is a defect.
2. **Backup → apply → verify.** `--unapply` restores the exact pre-apply state:
   configs byte-for-byte, service enable state, packages the remediation removed.
   It deliberately does not remove packages the remediation added.
3. **Never weaken remote safety** as a side effect: dead-man switch
   (`--deadman`/`--confirm`), `detect_active_services()`, SSH-lockout warnings.
4. **Every prompt goes through `confirm()`** and honours `--yes`. Never read stdin
   directly — it blocks unattended apply.
5. **Additive changes.** New capability = new mode or flag; existing flows untouched.
6. **Web UI work never modifies `linuxharden.sh`** (sole exception: `--version` output).
7. **Bump `SCRIPT_VERSION`** in the same commit as any user-visible behavior change.
8. **Single file, distro deps only:** bash 5, coreutils, python3 + PyYAML, the
   package manager. No new runtime dependency without asking; no module split.

Before adding a feature, check todo.md § P3 (kasıtlı yapılmayanlar). Listed = no,
unless the maintainer reverses it and the reversal is recorded in `todo.md`.

## Workflow

1. Write the code, then **review your own diff**: invariants above, read-only modes
   still read-only, unguarded commands under `set -e`, version bump.
2. Gates — all must pass:
   ```sh
   bash -n ./linuxharden.sh && shellcheck --severity=warning ./linuxharden.sh && python3 scripts/check-docs.py
   ```
3. Green gates ≠ working. Behavioral changes need the VM smoke cycle (below);
   report what you actually saw, with numbers. Never say "done" untested.
4. Commit; check off the `todo.md` item **in the same commit**.
5. `git cliff -o CHANGELOG.md` → separate commit `chore(changelog): update`.
6. Push once, at the end — and only when the maintainer asks.

Same gate or test still red after two fixes: stop, report what was tried, and ask.
A new `# shellcheck disable` or a looser gate needs the maintainer's yes.

New user-visible flag → update `usage()`, `README.md`, `README_TR.md`,
`docs/script-internals.md` in the same commit. Multi-step work → plan as a section
in `todo.md` first (phases, each with a test gate + commit message).

## Summary when an item is done

End a finished `todo.md` item with this, in the language of the conversation:

```
**Done:** ...
**Changed files:** ...
**Verification:** <command> → <result>; anything not checked is named here as not checked
**Riskiest:** <the change hardest to undo if wrong, and what checked it; "none" if a revert undoes it all>
**Handled:** <suggestions fixed now, or added to `todo.md`>
**Asked:** <decisions put to the maintainer, with the answer>
**Next item:** ...

✅ Item done — commit and changelog done, <pushed | not pushed, waiting for you to ask>. You can /clear.
```

The last line names only the steps that really happened; a half-finished item does not get it.

## Smoke cycle (snapshot-restorable VM only — never on the dev machine)

```sh
sudo bash linuxharden.sh --scan                   # baseline (Ubuntu 24.04 L2 ≈ 65 %)
sudo bash linuxharden.sh --dry-run
sudo bash linuxharden.sh --apply --level 1 --yes  # takes a backup
sudo bash linuxharden.sh --scan                   # must rise (≈ 93 %)
sudo bash linuxharden.sh --unapply --yes
sudo bash linuxharden.sh --scan                   # back to baseline (≈ 65-67 %)
```
A second `--apply` must change nothing, and `--unapply` after it must still restore
the original state.

Full procedure: todo.md § 4. Leave the box clean (unapply or restore snapshot).

## Commits

Conventional Commits, mandatory — `cliff.toml` drops anything else from the changelog.
`<type>(<scope>): <subject>` — English, imperative, lowercase, no period.

- types: `feat fix docs refactor perf style test chore ci revert`
- scopes: `scan scan-cve scan-lynis apply unapply backup profiles install detect docs`
- breaking: `feat(apply)!: ...` + `BREAKING CHANGE:` footer
- **No AI attribution anywhere** — no `Co-Authored-By: Claude`, no "Generated with",
  no 🤖. Don't touch git `user.name`/`user.email`.

## Bash style

- `set -euo pipefail` everywhere. Guard commands that may fail: `grep -c … || true`,
  `cmd || return 1`. A bare `[[ ]] && x=y` as a function's last line kills the script.
- Return values → stdout; human output → stderr (`>&2`) when captured via `$(…)`.
- Use `log_info/warn/error`, `log_section`, `confirm`, `_spin` — no raw `echo` status.
- Quote everything; `[[ ]]` over `[ ]`. Modes are `run_*()` dispatched flat from `main()`.
- Few comments: only invariants, deliberate deviations, distro traps.
- No fallback that hides a failure: a failed scan or download never reads as zero findings.

## Security

- SSH, auth, secrets or feed changes are security changes: state what an attacker
  gains if it is wrong.
- Feeds: HTTPS only, vendor-controlled hosts, parsed never executed.
- Outside text (feeds, package names, API replies) is stripped of control characters
  before it reaches the terminal or a log.
- Profile hooks run as root — profiles are trusted input; never accept remote YAML.
- Never log secrets. Never disable SELinux/AppArmor; never restore
  `/etc/selinux/targeted` raw from a backup (bricked a box — `a6d7828`).

## Map

| Path | What |
|------|------|
| `linuxharden.sh` | The tool. `main()` at the bottom dispatches `run_*` modes (+ `run_*_arch` fallbacks). |
| `profiles/*.yml` | One per distro; parsed by `parse_conf()`; auto-picked as `${DISTRO_ID}-${DISTRO_VERSION}.yml`. |
| `todo.md` | Status · backlog P0–P3 · Web UI plan (binding) · test procedure · archive. |
| `docs/` | Target-state architecture; marks ✅ shipped vs 🔜 planned. Keep in sync with modes. |
| `CHANGELOG.md` | Generated by `git cliff`. Never edit by hand. |
| `README.md` / `README_TR.md` | Keep both in sync. |

## Gotchas

- Debian/Fedora have no CIS profile in SSG → ANSSI BP-028 / OSPP; `--level 2|1`
  means strict|light, not CIS levels.
- Rocky/Alma `--scan-cve` uses `dnf updateinfo` (`scan_cve_dnf()`), not OVAL (over-reports).
- SSG only masks services present at apply time → harden first, install apps after.
- `detect_active_services()` auto-excludes service rules off-TTY; prompts on a TTY.
- `.gitattributes` forces LF on `*.sh`/`*.yml` — a CRLF script fails opaquely.
- `reports/`, `.claude/` are gitignored.
