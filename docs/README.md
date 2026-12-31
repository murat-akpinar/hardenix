# hardenix — Documentation

Architecture and internals documentation for the hardening script.

| Document | Covers | Status of what it describes |
|----------|--------|------------------------------|
| [usage.md](usage.md) / [usage_TR.md](usage_TR.md) | User reference: every flag, exit codes, profiles, backups, reports, CVE scanning | **Shipped** |
| [architecture.md](architecture.md) | The big picture: components, security layers, data flows, golden-image workflow | **Shipped**; planned parts are marked 🔜 |
| [test-results.md](test-results.md) / [test-results_TR.md](test-results_TR.md) | Scores, CVE and dead-man results on real VMs, and what is untested | **Shipped** |
| [script-internals.md](script-internals.md) | How `linuxharden.sh` works inside: pipeline, mode flows, backup/revert contract, profiles | **Shipped** |

Conventions used throughout:

- ✅ = implemented and tested on real machines
- 🔜 = designed and approved, not yet built
- Paths like `run_apply()` refer to functions in `linuxharden.sh`.

The short introduction is the main [README.md](../README.md) /
[README_TR.md](../README_TR.md); `usage.md` holds the details behind it, and the
other documents explain *how the system is built and why*.
