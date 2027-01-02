#!/bin/bash

set -euo pipefail

readonly SCRIPT_VERSION="1.29.16"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly SCRIPT_DIR
# How to tell the operator to re-run us. `basename "$0"` is wrong: it yields a
# bare "linuxharden.sh" whatever the invocation, and that name is not on $PATH,
# so every printed recovery command failed when pasted. Absolute path so it works
# from any cwd, and via `bash` so it survives a lost executable bit (this repo is
# also checked out on Windows).
SELF_CMD="bash ${SCRIPT_DIR}/$(basename "${BASH_SOURCE[0]}")"
readonly SELF_CMD
# Pinned SSG release used when the GitHub API cannot be reached, and quoted in
# the "distro package too old" hint so that message names a real version.
readonly SSG_FALLBACK_VER="0.1.83"
readonly BACKUP_BASE="/var/lib/linuxharden"
# Reports used to land in "$(pwd)/reports", which meant a cron or systemd run
# (cwd=/) tried to write /reports, and --last could not find yesterday's scan
# unless you happened to stand in the same directory. Fixed location, with
# --report-dir for anyone who wants it elsewhere. Set for real in parse_args().
REPORT_DIR="/var/lib/linuxharden/reports"
TMP_DIR=""              # created on demand by ensure_tmpdir(); removed by the EXIT trap
readonly STATE_FILE="/var/lib/linuxharden/applied_level"   # records the applied hardening level
readonly LYNIS_REPORT_DAT="/var/log/lynis-report.dat"   # written by `lynis audit system`
readonly LOG_DIR="/var/lib/linuxharden/logs"   # one run-<ts>-<pid>.log per root run
LOG_FD=""                              # all log writes go here; empty = not logging

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; CYAN='\033[0;36m'; NC='\033[0m'; BOLD='\033[1m'

# Runtime flags
MODE="" REPORT_FORMAT="" LOCAL_CONF="" CONF_FILE=""
DRY_RUN=false
ASSUME_YES=false        # --yes / --non-interactive: skip confirmation prompts
MIN_SCORE=""            # --min-score N: exit non-zero if scan score < N
FAIL_ON=""              # --fail-on SEV: exit 2 if a pending CVE is at least this severe
DEADMAN_MIN=""          # --deadman N: auto-revert N min after apply unless --confirm
FIPS_KEYS_ONLY=false    # set by protect_ssh_keys() when the FIPS policy is going to run
BACKUP_KEEP=5           # --keep N: backups to retain after an apply; 0 = keep all
REPORT_KEEP=30          # --keep N also sets this: runs kept per report kind
OSCAP_TIMEOUT=60        # --timeout N: minutes per oscap run before it is killed; 0 = none
REVERT_FAILED=false     # set by revert_hardening(): some step did not restore
SCHEDULE=""             # --schedule WHEN: OnCalendar expression of the scan timer
AUTO_UPDATES=""         # --auto-updates on|off
UNAPPLY_FROM=""         # --from TS: --unapply this backup instead of `latest`
REFRESH_FEED=false      # --refresh-feed: ignore the 24h OVAL cache
WITH_EPEL=false         # --with-epel: let --install add EPEL (RHEL: lynis lives there)
DEFER_MIN_SCORE=false   # true during --scan (combined): gate runs after all layers
LAST_SCAN_ARF=""        # set by run_scan; consumed by run_scan_full's final gate
FULL_OUTPUT=false       # --full: never trim listings to the terminal height
TERM_ROWS=0             # set once by detect_term_rows(); 0 = not a TTY, never trim
TERM_COLS=0             # ditto for width; 0 = not a TTY, posture box uses its default
COMBINED_SCAN=false     # true during --scan: layers feed one posture box instead
                        # of each printing its own summary
COMPACT=false           # true during --scan on a terminal: one-line sections,
                        # secondary detail lines dropped
POSTURE_STATS=""        # key=value file the layers write; read by the posture box
                        # and by append_history().
                        # A file, not globals: the optional layers run in subshells.
readonly DEADMAN_UNIT="hardenix-deadman"
readonly DEADMAN_DIR="/etc/systemd/system"
readonly DEADMAN_STAMP="/var/lib/systemd/timers/stamp-hardenix-deadman.timer"
readonly SCAN_UNIT="hardenix-scan"               # --schedule; lives in DEADMAN_DIR too
readonly SCAN_DIR="${BACKUP_BASE}/scheduled"     # root-only script + profile it runs
readonly DEADMAN_COPY="${BACKUP_BASE}/deadman"    # the same for the dead-man revert
readonly SCAN_STAMP="/var/lib/systemd/timers/stamp-hardenix-scan.timer"
readonly UPDATE_UNIT="hardenix-updates"          # --auto-updates on dnf/zypper; lives in DEADMAN_DIR too
readonly UPDATE_APT_CONF="/etc/apt/apt.conf.d/hardenix-updates"   # letters sort last, so it wins
# Backups and reverts skip everything of ours by name: none of it is hardening.
readonly OWN_FILES="hardenix-*"
# ENV_PROFILE is the internal key into scap.profiles; it is driven solely by --level.
# Default: level 2 (strict). --level 1 switches to the basic baseline, stig to DISA STIG.
ENV_PROFILE="production"
SEC_LEVEL="2" SEC_LEVEL_LABEL="CIS Level 2 (strict)"
ONLY_SEVERITY=""         # --only-severity: apply only the rules of this severity

# Populated by parse_conf
# Extra dnf options for every security query and upgrade (see detect_distro).
DNF_SEC_OPTS=()
PKG_MANAGER="" OSCAP_PKG="" SSG_PKG="" XML_PATH="" PROFILE_ID=""
META_DISTRO="" META_VERSION=""   # meta.distro / meta.version — sanity-check --conf
LYNIS_PKG=""            # packages.lynis (default: lynis) — for --install / --scan-lynis
OVAL_URL=""             # scap.oval_url: vendor CVE/OVAL feed for --scan-cve
ONE_BASELINE=false BACKUP_DIRS="" EXCLUSION_RULES="" EXCLUSION_SERVICES="" EXCLUSION_PATHS=""
HOOK_PRE="" HOOK_POST="" HOOK_ROLLBACK=""

# Set after parse_conf + setup_tailoring
ACTIVE_PROFILE_ID="" TAILORING_FILE=""

# ── Logging ───────────────────────────────────────────────────────────────────

# Append one colourless, timestamped line to the run log. Status lines only —
# stdout is never tee'd: a pipe there would flip every `-t 1` check (spinner,
# terminal sizing) and change what a run prints.
_logf() {
    [[ -n "$LOG_FD" ]] || return 0
    local m; m=$(printf '%s' "$2" | sed 's/\\033\[[0-9;]*m//g')
    m=${m//[[:cntrl:]]/}
    printf '%(%F %T)T %s %s\n' -1 "$1" "$m" 1>&"$LOG_FD" 2>/dev/null || true
}
log_info()    { echo -e "${GREEN}[✓]${NC} $1"; _logf INFO "$1"; }
log_warn()    { echo -e "${YELLOW}[!]${NC} $1"; _logf WARN "$1"; }
log_error()   { echo -e "${RED}[✗]${NC} $1" >&2; _logf ERROR "$1"; }

# External text (feeds, package names, tool output) is stripped of control
# characters, C1 included, before it reaches the terminal. Keeps tab and newline.
strip_ctl() { LC_ALL=C sed 's/\xc2[\x80-\x9f]//g; s/[\x00-\x08\x0b-\x1f\x7f]//g'; }

# Spinner: _spin <pid> <message> — shows animated progress while pid is running
_spin() {
    local pid=$1 msg=$2
    # Non-interactive (pipe, CI, log file): print message once, no animation.
    # NOTE: must return 0 — oscap exits 2 when rules fail, and under
    # `set -e` a non-zero return from this bare call would abort the script.
    if [[ "$TERM_ROWS" -eq 0 ]]; then    # not -t 1: survive_hangup() pipes stdout
        printf "  %s\n" "$msg"
        wait "$pid" 2>/dev/null || true
        return 0
    fi
    local frames=('|' '/' '-' '\') i=0
    while kill -0 "$pid" 2>/dev/null; do
        printf "\r  ${CYAN}[%s]${NC}  %s" "${frames[i % 4]}" "$msg"
        i=$((i + 1))
        sleep 0.12
    done
    printf "\r%-72s\r" ""
}
log_section() {
    _logf "==" "$1"
    # In compact mode a rule takes one row, not four — three layers of --scan
    # would otherwise spend a dozen rows of a 24-row console on decoration.
    if [[ "$COMPACT" == true ]]; then
        echo -e "${BLUE}${BOLD}▸ $1${NC}"
        return
    fi
    echo ""
    echo -e "${BLUE}${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo -e "${BLUE}${BOLD}  $1${NC}"
    echo -e "${BLUE}${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
}

# Secondary information — paths, profile ids, feed URLs. Worth printing normally;
# dropped in compact mode, where the posture box already carries the report path.
log_detail() {
    [[ "$COMPACT" == true ]] && return 0
    log_info "$1"
}

# Vertical breathing room; nothing to breathe with on a 24-row console.
log_gap() {
    [[ "$COMPACT" == true ]] && return 0
    echo ""
}

# Create the private scratch dir on first use. The old fixed /tmp/linuxharden_$$
# was guessable and this script runs as root — a symlink pre-planted there would
# have redirected root's writes. mktemp -d gives an unpredictable 0700 dir.
ensure_tmpdir() {
    [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]] && return 0
    TMP_DIR=$(mktemp -d "/tmp/linuxharden.XXXXXXXX")
}

# ── Terminal Awareness ────────────────────────────────────────────────────────
# Rows on the terminal, or 0 when output is not a TTY. 0 means "no limit": a
# redirect, a pipe or CI must keep getting the complete listing, because that is
# what ends up in a log or a report. Same TTY-vs-pipe split _spin() already uses.
#
# This MUST run from main(), never from inside $( ): command substitution makes
# stdout a pipe, so `-t 1` there is always false and every listing would look
# unbounded. That is exactly how the first version of this silently did nothing.
detect_term_rows() {
    if [[ ! -t 1 ]]; then TERM_ROWS=0; TERM_COLS=0; return 0; fi
    local h="" w=""
    h=$(tput lines 2>/dev/null || true)
    [[ "$h" =~ ^[0-9]+$ ]] || h=$(stty size 2>/dev/null | awk '{print $1}' || true)
    [[ "$h" =~ ^[0-9]+$ ]] || h=24
    TERM_ROWS="$h"
    w=$(tput cols 2>/dev/null || true)
    [[ "$w" =~ ^[0-9]+$ ]] || w=$(stty size 2>/dev/null | awk '{print $2}' || true)
    [[ "$w" =~ ^[0-9]+$ ]] || w=80
    TERM_COLS="$w"
}

term_height() {
    if [[ "$FULL_OUTPUT" == true ]]; then echo 0; return 0; fi
    echo "$TERM_ROWS"
}

# Record a metric for the posture box and history.jsonl. No-op outside --scan*.
stat_put() {
    _logf STAT "$1=$2"   # every layer's result counts land in the run log too
    [[ -n "$POSTURE_STATS" ]] || return 0
    printf '%s=%s\n' "$1" "$2" >> "$POSTURE_STATS"
}

banner() {
    # The ASCII art is 10 of the 24 rows on a plain console. Keep it where there
    # is room; fall back to one line where every row counts. Reads TERM_ROWS
    # directly rather than term_height(): --full asks for complete findings, not
    # for the logo.
    if [[ "$TERM_ROWS" -ne 0 && "$TERM_ROWS" -lt 30 ]]; then
        echo -e "${CYAN}${BOLD}hardenix${NC} ${BOLD}v${SCRIPT_VERSION}${NC} — OpenSCAP-based hardening"
        return
    fi
    echo -e "${CYAN}${BOLD}"
    echo "  ██╗  ██╗ █████╗ ██████╗ ██████╗ ███████╗███╗   ██╗██╗██╗  ██╗"
    echo "  ██║  ██║██╔══██╗██╔══██╗██╔══██╗██╔════╝████╗  ██║██║╚██╗██╔╝"
    echo "  ███████║███████║██████╔╝██║  ██║█████╗  ██╔██╗ ██║██║ ╚███╔╝ "
    echo "  ██╔══██║██╔══██║██╔══██╗██║  ██║██╔══╝  ██║╚██╗██║██║ ██╔██╗ "
    echo "  ██║  ██║██║  ██║██║  ██╗██████╔╝███████╗██║ ╚████║██║██╔╝ ██╗"
    echo "  ╚═╝  ╚═╝╚═╝  ╚═╝╚═╝  ╚═╝╚═════╝ ╚══════╝╚═╝  ╚═══╝╚═╝╚═╝  ╚═╝"
    echo -e "${NC}"
    echo -e "  ${BOLD}Linux Hardening Script v${SCRIPT_VERSION}${NC} — powered by OpenSCAP"
    echo ""
}

# `--help` shows the five modes and five options that cover almost every run;
# `--help all` shows the complete surface. The short form is kept at 22 printed
# rows on purpose: it has to fit a 24-row physical console, the same constraint
# that shapes the scan output. The banner is printed *after* parse_args(), so
# neither help screen carries the ASCII art.
usage() {
    local me; me="./$(basename "$0")"
    echo -e "${BOLD}Usage:${NC} ${me} <mode> [options]"
    echo ""
    echo -e "${BOLD}Modes${NC}"
    echo "  --install      Install the scan engines (OpenSCAP + SCAP content + Lynis)"
    echo "  --scan         Posture scan: compliance + Lynis audit + known CVEs"
    echo "  --apply        Harden this system (takes a backup first)"
    echo "  --unapply      Revert to the pre-apply state"
    echo "  --fix-cve      Install pending security updates"
    echo ""
    echo -e "${BOLD}Options${NC}"
    echo "  --level <n>    Hardening level: 1 = basic, 2 = strict (default), stig = DISA STIG"
    echo "  --dry-run      Show what --apply would change, change nothing"
    echo "  --yes          Assume yes for every prompt (CI / unattended)"
    echo "  --deadman <m>  Auto-revert after <m> minutes unless --confirm arrives"
    echo "  --confirm      Keep the hardening — cancels a pending auto-revert"
    echo ""
    echo -e "${BOLD}Examples${NC}"
    echo "  sudo ${me} --install"
    echo "  sudo ${me} --scan"
    echo "  sudo ${me} --apply --level 1 --deadman 15   # safe remote apply"
    echo ""
    echo -e "Every mode and option:  ${BOLD}${me} --help all${NC}"
    # Usage on request exits 0; `no mode given` must exit non-zero, otherwise a
    # bare invocation looks like a successful run to CI.
    exit "${1:-0}"
}

usage_full() {
    local me; me="./$(basename "$0")"
    echo -e "${BOLD}Usage:${NC} ${me} <mode> [options]"
    echo ""
    echo -e "${BOLD}Modes${NC}"
    echo "  --install            Install the scan engines (OpenSCAP, SCAP content, Lynis)"
    echo "  --scan               Posture scan: compliance + Lynis audit + known CVEs"
    echo "  --apply              Harden this system (takes a backup first)"
    echo "  --unapply            Revert to the pre-apply state (keeps OpenSCAP installed)"
    echo "  --fix-cve            Install pending security updates"
    echo "  --auto-updates <on|off>  Install security updates every day by itself"
    echo "  --uninstall          Revert hardening, then remove OpenSCAP + SCAP packages"
    echo ""
    echo -e "${BOLD}Options${NC}"
    echo "  --level <1|2|stig>   Hardening level: 1 = basic, 2 = strict (default), stig"
    echo "  --only-severity high With --apply or --dry-run: only the high-severity rules"
    echo "  --dry-run            Show what --apply would change, change nothing"
    echo "  --yes                Assume yes for every prompt (CI / unattended)"
    echo "  --deadman <min>      Auto-revert after <min> minutes unless --confirm arrives"
    echo "  --confirm            Keep the hardening — cancels a pending auto-revert"
    echo "  --from <timestamp>   With --unapply: restore that backup, not the latest"
    echo ""
    echo -e "${BOLD}Run a single layer${NC}"
    echo "  --scan-compliance    Compliance scan only (OpenSCAP)"
    echo "  --scan-lynis         Lynis audit only: hardening index (0-100) + warnings"
    echo "  --scan-cve           Known-CVE scan only (vendor OVAL feed / dnf errata)"
    echo "  --last               Reprint the last scan's box without scanning again"
    echo "  --diff               Rules the apply fixed or broke (before/after, no scan)"
    echo "  --schedule <when>    Run --scan from a systemd timer: daily | weekly | OnCalendar"
    echo "  --unschedule         Remove that timer"
    echo "  --install-openscap   Install only OpenSCAP + SCAP content"
    echo "  --install-lynis      Install only Lynis"
    echo ""
    echo -e "${BOLD}Reporting and CI${NC}"
    echo "  --format <type>      Report format: html | json | both (default: html;"
    echo "                       with --schedule: json)"
    echo "  --min-score <N>      Exit 2 if the compliance score is below N (CI gate)"
    echo "  --fail-on <severity> Exit 2 if a pending CVE is at least this severe (CI gate):"
    echo "                       critical | high | medium | low; with --scan, --scan-cve"
    echo "                       or --schedule"
    echo "  --full               Print every finding instead of trimming to the screen"
    echo "  --version            Print the version, nothing else (one line, no root)"
    echo ""
    echo -e "${BOLD}Tuning${NC}"
    echo "  --keep <N>           Keep the newest N backups (default: 5) and, on scans and"
    echo "                       dry runs, N reports of each kind (default: 30); 0 = all"
    echo "  --timeout <min>      Kill an oscap run after N minutes, exit 1 (default: 60, 0 = none)"
    echo "  --refresh-feed       Re-download the OVAL feed instead of using the 24h cache"
    echo "  --conf <file>        Use a local .yml profile instead of the bundled one"
    echo "  --report-dir <dir>   Report location (default /var/lib/linuxharden/reports)"
    echo "  --with-epel          Let --install enable EPEL on RHEL (lynis lives there)"
    echo ""
    echo -e "${BOLD}Hardening levels${NC}"
    echo "  1  Basic, practical hardening — safe for everyday servers"
    echo "  2  Strict hardening for high-security / regulated environments (default)"
    echo "  stig  DISA STIG — RHEL/Rocky/Alma and Ubuntu only; the most invasive one"
    echo "  Debian 12 uses ANSSI BP-028 instead of CIS; there level 2 means the"
    echo "  strict baseline and level 1 the light one."
    echo ""
    echo -e "${BOLD}Examples${NC}"
    echo "  sudo ${me} --install                      # first run, once"
    echo "  sudo ${me} --scan                         # where do we stand?"
    echo "  sudo ${me} --dry-run --level 1            # what would change?"
    echo "  sudo ${me} --apply --level 1 --deadman 15 # safe remote apply"
    echo "  sudo ${me} --confirm                      # still online — keep it"
    echo "  sudo ${me} --unapply                      # roll everything back"
    echo "  sudo ${me} --scan --min-score 90 --yes    # CI gate"
    echo "  sudo ${me} --schedule daily --fail-on high # scan every day"
    echo ""
    echo -e "${BOLD}Exit codes${NC}"
    echo "  0  success        1  error or usage        2  --min-score / --fail-on gate not met"
    exit 0
}

# A usage error has to stay readable on a console with no scrollback: dumping the
# whole help here would scroll the error message itself off the top of the screen.
usage_error() {
    log_error "$1"
    {
        echo ""
        echo "  Modes:  --install  --scan  --apply  --unapply  --fix-cve"
        echo "  Help:   ${SELF_CMD} --help"
    } >&2
    exit 1
}

# Prompt for confirmation unless --yes was given. Returns 0 to proceed.
# Usage: confirm "Question text" || { log_warn "Aborted."; exit 0; }
confirm() {
    local prompt="$1"
    if [[ "$ASSUME_YES" == true ]]; then
        log_info "${prompt} [--yes]"
        return 0
    fi
    echo -n "  ${prompt} [y/N] "
    local answer=""
    # EOF with nothing typed is an unattended run without --yes, not a "no":
    # exit 0 there made CI report a successful apply.
    if ! read -r answer && [[ -z "$answer" ]]; then
        echo ""
        log_error "No answer on stdin — nothing was changed. Use --yes for unattended runs."
        exit 1
    fi
    _logf ASK "${prompt} → ${answer:-<empty>}"
    [[ "${answer,,}" == "y" ]]
}

# ── Argument Parsing ──────────────────────────────────────────────────────────

# Reject a second, conflicting mode. `--scan --apply` used to silently win with
# the last flag on the line — a typo away from mutating a system the operator
# only meant to scan.
set_mode() {
    if [[ -n "$MODE" && "$MODE" != "$1" ]]; then
        log_error "Conflicting modes: --${MODE//_/-} and --${1//_/-} — pick one."
        exit 1
    fi
    MODE="$1"
}

# Guard a value-taking option. Without this a trailing `--level` makes the loop's
# `shift` run past the end, which under `set -e` kills the script with no message.
require_val() {
    if [[ -z "${2:-}" || "${2:-}" == --* ]]; then
        log_error "Option $1 requires a value."
        exit 1
    fi
}

parse_args() {
    # No arguments is the same error as "no mode specified" — print help, exit 1.
    if [[ $# -eq 0 ]]; then usage 1; fi

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --scan)      set_mode "scan" ;;
            --scan-compliance)  set_mode "scan_compliance" ;;
            --scan-cve)  set_mode "scan_cve" ;;
            --scan-lynis)       set_mode "scan_lynis" ;;
            --fix-cve)   set_mode "fix_cve" ;;
            --install)   set_mode "install" ;;
            --install-openscap) set_mode "install_openscap" ;;
            --install-lynis)    set_mode "install_lynis" ;;
            --uninstall) set_mode "uninstall" ;;
            --apply)     set_mode "apply" ;;
            --unapply)   set_mode "unapply" ;;
            --dry-run)   DRY_RUN=true ;;
            --confirm)   set_mode "confirm" ;;
            --deadman)   require_val "$1" "${2:-}"; DEADMAN_MIN="$2"; shift ;;
            --yes|--non-interactive) ASSUME_YES=true ;;
            --full)      FULL_OUTPUT=true ;;
            --refresh-feed) REFRESH_FEED=true ;;
            --with-epel) WITH_EPEL=true ;;
            --report-dir) require_val "$1" "${2:-}"; REPORT_DIR="$2"; shift ;;
            --last)      set_mode "show_last" ;;
            --diff)      set_mode "diff" ;;
            --schedule)  require_val "$1" "${2:-}"; set_mode "schedule"; SCHEDULE="$2"; shift ;;
            --unschedule) set_mode "unschedule" ;;
            --auto-updates) require_val "$1" "${2:-}"; set_mode "auto_updates"; AUTO_UPDATES="$2"; shift ;;
            --keep)      require_val "$1" "${2:-}"; BACKUP_KEEP="$2"; REPORT_KEEP="$2"; shift ;;
            --timeout)   require_val "$1" "${2:-}"; OSCAP_TIMEOUT="$2"; shift ;;
            --from)      require_val "$1" "${2:-}"; UNAPPLY_FROM="$2"; shift ;;
            --min-score) require_val "$1" "${2:-}"; MIN_SCORE="$2"; shift ;;
            --fail-on)   require_val "$1" "${2:-}"; FAIL_ON="$2"; shift ;;
            --level)     require_val "$1" "${2:-}"; SEC_LEVEL="$2"; shift ;;
            --only-severity) require_val "$1" "${2:-}"; ONLY_SEVERITY="$2"; shift ;;
            --format)    require_val "$1" "${2:-}"; REPORT_FORMAT="$2"; shift ;;
            --conf)      require_val "$1" "${2:-}"; LOCAL_CONF="$2"; shift ;;
            --version)   echo "$SCRIPT_VERSION"; exit 0 ;;
            --help|-h)
                # `--help all` (or `--help full`) opens the complete surface.
                if [[ "${2:-}" == "all" || "${2:-}" == "full" ]]; then usage_full; fi
                usage
                ;;
            *) usage_error "Unknown option: $1" ;;
        esac
        shift
    done

    if [[ "$DRY_RUN" == true && -z "$MODE" ]]; then MODE="apply"; fi
    if [[ -z "$MODE" ]]; then usage_error "No mode specified."; fi

    if [[ -z "$REPORT_FORMAT" ]]; then
        REPORT_FORMAT="html"
        if [[ "$MODE" == "schedule" ]]; then REPORT_FORMAT="json"; fi
    fi
    case "$REPORT_FORMAT" in
        html|json|both) ;;
        *) log_error "Invalid --format: $REPORT_FORMAT (use: html | json | both)"; exit 1 ;;
    esac

    # Bash reads a leading zero as octal: --min-score 090 passed at any score.
    local v
    for v in MIN_SCORE BACKUP_KEEP REPORT_KEEP OSCAP_TIMEOUT DEADMAN_MIN; do
        if [[ "${!v}" =~ ^0+([0-9]+)$ ]]; then printf -v "$v" '%s' "${BASH_REMATCH[1]}"; fi
    done

    if [[ -n "$MIN_SCORE" && ! "$MIN_SCORE" =~ ^([0-9]{1,2}|100)$ ]]; then
        log_error "Invalid --min-score: $MIN_SCORE (use an integer 0-100)"; exit 1
    fi

    if [[ -n "$MIN_SCORE" && "$MODE" == "scan_lynis" ]]; then
        log_warn "--min-score has no effect with --scan-lynis (no compliance score) — ignoring."
        MIN_SCORE=""
    fi

    if [[ -n "$FAIL_ON" ]]; then
        case "$FAIL_ON" in
            critical|high|medium|low) ;;
            *) log_error "Invalid --fail-on: $FAIL_ON (use: critical | high | medium | low)"; exit 1 ;;
        esac
        if [[ "$MODE" != "scan" && "$MODE" != "scan_cve" && "$MODE" != "schedule" ]]; then
            log_error "--fail-on only applies to --scan, --scan-cve and --schedule."; exit 1
        fi
    fi

    if [[ -n "$AUTO_UPDATES" && "$AUTO_UPDATES" != on && "$AUTO_UPDATES" != off ]]; then
        log_error "Invalid --auto-updates: $AUTO_UPDATES (use: on | off)"; exit 1
    fi

    if [[ -n "$ONLY_SEVERITY" ]]; then
        if [[ "$ONLY_SEVERITY" != high ]]; then
            log_error "Invalid --only-severity: $ONLY_SEVERITY (use: high)"; exit 1
        fi
        if [[ "$MODE" != "apply" ]]; then
            log_error "--only-severity only applies to --apply and --dry-run."; exit 1
        fi
    fi

    if [[ ! "$BACKUP_KEEP" =~ ^[0-9]+$ ]]; then
        log_error "Invalid --keep: $BACKUP_KEEP (use a non-negative integer; 0 keeps everything)"; exit 1
    fi
    if [[ ! "$OSCAP_TIMEOUT" =~ ^[0-9]+$ ]]; then
        log_error "Invalid --timeout: $OSCAP_TIMEOUT (minutes, non-negative integer; 0 disables)"; exit 1
    fi

    if [[ -n "$DEADMAN_MIN" ]]; then
        if [[ ! "$DEADMAN_MIN" =~ ^[0-9]+$ || "$DEADMAN_MIN" -lt 1 ]]; then
            log_error "Invalid --deadman: $DEADMAN_MIN (use a positive integer, minutes)"; exit 1
        fi
        if [[ "$MODE" != "apply" ]]; then
            log_error "--deadman only applies to --apply."; exit 1
        fi
    fi

    # Strict shape, not just existence: the value becomes a path whose tarball
    # root extracts over /etc — `../` must never get that far.
    if [[ -n "$UNAPPLY_FROM" ]]; then
        if [[ ! "$UNAPPLY_FROM" =~ ^[0-9]{8}_[0-9]{6}$ ]]; then
            log_error "Invalid --from: $UNAPPLY_FROM (a backup timestamp, e.g. 20261204_203042)"; exit 1
        fi
        if [[ "$MODE" != "unapply" ]]; then
            log_error "--from only applies to --unapply."; exit 1
        fi
    fi

    # --level picks the strict vs. basic baseline and maps onto the scap.profiles keys.
    case "$SEC_LEVEL" in
        1) ENV_PROFILE="development"; SEC_LEVEL_LABEL="CIS Level 1 (basic)" ;;
        2) ENV_PROFILE="production";  SEC_LEVEL_LABEL="CIS Level 2 (strict)" ;;
        stig) ENV_PROFILE="stig";     SEC_LEVEL_LABEL="DISA STIG" ;;
        *) log_error "Invalid --level: $SEC_LEVEL (use: 1 | 2 | stig)"; exit 1 ;;
    esac

    if [[ "$DRY_RUN" == true && "$MODE" != "apply" ]]; then
        # Never "ignore and carry on": the operator asked for no changes, and
        # --unapply --dry-run --yes would really revert the box.
        log_error "--dry-run only applies to --apply — nothing was run."; exit 1
    fi
}

# ── Root Check ────────────────────────────────────────────────────────────────

check_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root."
        echo -e "  Try: ${BOLD}sudo ${SELF_CMD} $*${NC}"
        exit 1
    fi
}

# ── Distro Detection ──────────────────────────────────────────────────────────

detect_distro() {
    [[ ! -f /etc/os-release ]] && { log_error "/etc/os-release not found."; exit 1; }

    # shellcheck source=/dev/null
    source /etc/os-release
    DISTRO_ID="${ID,,}"
    DISTRO_VERSION="${VERSION_ID:-rolling}"
    DISTRO_PRETTY="${PRETTY_NAME:-$ID}"
    DISTRO_VERSION_MAJOR="${DISTRO_VERSION%%.*}"

    # Amazon Linux locks its repos to the installed release: without this a box
    # that is behind sees no newer advisory and reads as "0 CVEs".
    if [[ "$DISTRO_ID" == amzn ]]; then DNF_SEC_OPTS=(--releasever=latest); fi

    log_info "Detected: ${DISTRO_PRETTY}"
    # Show the *applied* hardening state (from the state file written by --apply),
    # not the selected level — so a fresh box reads "None" instead of looking
    # hardened. Only relevant to the CIS compliance modes.
    case "$MODE" in
        scan|scan_compliance|scan_lynis|apply|unapply)
            local applied; applied=$(cat "$STATE_FILE" 2>/dev/null || true)
            if [[ -n "$applied" ]]; then
                log_info "Hardening applied: ${applied}"
            else
                log_warn "Hardening applied: None"
            fi
            ;;
    esac
}

# ── Profile Resolution ────────────────────────────────────────────────────────

# Picks the profile for this machine from profiles/. It downloads nothing — the
# old name (download_conf) described a design that never shipped.
resolve_profile() {
    if [[ -n "$LOCAL_CONF" ]]; then
        [[ ! -f "$LOCAL_CONF" ]] && { log_error "Local conf not found: $LOCAL_CONF"; exit 1; }
        CONF_FILE="$LOCAL_CONF"
        log_info "Using local conf: $CONF_FILE"
        return
    fi

    local candidates=(
        "${DISTRO_ID}-${DISTRO_VERSION}.yml"
        "${DISTRO_ID}-${DISTRO_VERSION_MAJOR}.yml"
    )

    for conf_name in "${candidates[@]}"; do
        local local_path="${SCRIPT_DIR}/profiles/${conf_name}"
        if [[ -f "$local_path" ]]; then
            CONF_FILE="$local_path"
            log_info "Profile loaded: $conf_name"
            return
        fi
    done

    log_error "No compatible profile found for: ${DISTRO_PRETTY}"
    echo ""
    echo "  Available profiles: ${SCRIPT_DIR}/profiles/"
    echo "  Use a custom profile with: --conf /path/to/your.yml"
    exit 1
}

# ── YAML Dependency ───────────────────────────────────────────────────────────

check_pyyaml() {
    if python3 -c "import yaml" 2>/dev/null; then
        return
    fi

    log_error "python3-yaml (pyyaml) is required to parse .yml profiles."
    if   command -v apt-get &>/dev/null; then echo -e "  Install: ${BOLD}apt-get install python3-yaml${NC}"
    elif command -v dnf     &>/dev/null; then echo -e "  Install: ${BOLD}dnf install python3 python3-pyyaml${NC}"
    elif command -v zypper  &>/dev/null; then echo -e "  Install: ${BOLD}zypper install python3-PyYAML${NC}"
    fi
    exit 1
}

# ── .yml Parser ───────────────────────────────────────────────────────────────

parse_conf() {
    ensure_tmpdir
    local py_script="${TMP_DIR}/parse_conf.py"

    cat > "$py_script" << 'PYEOF'
import sys, yaml, shlex

with open(sys.argv[1]) as f:
    c = yaml.safe_load(f)

env = sys.argv[2]

def q(v):
    return shlex.quote(str(v)) if v else "''"

def qlist(lst):
    if not lst:
        return "''"
    items = [str(x) for x in lst if x]
    return shlex.quote(' '.join(items))

meta  = c.get('meta', {})
pkgs  = c.get('packages', {})
scap  = c.get('scap', {})
bkup  = c.get('backup', {})
excl  = c.get('exclusions', {})
hooks = c.get('hooks', {})

profiles   = scap.get('profiles', {})
profile_id = profiles.get(env) or ''
# Never for stig: the report would call another baseline "STIG".
if not profile_id and env != 'stig':
    profile_id = profiles.get('production') or ''
    if profile_id: print('ONE_BASELINE=true')

print(f'PKG_MANAGER={q(pkgs.get("manager",""))}')
print(f'OSCAP_PKG={q(pkgs.get("oscap",""))}')
print(f'SSG_PKG={q(pkgs.get("ssg",""))}')
print(f'LYNIS_PKG={q(pkgs.get("lynis","lynis"))}')
print(f'XML_PATH={q(scap.get("xml_path",""))}')
print(f'OVAL_URL={q(scap.get("oval_url",""))}')
print(f'PROFILE_ID={q(profile_id)}')
print(f'META_DISTRO={q(meta.get("distro",""))}')
print(f'META_VERSION={q(str(meta.get("version","")))}')
# Restoring the SELinux policy store from an archive leaves a box that freezes at boot.
dirs = [str(p) for p in bkup.get('config_dirs') or [] if p]
dirs = ['/etc/selinux/config' if (p + '/').startswith('/etc/selinux/') else p for p in dirs]
print(f'BACKUP_DIRS={qlist(list(dict.fromkeys(dirs)))}')
print(f'EXCLUSION_RULES={qlist(excl.get("rules", []))}')
print(f'EXCLUSION_SERVICES={qlist(excl.get("services", []))}')
print(f'EXCLUSION_PATHS={qlist(excl.get("paths", []))}')
print(f'HOOK_PRE={q(hooks.get("pre_hardening",""))}')
print(f'HOOK_POST={q(hooks.get("post_hardening",""))}')
print(f'HOOK_ROLLBACK={q(hooks.get("on_rollback",""))}')
PYEOF

    local output
    if ! output=$(python3 "$py_script" "$CONF_FILE" "$ENV_PROFILE" 2>&1); then
        log_error "Failed to parse profile YAML:"
        echo "$output" >&2
        exit 1
    fi
    eval "$output"

    if [[ -z "$PKG_MANAGER" ]]; then log_error "Invalid .yml: missing packages.manager"; exit 1; fi
    # Every package step is a case on this: an unknown one would do nothing and report success.
    if [[ "$PKG_MANAGER" != @(apt-get|dnf|yum|zypper) ]]; then
        log_error "Invalid .yml: unsupported packages.manager: $(strip_ctl <<< "$PKG_MANAGER")"
        exit 1
    fi

    # dnf5 answers the security queries differently and would read as "0 CVEs".
    if [[ "$PKG_MANAGER" == @(dnf|yum) && "$MODE" != @(unapply|uninstall) ]] && is_dnf5 "$PKG_MANAGER"; then
        log_error "dnf5 is not supported — nothing was changed."
        exit 1
    fi

    # A hand-picked --conf is easy to get wrong, and the failure is quiet: the
    # wrong datastream or the wrong package manager.
    if [[ -n "$META_DISTRO" && -n "${DISTRO_ID:-}" && "$META_DISTRO" != "$DISTRO_ID" ]]; then
        log_warn "Profile targets '${META_DISTRO}${META_VERSION:+ $META_VERSION}' but this machine is '${DISTRO_ID} ${DISTRO_VERSION:-}'."
        echo -e "  Continuing with $(basename "$CONF_FILE") as asked — expect wrong paths if that was not deliberate." >&2
    fi

    if [[ "$ENV_PROFILE" == stig && -z "$PROFILE_ID" ]]; then
        log_error "--level stig: no STIG baseline for this distro ($(basename "$CONF_FILE") has no scap.profiles.stig)."
        exit 1
    fi

    if [[ -z "$XML_PATH" ]];   then log_error "Invalid .yml: missing scap.xml_path"; exit 1; fi
    if [[ -z "$PROFILE_ID" ]]; then log_error "Invalid .yml: missing scap.profiles.${ENV_PROFILE}"; exit 1; fi
    # Debian 12 and openSUSE have no CIS profile: do not call theirs CIS.
    [[ "$PROFILE_ID" == *_profile_cis* ]] || SEC_LEVEL_LABEL="${SEC_LEVEL_LABEL#CIS }"
    if [[ "$ONE_BASELINE" == true ]]; then
        log_warn "--level ${SEC_LEVEL}: $(basename "$CONF_FILE") has only one baseline — using the level 2 one."
        SEC_LEVEL_LABEL="Level 2 (strict)"
    fi
}

# ── Dependency Check ──────────────────────────────────────────────────────────

check_dependencies() {
    local missing=0

    if ! command -v oscap &>/dev/null; then
        log_warn "openscap not installed."
        echo -e "  Install: ${BOLD}${PKG_MANAGER} install ${OSCAP_PKG}${NC}"
        if [[ "$PKG_MANAGER" == "apt-get" ]]; then
            echo -e "  Hint: ${BOLD}apt-get update${NC} first, then install."
        fi
        missing=1
    fi

    if [[ ! -f "$XML_PATH" ]]; then
        log_warn "SCAP content not found: $XML_PATH"
        if [[ "$PKG_MANAGER" == "apt-get" ]] && dpkg -s ssg-debderived &>/dev/null; then
            local ssg_ver; ssg_ver=$(dpkg -s ssg-debderived | awk '/^Version:/{print $2}')
            log_warn "ssg-debderived ${ssg_ver} is installed but lacks content for this OS version."
            echo -e "  The distro package is too old for this OS version."
            # --install already fetches the right content from GitHub. Telling the
            # operator to wget it by hand — and with a literal X.X.XX that 404s if
            # pasted — sent them off to redo work the tool does itself.
            echo -e "  Fix it with: ${BOLD}sudo ${SELF_CMD} --install-openscap${NC}"
            echo -e "  That downloads SSG v${SSG_FALLBACK_VER}+ and installs $(basename "$XML_PATH")"
            echo -e "  into ${BOLD}$(dirname "$XML_PATH")/${NC} for you."
            echo ""
            echo -e "  Manual alternative: ${BOLD}https://github.com/ComplianceAsCode/content/releases${NC}"
        elif [[ "$PKG_MANAGER" == @(dnf|zypper) ]] && rpm -q "$SSG_PKG" &>/dev/null; then
            # "install" does nothing for a package that is already there.
            echo -e "  ${SSG_PKG} is installed but the file is missing."
            local again="reinstall"
            if [[ "$PKG_MANAGER" == zypper ]]; then again="install --force"; fi
            echo -e "  Fix it with: ${BOLD}${PKG_MANAGER} ${again} ${SSG_PKG}${NC}"
        else
            echo -e "  Install: ${BOLD}${PKG_MANAGER} install ${SSG_PKG}${NC}"
            if [[ "$PKG_MANAGER" == "apt-get" ]]; then
                echo -e "  Hint: on Ubuntu the packages are in the ${BOLD}universe${NC} repo; this enables it:"
                echo -e "        ${BOLD}sudo ${SELF_CMD} --install${NC}"
            fi
        fi
        missing=1
    fi

    if [[ $missing -eq 1 ]]; then echo ""; log_error "Missing dependencies. Aborting."; exit 1; fi

    local ver; ver=$(oscap --version 2>&1 | awk 'NR==1{print $NF}')
    local major minor
    major=$(echo "$ver" | cut -d. -f1)
    minor=$(echo "$ver" | cut -d. -f2)
    if [[ "$major" -lt 1 || ( "$major" -eq 1 && "$minor" -lt 2 ) ]]; then
        log_error "oscap ${ver} is too old: 1.2+ is needed."
        exit 1
    fi
    # One pre-flight line for every engine, not just the mandatory one. Lynis
    # stays optional by design — a missing audit engine must never fail a
    # compliance run — but the operator has to learn it is missing here, not ten
    # minutes into --scan when the audit layer finally starts and skips itself.
    local lynis_ver="" lynis_bin=""
    if lynis_bin=$(command -v lynis 2>/dev/null); then
        # Read the version out of the script, never by running it. `lynis show
        # version` TRUNCATES /var/log/lynis-report.dat — measured, 31831 → 709
        # bytes — and check_dependencies() runs on --scan and --dry-run, which
        # are strictly read-only. Executing lynis here would destroy the audit
        # report on every scan.
        lynis_ver=$(grep -am1 -oE 'PROGRAM_VERSION="[0-9][0-9.]*"' "$lynis_bin" 2>/dev/null \
                    | grep -oE '[0-9][0-9.]*' || true)
        log_info "Engines: oscap ${ver} · lynis ${lynis_ver:-installed}"
    else
        log_warn "Engines: oscap ${ver} · lynis not installed — --scan will skip the audit layer"
        # On RHEL rebuilds lynis is in EPEL, not the base repos, so pointing at
        # --install-lynis on its own would send the operator to a command that
        # cannot succeed. Name the missing repo instead.
        if [[ "$PKG_MANAGER" == @(dnf|yum) && "$DISTRO_ID" != amzn ]]; then
            echo -e "  Add it with: ${BOLD}${PKG_MANAGER} install -y epel-release${NC}   (lynis is in EPEL)"
            echo -e "               ${BOLD}sudo ${SELF_CMD} --install-lynis${NC}"
        else
            echo -e "  Add it with: ${BOLD}sudo ${SELF_CMD} --install-lynis${NC}"
        fi
    fi
}

# ── Active Service Detection ──────────────────────────────────────────────────

detect_active_services() {
    local detected=() rules_to_add=()
    local label units rules r

    # label | units (any one active) | rules, without the content_rule_ prefix.
    # Rule names differ per distro; those absent from the datastream are dropped.
    # nfs-common and rpcbind: removing either takes the NFS server with it.
    while IFS='|' read -r label units rules; do
        # shellcheck disable=SC2086 # word splitting intended
        systemctl is-active --quiet $units 2>/dev/null || continue
        detected+=("$label")
        for r in $rules; do
            r="xccdf_org.ssgproject.content_rule_${r}"
            [[ -f "$XML_PATH" ]] && ! grep -q "id=\"${r}\"" "$XML_PATH" && continue
            rules_to_add+=("$r")
        done
    done <<'SERVICES'
NFS server|nfs-server nfs-kernel-server|service_nfs_disabled package_nfs-kernel-server_removed package_nfs-utils_removed package_nfs-common_removed package_rpcbind_removed service_rpcbind_disabled
autofs|autofs|package_autofs_removed service_autofs_disabled
Samba (SMB) server|smb smbd|service_smb_disabled package_samba_removed
Apache (web server)|apache2 httpd|service_httpd_disabled package_httpd_removed
nginx (web server)|nginx|service_nginx_disabled package_nginx_removed
BIND (DNS server)|named bind9|service_named_disabled package_bind_removed
dnsmasq (DNS/DHCP)|dnsmasq|service_dnsmasq_disabled package_dnsmasq_removed
DHCP server|isc-dhcp-server isc-dhcp-server6 dhcpd dhcpd6|service_dhcpd_disabled service_dhcpd6_disabled package_dhcp_removed
Dovecot (mail)|dovecot dovecot.socket|service_dovecot_disabled package_dovecot_removed
vsftpd (FTP server)|vsftpd|service_vsftpd_disabled package_vsftpd_removed
TFTP server|tftpd-hpa tftp tftp.socket|service_tftp_disabled package_tftp-server_removed
Squid (proxy)|squid|service_squid_disabled package_squid_removed
OpenLDAP server|slapd|service_slapd_disabled package_openldap-servers_removed
SNMP agent|snmpd|service_snmpd_disabled package_net-snmp_removed
CUPS (printing)|cups cups.socket|service_cups_disabled package_cups_removed
rsync daemon|rsync rsyncd rsyncd.socket|service_rsyncd_disabled package_rsync_removed
SERVICES

    # An enabled ufw is the admin's firewall; the unit state does not tell.
    # nftables.service would flush its rules. The loopback rule needs a table ufw
    # does not have: it always fails and only dumps the live ruleset, packet
    # counters included, to /etc/inet-filter.rules on every apply.
    if command -v ufw &>/dev/null \
       && grep -q '^Status: active' <<< "$(LC_ALL=C ufw status 2>/dev/null || true)"; then
        detected+=("ufw firewall")
        for r in package_ufw_removed service_nftables_enabled set_nftables_loopback_traffic; do
            r="xccdf_org.ssgproject.content_rule_${r}"
            [[ -f "$XML_PATH" ]] && ! grep -q "id=\"${r}\"" "$XML_PATH" && continue
            rules_to_add+=("$r")
        done
    fi

    [[ ${#detected[@]} -eq 0 ]] && return

    echo ""
    log_warn "Active services detected:"
    for svc in "${detected[@]}"; do
        echo "    • $svc"
    done
    echo ""

    local add_exclusions=true
    if [[ -t 0 && "$ASSUME_YES" != true ]]; then
        echo -e "  CIS rules may remove or disable these services."
        printf "  Exclude the related rules? [Y/n]: "
        local answer
        read -r answer
        case "${answer,,}" in
            n|no) add_exclusions=false ;;
        esac
    else
        log_warn "Non-interactive mode — detected service rules auto-excluded."
    fi

    if [[ "$add_exclusions" == true ]]; then
        for rule in "${rules_to_add[@]}"; do
            [[ "$EXCLUSION_RULES" != *"$rule"* ]] && \
                EXCLUSION_RULES="${EXCLUSION_RULES:+$EXCLUSION_RULES }$rule"
        done
        log_info "Active-service rules excluded (${#rules_to_add[@]} rule(s))."
    else
        log_warn "Service protection skipped — the related rules will be applied."
    fi
}

# TCP/UDP ports open beyond loopback that firewalld's default zone would block
# (it allows ssh and cockpit). UDP 68/546 are DHCP client sockets.
exposed_ports() {
    ss -Hltun 2>/dev/null | awk '
        $5 !~ /^(127\.|\[::1\])/ {
            n = split($5, a, ":"); p = a[n] "/" $1
            if (p !~ /^(22\/tcp|9090\/tcp|68\/udp|546\/udp)$/) print p
        }' | sort -u | sort -n | paste -sd' ' || true
}

# The baseline may start a firewalld that is off now: protected services keep
# running but drop off the network, and so does sshd on a custom port. Opening
# ports is the operator's call. Prints only, like warn_ssh_lockout().
warn_firewalld() {
    local rule="service_firewalld_enabled" ports
    [[ "$PKG_MANAGER" != apt && "$EXCLUSION_RULES" != *"$rule"* ]] || return 0
    grep -q "id=\"xccdf_org.ssgproject.content_rule_${rule}\"" "$XML_PATH" 2>/dev/null || return 0
    systemctl is-active --quiet firewalld 2>/dev/null && return 0

    echo ""
    log_warn "firewalld is not running, and the baseline may turn it on."
    echo -e "  Its default zone lets in only SSH on port 22 and cockpit; other ports become unreachable."
    if command -v ss &>/dev/null; then
        ports=$(exposed_ports)
        echo -e "  Listening now, would be blocked: ${BOLD}${ports:-none}${NC}"
    fi
    echo -e "  To keep a port open: ${BOLD}firewall-offline-cmd --add-port=<port>/tcp${NC} before the apply (if firewalld is installed),"
    echo -e "  or add ${BOLD}${rule}${NC} to the profile exclusions."
}

# Does the selected profile turn on one of these rules (short names)?
profile_selects() {
    python3 - "$XML_PATH" "$PROFILE_ID" "$@" <<'PYEOF'
import sys
import xml.etree.ElementTree as ET
NS = '{http://checklists.nist.gov/xccdf/1.2}'
want = {'xccdf_org.ssgproject.content_rule_' + r for r in sys.argv[3:]}
for _, el in ET.iterparse(sys.argv[1]):
    if el.tag == NS + 'Profile' and el.get('id') == sys.argv[2]:
        sys.exit(not any(s.get('idref') in want and s.get('selected') == 'true'
                         for s in el.iter(NS + 'select')))
sys.exit(1)
PYEOF
}

# Only installing libpam-pwquality enables its PAM profile. With the package already
# there (it stays after --unapply) the retry rule appends its line below pam_unix,
# where it checks a password that is already changed — and the scan still passes.
enable_pwquality() {
    local rule=accounts_password_pam_retry
    [[ -f /usr/share/pam-configs/pwquality && "$EXCLUSION_RULES" != *"content_rule_${rule}"* ]] || return 0
    ! grep -qsE '^[^#]*pam_pwquality\.so' /etc/pam.d/common-password || return 0
    profile_selects "$rule" || return 0
    DEBIAN_FRONTEND=noninteractive pam-auth-update --enable pwquality </dev/null >/dev/null 2>&1 || true
    grep -qsE '^[^#]*pam_pwquality\.so' /etc/pam.d/common-password \
        || log_warn "Could not enable the pwquality PAM profile — check the order in /etc/pam.d/common-password."
}

# Since audit 4 augenrules and auditctl are in audit-rules, which audit only recommends:
# the AlmaLinux 10 cloud image lacks it. Every audit rule then fails to apply, and no
# SSG rule installs the package.
ensure_audit_rules() {
    [[ "$PKG_MANAGER" == dnf || "$PKG_MANAGER" == yum ]] || return 0
    rpm -q audit &>/dev/null && ! command -v augenrules &>/dev/null || return 0
    profile_selects audit_rules_immutable || return 0
    if pkg_install audit-rules </dev/null >/dev/null 2>&1; then
        log_info "Installed audit-rules — the audit rules need it."
    else
        log_warn "Could not install audit-rules — the audit rules will not be applied."
    fi
}

# openSUSE keeps the packaged defaults outside /etc, and a file in /etc replaces the
# packaged one completely. The remediation writes its one line into a new, otherwise
# empty file, which drops every other default (login.defs, the time servers in
# chrony.conf) or lacks the section header the line needs (system.conf). Start from the
# packaged file instead. --unapply removes the copies: the backup has them as absent.
seed_packaged_defaults() {
    [[ "$PKG_MANAGER" == zypper ]] || return 0
    local src dst
    for dst in /etc/login.defs /etc/chrony.conf /etc/zypp/zypp.conf /etc/systemd/system.conf; do
        case "$dst" in
            /etc/systemd/*) src="/usr/lib/${dst#/etc/}" ;;
            *)              src="/usr${dst}" ;;
        esac
        if [[ -f "$src" && ! -e "$dst" && ! -L "$dst" ]]; then cp "$src" "$dst" || return 1; fi
    done
}

# full_sudo <"sudo -l -U" output> <user> <true: NOPASSWD entries will be gone> — can the
# account still become root through sudo? A restricted entry does not count.
full_sudo() {
    local full asks=$2
    full=$(grep -E '^ +\((ALL|root)[ :)].* ALL$' <<< "$1" || true)
    if [[ "$3" != true ]] && grep -q NOPASSWD <<< "$full"; then return 0; fi
    # openSUSE: every account has "(ALL) ALL", but sudo asks for root's password.
    if grep -qE '(^|[ ,])(targetpw|rootpw|runaspw)(,|$)' <<< "$1"; then asks=root; fi
    [[ -n "$(grep -v NOPASSWD <<< "$full" || true)" ]] && has_password "$asks"
}

# user_keys <user> <home> — what is in the files sshd reads this account's keys from.
# A key in ~/.ssh does not count when AuthorizedKeysFile points elsewhere.
user_keys() {
    local f files
    read -ra files <<< "$(sshd -T -C "user=$1,host=localhost,addr=127.0.0.1" 2>/dev/null \
        | awk '$1=="authorizedkeysfile"{$1=""; print; exit}' || true)"
    [[ ${#files[@]} -gt 0 ]] || files=(.ssh/authorized_keys)
    for f in "${files[@]}"; do
        [[ "$f" != none ]] || continue
        f=${f//'%h'/"$2"} f=${f//'%u'/"$1"}
        f=${f//'%U'/"$(id -u "$1" 2>/dev/null || true)"}
        [[ "$f" == /* ]] || f="$2/$f"
        cat -- "$f" 2>/dev/null || true
        echo
    done
}

# The lockout guards list local accounts (getent does not enumerate directory ones) and
# read key files. Say so where that is not every way in.
warn_unseen_logins() {
    local s cfg="" unseen=()
    for s in sssd nslcd winbind ypbind; do
        if systemctl is-active --quiet "$s" 2>/dev/null; then unseen+=("Directory accounts ($s) and their sudo rights"); fi
    done
    if command -v sshd &>/dev/null; then
        if cfg=$(sshd -T 2>/dev/null); then
            if grep -q '^authorizedkeyscommand ' <<< "$(grep -vx 'authorizedkeyscommand none' <<< "$cfg")"; then
                unseen+=("Keys that AuthorizedKeysCommand hands to sshd")
            fi
            if grep -qE '^trustedusercakeys /' <<< "$cfg"; then unseen+=("SSH certificate logins (TrustedUserCAKeys)"); fi
        else
            unseen+=("The sshd configuration (sshd -T failed): key paths and password logins are guesses")
        fi
    fi
    [[ ${#unseen[@]} -gt 0 ]] || return 0

    echo ""
    log_warn "The lockout checks cover local accounts and their key files only. Not checked:"
    for s in "${unseen[@]}"; do echo "  - $s"; done
    echo -e "  Make sure an admin can still log in and use sudo afterwards, or use ${BOLD}--deadman${NC}."
}

# can_login <user> <home> [key regex] — an SSH key, or its password where sshd takes one.
# No sshd at all: the console takes it.
can_login() {
    grep -qE "${3:-.}" <<< "$(user_keys "$1" "$2")" && return 0
    has_password "$1" || return 1
    ! command -v sshd &>/dev/null || [[ "$(sshd -T 2>/dev/null | awk '/^passwordauthentication/{print $2; exit}' || true)" == yes ]]
}

# True while a rule that removes NOPASSWD sudo entries is still going to run.
nopasswd_goes() {
    local r
    for r in sudo_remove_nopasswd sudo_require_authentication; do
        [[ "$EXCLUSION_RULES" != *"content_rule_${r}"* ]] && profile_selects "$r" && return 0
    done
    return 1
}

# The strict baselines comment out every sudoers entry with NOPASSWD, the whole
# entry and not just the tag. An account with no other entry loses sudo even if it
# has a password; on a cloud image that is everyone, and then neither --confirm nor
# --unapply can be run. Measured 2026-12-30: L2 took root from both test boxes.
# Nobody left (root has no password either): exclude the rule. Otherwise warn.
protect_sudo() {
    local rules=(sudo_remove_nopasswd sudo_require_authentication) r active=()
    for r in "${rules[@]}"; do
        [[ "$EXCLUSION_RULES" == *"content_rule_${r}"* ]] || active+=("$r")
    done
    [[ ${#active[@]} -gt 0 && -f "$XML_PATH" ]] || return 0
    command -v sudo &>/dev/null && profile_selects "${active[@]}" || return 0

    local u home list entries lost=() keep=()
    while IFS=: read -r u _ _ _ _ home _; do
        [[ "$u" != root ]] || continue
        list=$(LC_ALL=C COLUMNS=4096 sudo -n -l -U "$u" 2>/dev/null || true)
        entries=$(grep -E '^ +\(' <<< "$list" || true)
        [[ -n "$entries" ]] || continue
        if full_sudo "$list" "$u" true; then
            if can_login "$u" "$home"; then keep+=("$u"); fi
        elif grep -q NOPASSWD <<< "$entries"; then
            lost+=("$u")
        fi
    done < <(getent passwd)
    [[ ${#lost[@]} -gt 0 || ${#keep[@]} -gt 0 ]] || return 0
    [[ ${#lost[@]} -gt 0 ]] || grep -rqsE '^[^#]*NOPASSWD' /etc/sudoers /etc/sudoers.d || return 0

    echo ""
    log_warn "The baseline removes every sudo entry that works without a password (NOPASSWD)."
    if [[ ${#lost[@]} -gt 0 ]]; then
        echo -e "  Loses this sudo access: ${BOLD}${lost[*]}${NC}"
    fi
    if [[ ${#keep[@]} -gt 0 ]]; then
        echo -e "  Keeps sudo, but has to type a password: ${BOLD}${keep[*]}${NC}"
    elif has_password root; then
        log_error "No account that can log in keeps full sudo access. Root can only log in with its password."
    else
        for r in "${active[@]}"; do
            EXCLUSION_RULES="${EXCLUSION_RULES:+$EXCLUSION_RULES }xccdf_org.ssgproject.content_rule_${r}"
        done
        log_warn "Nobody could become root afterwards, not even to run --unapply — rule excluded."
        echo -e "  To apply it: give an admin a password and a sudo entry without NOPASSWD, then re-run."
    fi
}

# profile_value <name> — what the selected profile sets the XCCDF variable to.
profile_value() {
    python3 - "$XML_PATH" "$PROFILE_ID" "$1" <<'PYEOF'
import sys
import xml.etree.ElementTree as ET
NS = '{http://checklists.nist.gov/xccdf/1.2}'
VAR = 'xccdf_org.ssgproject.content_value_' + sys.argv[3]
selector, values = None, {}
for _, el in ET.iterparse(sys.argv[1]):
    if el.tag == NS + 'Profile' and el.get('id') == sys.argv[2]:
        for ref in el.iter(NS + 'refine-value'):
            if ref.get('idref') == VAR:
                selector = ref.get('selector')
    elif el.tag == NS + 'Value' and el.get('id') == VAR:
        values = {v.get('selector'): v.text for v in el.iter(NS + 'value')}
        break      # the profiles come first in the file
print(values.get(selector) or '')
PYEOF
}

# crypto_policy_value — e.g. DEFAULT or FIPS:OSPP.
crypto_policy_value() { profile_value var_system_crypto_policy; }

# The FIPS crypto policy (STIG, OSPP) makes sshd refuse ed25519 and sk- keys. Measured
# 2026-12-31: STIG on Rocky 9 shut out the only admin of the test box mid-apply.
# Nobody left with a key FIPS accepts and sudo: exclude the rule. Otherwise warn.
protect_ssh_keys() {
    [[ -f "$XML_PATH" ]] && command -v update-crypto-policies &>/dev/null || return 0
    local r rules=()
    # Every selected rule whose fix sets the system policy. EL9 STIG has one that hardcodes FIPS:STIG.
    for r in configure_crypto_policy crypto_policy_not_overridden fips_custom_stig_sub_policy; do
        [[ "$EXCLUSION_RULES" != *"content_rule_${r}"* ]] && profile_selects "$r" || continue
        # The Amazon Linux CIS profiles set DEFAULT. An unknown value warns.
        [[ "$r" != fips_custom_stig_sub_policy && "$(crypto_policy_value)" == DEFAULT ]] || rules+=("$r")
    done
    [[ ${#rules[@]} -gt 0 ]] || return 0

    local u home keys nopw=false affected=() lost=() keep=()
    if nopasswd_goes; then nopw=true; fi
    while IFS=: read -r u _ _ _ _ home _; do
        [[ "$u" != root ]] || continue    # root SSH login is turned off anyway
        keys=$(user_keys "$u" "$home")
        [[ -n "$keys" ]] || continue
        if grep -qE '^[^#]*(ssh-ed25519|sk-[a-z0-9@.-]+) AAAA' <<< "$keys"; then affected+=("$u"); fi
        if ! grep -qE '^[^#]*(ssh-rsa|ecdsa-sha2-nistp[0-9]+) AAAA' <<< "$keys"; then
            lost+=("$u")
        elif full_sudo "$(LC_ALL=C COLUMNS=4096 sudo -n -l -U "$u" 2>/dev/null || true)" "$u" "$nopw"; then
            keep+=("$u")
        fi
    done < <(getent passwd)
    [[ ${#affected[@]} -gt 0 ]] || return 0

    echo ""
    log_warn "The baseline sets the FIPS crypto policy: SSH stops accepting ed25519 and security-key (sk-) keys."
    echo -e "  Has such a key: ${BOLD}${affected[*]}${NC}"
    if [[ ${#lost[@]} -gt 0 ]]; then echo -e "  Has no other SSH key: ${BOLD}${lost[*]}${NC}"; fi
    if [[ ${#keep[@]} -gt 0 ]]; then
        echo -e "  Still able to log in, with sudo: ${BOLD}${keep[*]}${NC} (with the RSA or ECDSA key)"
        FIPS_KEYS_ONLY=true
    else
        for r in "${rules[@]}"; do
            EXCLUSION_RULES="${EXCLUSION_RULES:+$EXCLUSION_RULES }xccdf_org.ssgproject.content_rule_${r}"
        done
        log_warn "No admin could log in with a key afterwards — excluded: ${rules[*]}"
        echo -e "  To apply it: add an RSA or ECDSA key for an admin, then re-run."
    fi
}

# The su rules leave su to one group, and CIS also empties that group. With no non-root
# login that keeps sudo, su with root's password was the only way left to root: root SSH
# login goes off too. Then keep su open.
protect_su() {
    local r rules=()
    for r in use_pam_wheel_group_for_su use_pam_wheel_for_su; do
        [[ "$EXCLUSION_RULES" != *"content_rule_${r}"* ]] && profile_selects "$r" || continue
        rules+=("$r")
    done
    # No root password: su gives nothing to anyone, so the rule takes nothing away.
    [[ ${#rules[@]} -gt 0 ]] && has_password root || return 0

    local u home group=wheel emptied=false nopw=false key='.' lost=()
    if [[ "${rules[0]}" == use_pam_wheel_group_for_su ]]; then
        group=$(profile_value var_pam_wheel_group_for_su)
        if [[ "$EXCLUSION_RULES" != *content_rule_ensure_pam_wheel_group_empty* ]] \
                && profile_selects ensure_pam_wheel_group_empty; then emptied=true; fi
    fi
    if nopasswd_goes; then nopw=true; fi
    if [[ "$FIPS_KEYS_ONLY" == true ]]; then key='^[^#]*(ssh-rsa|ecdsa-sha2-nistp[0-9]+) AAAA'; fi
    while IFS=: read -r u _ _ _ _ home _; do
        [[ "$u" != root ]] && can_login "$u" "$home" "$key" || continue
        if full_sudo "$(LC_ALL=C COLUMNS=4096 sudo -n -l -U "$u" 2>/dev/null || true)" "$u" "$nopw"; then return 0; fi
        if [[ "$emptied" == false && " $(id -nG "$u" 2>/dev/null || true) " == *" ${group} "* ]]; then return 0; fi
        lost+=("$u")
    done < <(getent passwd)
    [[ ${#lost[@]} -gt 0 ]] || return 0

    echo ""
    log_warn "The baseline restricts su, and no account that can log in keeps sudo or stays in the su group."
    echo -e "  Could only become root with su and root's password: ${BOLD}${lost[*]}${NC}"
    for r in "${rules[@]}"; do
        EXCLUSION_RULES="${EXCLUSION_RULES:+$EXCLUSION_RULES }xccdf_org.ssgproject.content_rule_${r}"
    done
    log_warn "Excluded: ${rules[*]}"
    echo -e "  To apply it: give one of these accounts a sudo entry that asks for a password, then re-run."
}

# The "existing account" rules of CIS, STIG and ANSSI run chage on today's accounts. A
# password older than the new limit expires at once, and an SSH key does not help: the
# login runs no command until the password is changed, and after the inactivity period
# the account is locked. Measured 2027-01-01 on Ubuntu 24.04.
protect_password_age() {
    local r rules=() max_new="" idle_new=""
    for r in accounts_password_set_max_life_existing accounts_password_set_max_life_root accounts_set_post_pw_existing; do
        [[ "$EXCLUSION_RULES" != *"content_rule_${r}"* ]] && profile_selects "$r" || continue
        rules+=("$r")
        # A value that is not a number counts as 0 days: every password is too old.
        if [[ "$r" == accounts_set_post_pw_existing ]]; then
            idle_new=$(profile_value var_account_disable_post_pw_expiration)
            [[ "$idle_new" =~ ^[0-9]+$ ]] || idle_new=0
        else
            max_new=$(profile_value var_accounts_maximum_age_login_defs)
            [[ "$max_new" =~ ^[0-9]+$ ]] || max_new=0
        fi
    done
    [[ ${#rules[@]} -gt 0 ]] || return 0

    local u hash last max idle today tighter admins=() others=()
    today=$(( $(date +%s) / 86400 ))
    while IFS=: read -r u hash last _ max _ idle _; do
        # No password, no aging date, or a change already forced: nothing new happens.
        [[ -n "$hash" && "$hash" != [\!*]* && "$last" =~ ^[1-9][0-9]*$ ]] || continue
        tighter=false
        if [[ -n "$max_new" ]] && { [[ -z "$max" ]] || (( max > max_new )); }; then max=$max_new tighter=true; fi
        if [[ -n "$idle_new" ]] && { [[ -z "$idle" ]] || (( idle > idle_new )); }; then tighter=true; fi
        # 7: the warning period, so that the admin is not shut out next week either.
        [[ "$tighter" == true && -n "$max" ]] && (( today - last > max - 7 )) || continue
        if [[ "$u" == root ]] || grep -qE '^ +\(' <<< "$(LC_ALL=C sudo -n -l -U "$u" 2>/dev/null || true)"; then
            admins+=("$u")
        else
            others+=("$u")
        fi
    done < <(getent shadow)

    if [[ ${#admins[@]} -gt 0 ]]; then
        echo ""
        log_warn "Password too old for the baseline's limit, the account would be shut out: ${admins[*]}"
        for r in "${rules[@]}"; do
            EXCLUSION_RULES="${EXCLUSION_RULES:+$EXCLUSION_RULES }xccdf_org.ssgproject.content_rule_${r}"
        done
        log_warn "Excluded: ${rules[*]}"
        echo -e "  To apply them: change the password (passwd <user>), then re-run."
    elif [[ ${#others[@]} -gt 0 ]]; then
        echo ""
        log_warn "These accounts have an old password and will expire at once: ${others[*]}"
    fi
}

has_password() { [[ "$(LC_ALL=C passwd -S "$1" 2>/dev/null | awk '{print $2}')" =~ ^(P|PS)$ ]]; }

# Applying a CIS baseline can close the door you came in through: the baseline
# sets PermitRootLogin to no. Nothing here blocks that — disabling direct root
# login is the point of the tool, not a defect — but the operator has to be told
# by name, before the prompt, and told whether any way back in survives it.
# Measured 2026-08-15: --apply --level 1 locked root out of both test boxes;
# recovery needed the console. No check for an SSH session: sudo drops
# SSH_CONNECTION, and the rule turns root SSH login off wherever it runs from.
# Prints only; the existing "Continue?" in run_apply() is the gate, so --yes
# still goes through untouched.
warn_ssh_lockout() {
    [[ "$EXCLUSION_RULES" != *sshd_disable_root_login* ]] && profile_selects sshd_disable_root_login || return 0

    # sshd -T is the effective config; if root login is already off there is nothing to lose.
    local cur=""
    cur=$(sshd -T 2>/dev/null | awk '/^permitrootlogin/{print $2; exit}' || true)
    [[ -z "$cur" ]] && cur=$(awk '/^[[:space:]]*PermitRootLogin/{print $2; exit}' /etc/ssh/sshd_config 2>/dev/null || true)
    [[ "$cur" == "no" ]] && return 0

    # A usable way back in = a non-root account with sudo AND a login. Ask sudo, not
    # the group list: cloud images grant it in sudoers.d.
    local admins=() u home nopw=false key='.'
    if nopasswd_goes; then nopw=true; fi
    if [[ "$FIPS_KEYS_ONLY" == true ]]; then key='^[^#]*(ssh-rsa|ecdsa-sha2-nistp[0-9]+) AAAA'; fi
    while IFS=: read -r u _ _ _ _ home _; do
        [[ "$u" != root ]] && can_login "$u" "$home" "$key" || continue
        full_sudo "$(LC_ALL=C COLUMNS=4096 sudo -n -l -U "$u" 2>/dev/null || true)" "$u" "$nopw" || continue
        admins+=("$u")
    done < <(getent passwd)

    echo ""
    log_warn "The baseline disables root SSH login."
    echo -e "  Rule ${BOLD}sshd_disable_root_login${NC} sets ${BOLD}PermitRootLogin no${NC} (currently: ${BOLD}${cur:-unset}${NC})."
    echo -e "  ${BOLD}Logging in as root over SSH will stop working after the apply.${NC}"
    if [[ ${#admins[@]} -gt 0 ]]; then
        echo -e "  Still able to log in: ${BOLD}${admins[*]}${NC} (sudo, and an SSH key or password login)"
    else
        log_error "No account survives this: no non-root user has both full sudo and a way to log in over SSH."
        echo -e "  ${BOLD}The console will be the only way back into this machine.${NC}"
    fi
    if [[ -z "$DEADMAN_MIN" ]]; then
        echo -e "  Safety net: re-run with ${BOLD}--deadman 15${NC} to auto-revert unless you confirm."
    else
        log_info "Dead-man switch armed for ${DEADMAN_MIN} min — it reverts unless --confirm arrives."
    fi
}

# ── Profile Validation ────────────────────────────────────────────────────────

# Is PROFILE_ID really present in the datastream? A wrong profile id in the .yml
# makes oscap produce an empty result and the script reports a misleading 0.0% —
# catch it early.
validate_profile() {
    [[ ! -f "$XML_PATH" ]] && return 0

    local profiles
    profiles=$(oscap info --profiles "$XML_PATH" 2>/dev/null | cut -d: -f1)
    [[ -z "$profiles" ]] && return 0  # skip when oscap info doesn't support it

    if ! grep -qxF "$PROFILE_ID" <<<"$profiles"; then
        log_error "Profile not found in datastream: $PROFILE_ID"
        echo ""
        echo "  Available profiles:"
        echo "$profiles" | strip_ctl | sed 's/^/    • /'
        exit 1
    fi
}

# --only-severity: exclude every other rule the profile selects. Goes through
# EXCLUSION_RULES, so the lockout checks know which rules will not run.
limit_severity() {
    [[ -n "$ONLY_SEVERITY" ]] || return 0
    local out summary rules
    if ! out=$(python3 - "$XML_PATH" "$PROFILE_ID" "$ONLY_SEVERITY" <<'PYEOF'
import re, sys
from collections import Counter
import xml.etree.ElementTree as ET
NS = '{http://checklists.nist.gov/xccdf/1.2}'
xml_path, profile_id, want = sys.argv[1:]
root = ET.parse(xml_path).getroot()
profiles = {p.get('id'): p for p in root.iter(NS + 'Profile')}
chain, pid = [], profile_id
while pid and pid not in chain:
    chain.append(pid)
    pid = profiles[pid].get('extends')
selected = {}
for pid in reversed(chain):
    for s in profiles[pid].iter(NS + 'select'):
        selected[s.get('idref')] = s.get('selected') in ('true', '1')
keep, drop = 0, {}
for rule in root.iter(NS + 'Rule'):
    rid = rule.get('id')
    if selected.get(rid, rule.get('selected', 'true') in ('true', '1')):
        sev = rule.get('severity', 'unknown')
        if sev == want: keep += 1
        else: drop[rid] = re.sub(r'[^ -~]', '?', sev)
if not keep:
    sys.exit(f'the profile has no rule of severity "{want}"')
left = ', '.join(f'{n} {sev}' for sev, n in Counter(drop.values()).most_common())
print(' '.join(drop))
print(f'{keep} of {keep + len(drop)} rules; left out: {left or "none"}')
PYEOF
    ); then
        log_error "--only-severity ${ONLY_SEVERITY}: could not select the rules — nothing was changed."
        exit 1
    fi
    rules=${out%%$'\n'*} summary=${out#*$'\n'}
    EXCLUSION_RULES="${EXCLUSION_RULES:+$EXCLUSION_RULES }${rules}"
    SEC_LEVEL_LABEL="${SEC_LEVEL_LABEL}, ${ONLY_SEVERITY} severity only"
    log_info "Only ${ONLY_SEVERITY} severity: ${summary}"
    log_warn "The scores below cover only these rules. --scan still measures the whole baseline."
}

# ── Tailoring File ────────────────────────────────────────────────────────────

readonly TAILORED_ID="xccdf_linuxharden.custom_profile_tailored"

# Scanned, never fixed: these fixes reinstall packages or "rpm --restore" them, which
# undoes what other rules changed in packaged files (and hides real tampering).
readonly NO_FIX_RULES="xccdf_org.ssgproject.content_rule_rpm_verify_hashes \
xccdf_org.ssgproject.content_rule_rpm_verify_permissions \
xccdf_org.ssgproject.content_rule_rpm_verify_ownership \
xccdf_org.ssgproject.content_rule_rpm_verify_groupownership"

# write_tailoring <excluded rules> <file> — the profile without those rules.
write_tailoring() {
    python3 - "$XML_PATH" "$PROFILE_ID" "$1" "$2" "$TAILORED_ID" <<'PYEOF'
import sys
from datetime import datetime, timezone

xml_path, profile_id, excl_str, out_file, new_id = sys.argv[1:]
excluded = list(dict.fromkeys(excl_str.split()))   # oscap rejects a rule named twice

if not excluded:
    sys.exit(0)

selects = '\n    '.join(
    f'<xccdf:select idref="{r}" selected="false"/>' for r in excluded
)

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%S')

xml = f'''<?xml version="1.0" encoding="UTF-8"?>
<xccdf:Tailoring
    xmlns:xccdf="http://checklists.nist.gov/xccdf/1.2"
    id="xccdf_linuxharden.custom_tailoring_1">
  <xccdf:benchmark href="{xml_path}"/>
  <xccdf:version time="{now}">1</xccdf:version>
  <xccdf:Profile id="{new_id}" extends="{profile_id}">
    <xccdf:title>linuxharden Custom Profile</xccdf:title>
    <xccdf:description>Auto-generated tailoring — excluded rules from .yml</xccdf:description>
    {selects}
  </xccdf:Profile>
</xccdf:Tailoring>
'''
with open(out_file, 'w') as f:
    f.write(xml)
PYEOF
}

setup_tailoring() {
    ACTIVE_PROFILE_ID="$PROFILE_ID"
    TAILORING_FILE=""

    if [[ -z "$EXCLUSION_RULES" ]]; then return; fi
    # oscap rejects a tailoring file that names a rule twice.
    EXCLUSION_RULES=$(tr -s ' ' '\n' <<< "$EXCLUSION_RULES" | sort -u | paste -sd' ')

    # Validate excluded rule IDs against the datastream — a typo would be
    # silently ignored, so warn the user.
    if [[ -f "$XML_PATH" ]]; then
        local unknown=() known
        # One pass: --only-severity excludes hundreds of rules.
        known=$(grep -oFf <(tr -s ' ' '\n' <<< "$EXCLUSION_RULES" | sed 's/.*/id="&"/') "$XML_PATH" | sort -u || true)
        for rule in $EXCLUSION_RULES; do
            [[ "$known" == *"id=\"${rule}\""* ]] || unknown+=("$rule")
        done
        if [[ ${#unknown[@]} -gt 0 ]]; then
            log_warn "${#unknown[@]} exclusion rule(s) not found in the datastream (will be ignored):"
            for r in "${unknown[@]}"; do
                echo "    • $r"
            done
        fi
    fi

    ensure_tmpdir
    local tfile="${TMP_DIR}/tailoring.xml"
    if ! write_tailoring "$EXCLUSION_RULES" "$tfile"; then
        # The original profile would apply the rules excluded to prevent a lockout.
        log_error "Could not write the tailoring file, so the excluded rules would run — nothing was changed."
        exit 1
    fi
    TAILORING_FILE="$tfile"
    ACTIVE_PROFILE_ID="$TAILORED_ID"
    local count; count=$(echo "$EXCLUSION_RULES" | wc -w)
    log_info "Tailoring: ${count} rule(s) excluded"
}

# oscap with a watchdog. OpenSCAP 1.3.9 can deadlock in its probe layer and
# swallow SIGTERM, so SIGKILL follows 30 s later. Under cron/timers an unbounded
# run is a job stuck forever.
# Always called with &. exec makes $! timeout itself, which forwards a TERM to
# oscap and every fix script under it; 0 minutes means no limit.
oscap_wd() {
    exec timeout -k 30 "$(( OSCAP_TIMEOUT * 60 ))" oscap "$@"
}

# 124 = TERM worked, 137 = needed KILL (also an outside SIGKILL/OOM — same outcome).
oscap_wd_hit() { [[ "$1" -eq 124 || "$1" -eq 137 ]]; }

# xccdf eval: 0 = every rule passed, 2 = some did not. Anything else and oscap did
# not finish the job, even if it left a results file behind.
oscap_failed() { [[ "$1" -ne 0 && "$1" -ne 2 ]]; }

# oscap_check <rc> <what> [note] [errlog] — exit 1 if oscap failed.
oscap_check() {
    local rc=$1 what=$2 note=${3:-} errlog=${4:-}
    oscap_failed "$rc" || return 0
    if [[ "$rc" -eq 137 ]]; then
        log_error "${what}: oscap was killed — out of memory (see dmesg), or stuck for more than ${OSCAP_TIMEOUT} min (--timeout)."
    elif oscap_wd_hit "$rc"; then
        log_error "${what}: oscap did not finish within ${OSCAP_TIMEOUT} min and was killed (--timeout)."
    else
        log_error "${what}: oscap failed (exit ${rc})."
    fi
    if [[ -s "$errlog" ]]; then
        tail -n 5 "$errlog" | strip_ctl | sed 's/^/  /' >&2
    fi
    if [[ -n "$note" ]]; then log_error "$note"; fi
    exit 1
}

# oscap_eval <results-arf> [true = remediate] — call with &, like oscap_wd().
oscap_eval() {
    local results_file="$1"
    local remediate="${2:-false}"

    local args=()
    [[ -n "$TAILORING_FILE" ]] && args+=(--tailoring-file "$TAILORING_FILE")
    args+=(--profile "$ACTIVE_PROFILE_ID")
    args+=(--results-arf "$results_file")
    [[ "$remediate" == "true" ]] && args+=(--remediate)
    args+=("$XML_PATH")
    oscap_wd xccdf eval "${args[@]}"
}

# ── Hooks ─────────────────────────────────────────────────────────────────────

run_hook() {
    local path="$1" name="$2"
    [[ -z "$path" ]] && return 0
    if [[ ! -f "$path" ]]; then
        log_warn "Hook not found ($name): $path"
        return 0
    fi
    if [[ ! -x "$path" ]]; then
        log_warn "Hook not executable ($name): $path"
        return 0
    fi
    log_info "Running hook: $name → $path"
    "$path" || log_warn "Hook exited non-zero: $path"
}

# ── Score Helpers ─────────────────────────────────────────────────────────────

# arf_counts <arf> [json_out]
# Prints "pass fail error unverified skipped score detail"; with json_out also
# writes the JSON summary. A result that is not one of XCCDF's unscored values
# (error, unknown, anything new) is unverified: it counts against the score.
arf_counts() {
    python3 - "$@" <<'PYEOF'
import sys, re, json, collections, xml.etree.ElementTree as ET

NS = 'http://checklists.nist.gov/xccdf/1.2'
SKIP = ('notapplicable', 'notchecked', 'notselected', 'informational')
n = collections.Counter()
failed, unverified = [], []

for rr in ET.parse(sys.argv[1]).getroot().iter(f'{{{NS}}}rule-result'):
    t = re.sub(r'[\x00-\x1f\x7f-\x9f]', '', rr.findtext(f'{{{NS}}}result') or '').strip()[:40] or 'unknown'
    n[t] += 1
    if t == 'fail':
        failed.append({'id': rr.get('idref', ''), 'result': t})
    elif t != 'pass' and t not in SKIP:
        unverified.append({'id': rr.get('idref', ''), 'result': t})

p, f, u = n['pass'], n['fail'], len(unverified)
skipped = sum(n[t] for t in SKIP)
score = round(p / (p + f + u) * 100, 1) if p + f + u else 0.0
detail = collections.Counter(r['result'] for r in unverified)

if len(sys.argv) > 2:
    out = {
        'summary': {
            'pass': p, 'fail': f, 'error': n['error'], 'notchecked': skipped,
            'unverified': detail, 'total': p + f + u + skipped, 'score_pct': score,
        },
        'failed_rules': failed,
        'unverified_rules': unverified,
    }
    with open(sys.argv[2], 'w') as fp:
        json.dump(out, fp, indent=2)

print(p, f, n['error'], u, skipped, score, ', '.join(f'{k} {v}' for k, v in sorted(detail.items())))
PYEOF
}

get_score() {
    local arf="$1"
    [[ ! -f "$arf" ]] && echo "0" && return

    local counts
    counts=$(arf_counts "$arf") || return 1
    awk '{print $6}' <<<"$counts"
}

# --min-score gate: exit 2 when the compliance score is below the threshold.
enforce_min_score() {
    local arf="$1"
    [[ -z "$MIN_SCORE" ]] && return 0
    local score; score=$(get_score "$arf")
    if (( ${score%.*} < MIN_SCORE )); then
        log_error "Score ${score}% is below --min-score ${MIN_SCORE}%."
        exit 2
    fi
    log_info "Score ${score}% meets --min-score ${MIN_SCORE}%."
}

# --fail-on gate: exit 2 when a pending CVE is at least that severe. The CVE
# summaries write cve_gate last and only after a complete scan, so a missing line
# means "no verdict" and exits 1. All output on stderr.
enforce_fail_on() {
    [[ -n "$FAIL_ON" ]] || return 0
    local line=""
    line=$(grep -m1 '^cve_gate=' "$POSTURE_STATS" 2>/dev/null) || true
    if [[ ! "$line" =~ ^cve_gate=([0-9]+)\ ([0-9]+)\ ([0-9]+)\ ([0-9]+)\ ([0-9]+)$ ]]; then
        log_error "--fail-on ${FAIL_ON}: the CVE scan failed or is incomplete — no verdict."
        exit 1
    fi
    local hits="${BASH_REMATCH[1]}" unrated="${BASH_REMATCH[5]}"
    # Debian's feed rates nothing: a gate that can never fail must not say "ok".
    if [[ "$unrated" -gt 0 && "${BASH_REMATCH[*]:1:4}" == "0 0 0 0" ]]; then
        log_error "--fail-on ${FAIL_ON}: none of the ${unrated} pending CVE(s) has a known severity — no verdict."
        exit 1
    fi
    case "$FAIL_ON" in
        high)   hits=$(( hits + BASH_REMATCH[2] )) ;;
        medium) hits=$(( hits + BASH_REMATCH[2] + BASH_REMATCH[3] )) ;;
        low)    hits=$(( hits + BASH_REMATCH[2] + BASH_REMATCH[3] + BASH_REMATCH[4] )) ;;
    esac
    if [[ "$unrated" -gt 0 ]]; then
        log_warn "${unrated} pending CVE(s) have no known severity — --fail-on does not count them." >&2
    fi
    if [[ "$hits" -gt 0 ]]; then
        log_error "${hits} pending CVE(s) at or above --fail-on ${FAIL_ON}."
        exit 2
    fi
    log_info "No pending CVE rated at or above --fail-on ${FAIL_ON}." >&2
}

print_improvement() {
    local before="$1" after="$2"
    echo ""
    python3 - "$before" "$after" <<'PYEOF'
import sys
b, a = float(sys.argv[1]), float(sys.argv[2])
diff = a - b
G = '\033[0;32m'; R = '\033[0;31m'; Y = '\033[1;33m'; B = '\033[1m'; NC = '\033[0m'
color = G if diff > 0 else (Y if diff == 0 else R)
val_b = f"{b}%"; val_a = f"{a}%"; val_c = f"{diff:+.1f}%"
print(f"  {B}┌─ Hardening Result {'─'*27}┐{NC}")
print(f"  │  Before : {val_b}{' '*(35-len(val_b))}│")
print(f"  │  After  : {val_a}{' '*(35-len(val_a))}│")
print(f"  │  Change : {color}{val_c}{NC}{' '*(35-len(val_c))}│")
print(f"  {B}└{'─'*46}┘{NC}")
PYEOF
}

# ── Package Helpers ───────────────────────────────────────────────────────────

# Print the sorted list of installed package names for the active manager.
snapshot_packages() {
    case "$PKG_MANAGER" in
        # Filter on install status 'ii' — dpkg-query also lists packages left in
        # the 'rc' (removed, config-files remain) state, which would mask a
        # `apt-get remove` from the reconcile diff.
        apt-get)        dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' 2>/dev/null | awk '$1=="ii"{print $2}' ;;
        dnf|yum|zypper) rpm -qa --qf '%{NAME}\n' 2>/dev/null ;;
    esac | sort -u
}

pkg_install() {
    [[ $# -eq 0 ]] && return 0
    case "$PKG_MANAGER" in
        apt-get) apt-get install -y "$@" ;;
        dnf|yum) "$PKG_MANAGER" install -y "$@" ;;
        zypper)  zypper install -y "$@" ;;
    esac
}

# Enabled services, timers and sockets, minus exclusions.services and our own
# timers, sorted. NOT
# `list-units --state=enabled`: that matches the *active* state and returns
# nothing, so every backup before v1.10.1 recorded an empty list and --unapply
# never restored service state.
enabled_services() {
    local ex=""
    [[ -n "$EXCLUSION_SERVICES" ]] && ex=$(echo "$EXCLUSION_SERVICES" | tr ' ' '|')
    systemctl list-unit-files --type=service,timer,socket --state=enabled --no-legend --plain 2>/dev/null \
        | awk -v own="${OWN_FILES%\*}" 'index($1, own) != 1 {print $1}' \
        | { if [[ -n "$ex" ]]; then grep -vE "($ex)" || true; else cat; fi; } \
        | sort -u
}

# Services, timers and sockets running now.
active_units() {
    systemctl list-units --type=service,timer,socket --state=active --plain --no-legend 2>/dev/null \
        | awk '{print $1}'
}

# only_in <a> <b> — lines of a that are not in b. Re-sorts both: backup and revert
# may run under different locales, and comm on a foreign order invents differences.
only_in() {
    LC_ALL=C comm -23 <(LC_ALL=C sort -u "$1") <(LC_ALL=C sort -u "$2")
}

# "name:min:max:warn:inactive" per account. Never the hash, and not the expiry
# date either: rolling that back could re-open an account someone closed.
password_aging() {
    awk -F: -v OFS=: '{print $1,$4,$5,$6,$7}' /etc/shadow
}

# "name:shell:locked" per local account. Never the hash.
account_state() {
    local d="${1:-/etc}"
    awk -F: -v OFS=: 'FILENAME==ARGV[1]{if ($2 ~ /^!/) locked[$1]=1; next} {print $1,$7,($1 in locked)+0}' \
        "$d/shadow" "$d/passwd"
}

# record_accounts <dir> — shells and password locks changed since the note, as
# "name:field:old:new". The first entry of a field wins: it is the original.
record_accounts() {
    local now; now=$(account_state) || return 1
    { cat "$1/accounts_changed.txt" 2>/dev/null || true
      awk -F: 'NR==FNR{sh[$1]=$2; lk[$1]=$3; next}
               $1 in sh {if ($2!=sh[$1]) print $1":shell:"sh[$1]":"$2
                         if ($3!=lk[$1]) print $1":lock:"lk[$1]":"$3}' \
          "$1/pending_accounts.txt" <(printf '%s\n' "$now")
    } | awk -F: '!seen[$1,$2]++' > "$1/accounts_changed.tmp" \
        && mv "$1/accounts_changed.tmp" "$1/accounts_changed.txt"
}

# restore_accounts <backup_dir> [etc] — undoes only what the apply changed and is
# still as it left it: a later change is the admin's. Prints how many it restored.
restore_accounts() {
    local d="${2:-/etc}" state user field old new cur n=0 rc=0
    state=$(account_state "$d") || return 1
    while IFS=: read -r user field old new; do
        cur=$(awk -F: -v u="$user" -v f="$field" '$1==u{print "=" (f=="shell" ? $2 : $3)}' <<< "$state")
        [[ "$cur" == "=$new" ]] || continue     # deleted or changed since
        if [[ "$field" == shell ]]; then
            if usermod -s "$old" "$user" >/dev/null; then n=$((n + 1)); else rc=1; fi
        elif [[ "$old" == 0 ]]; then
            # Nothing but "!" (Rocky: "!!") was an empty password. Ubuntu's usermod
            # refuses to bring that back but exits 0, so it is not asked.
            if awk -F: -v u="$user" '$1==u && $2 ~ /^!+$/{f=1} END{exit !f}' "$d/shadow"; then
                log_warn "${user} had no password before the apply — left locked." >&2
            elif usermod -U "$user" >/dev/null; then
                n=$((n + 1))
            else
                log_error "Could not unlock the password of ${user}"
                rc=1
            fi
        fi
    done < "$1/accounts_changed.txt"
    echo "$n"
    return "$rc"
}

# "group:member" of the groups the fixes empty (su group, shadow).
group_members() {
    awk -F: '$1=="sugroup" || $1=="shadow" {n=split($4,m,","); for (i=1; i<=n; i++) print $1":"m[i]}' \
        "${1:-/etc}/group"
}

# record_groups <dir> — members removed since the note, as "group:user".
record_groups() {
    local now; now=$(group_members) || return 1
    { cat "$1/groups_removed.txt" 2>/dev/null || true
      only_in "$1/pending_groups.txt" <(printf '%s\n' "$now")
    } | sort -u > "$1/groups_removed.tmp" && mv "$1/groups_removed.tmp" "$1/groups_removed.txt"
}

# restore_groups <backup_dir> [etc] — puts the removed members back. Prints how many.
restore_groups() {
    local d="${2:-/etc}" now group user n=0 rc=0
    now=$(group_members "$d") || return 1
    while IFS=: read -r group user; do
        grep -q "^${group}:" "$d/group" || continue                  # group deleted since
        if grep -qxF -- "${group}:${user}" <<< "$now"; then continue; fi
        if ! getent passwd "$user" >/dev/null; then
            log_warn "${user} is unknown now — not put back into ${group}." >&2
        elif gpasswd -a "$user" "$group" >/dev/null; then
            n=$((n + 1))
        else
            log_error "Could not put ${user} back into ${group}"
            rc=1
        fi
    done < "$1/groups_removed.txt"
    echo "$n"
    return "$rc"
}

# account_perms [dir] — "mode uid:gid path" of the account files. Their content is never
# backed up. On openSUSE the hardening turns /etc/shadow from 640 root:shadow into 0 root:root.
account_perms() {
    local d="${1:-/etc}" f
    for f in "$d"/{passwd,shadow,group,gshadow}{,-}; do
        if [[ -f "$f" && ! -L "$f" ]]; then stat -c '%a %u:%g %n' "$f" || return 1; fi
    done
}

# restore_account_perms <file> [dir] — prints how many files it changed.
restore_account_perms() {
    local mode owner f n=0
    while read -r mode owner f; do
        if [[ ! -f "$f" || -L "$f" ]]; then continue; fi
        # Owner first: with the old mode, the current group must not get to read it.
        chown "$owner" "$f" && chmod "$mode" "$f" || return 1
        n=$((n + 1))
    done < <(grep -vxFf <(account_perms "${2:-/etc}") "$1" || true)
    echo "$n"
}

# Remediation also chmods logs, user init files, journalctl and the kernel and GRUB
# files, which no config path holds.
log_and_home_paths() {
    printf '%s\n' /var/log /usr/bin/journalctl
    # Hardening only tightens these. Not in config_dirs: --unapply would undo later edits.
    printf '%s\n' /etc/crypttab /etc/ipsec.conf /etc/ipsec.d /etc/ipsec.secrets /etc/iptables \
        /etc/nftables /etc/shells /etc/cron.yearly /etc/chrony.keys
    find /etc/apt/auth.conf.d /etc/apt/sources.list.d /etc/apt/trusted.gpg.d -maxdepth 1 2>/dev/null || true
    find /boot -xdev -maxdepth 2 -type f 2>/dev/null || true
    awk -F: '($3==0 || ($3>=1000 && $3<65534)) && $6!="/" {print $6}' /etc/passwd
}

# perms <record|restore> <file> <logdir> [home...] — the log tree, each home and
# its dot files. restore only gives back bits that were taken away, and runs as
# root inside user-writable directories: no symlink is followed at any depth and
# the owner must still match.
perms() {
    python3 - "$@" <<'PYEOF'
import json, os, stat, sys

mode, listing, logdir, *homes = sys.argv[1:]

def record():
    paths = [logdir]
    for root, dirs, files in os.walk(logdir):
        paths += [os.path.join(root, n) for n in dirs + files]
    for h in homes:
        if os.path.isdir(h):
            paths += [h] + [os.path.join(h, n) for n in os.listdir(h) if n.startswith('.')]
        elif os.path.isfile(h):
            paths.append(h)
    with open(listing, 'w') as out:
        for p in paths:
            try:
                s = os.lstat(p)
            except FileNotFoundError:
                continue
            if stat.S_ISREG(s.st_mode) or stat.S_ISDIR(s.st_mode):
                out.write(json.dumps([stat.S_IMODE(s.st_mode), s.st_uid, s.st_gid, p]) + '\n')

def open_nofollow(path):
    fd = os.open('/', os.O_RDONLY)
    for part in path.strip('/').split('/'):
        try:
            nxt = os.open(part, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=fd)
        finally:
            os.close(fd)
        fd = nxt
    return fd

def restore():
    done, failed = 0, False
    for line in open(listing):
        old, uid, gid, path = json.loads(line)
        try:
            s = os.lstat(path)
            cur = stat.S_IMODE(s.st_mode)
            if cur == old or cur & ~old:
                continue
            fd = open_nofollow(path)
            try:
                s = os.fstat(fd)
                if (s.st_uid, s.st_gid) == (uid, gid) and (stat.S_ISREG(s.st_mode) or stat.S_ISDIR(s.st_mode)) \
                        and stat.S_IMODE(s.st_mode) == cur:
                    os.fchmod(fd, old)
                    done += 1
            finally:
                os.close(fd)
        except (FileNotFoundError, NotADirectoryError):
            continue
        except OSError as e:
            if e.errno == 40:   # ELOOP: replaced by a link since the backup
                continue
            print(f'    {path}: {e.strerror}', file=sys.stderr)
            failed = True
    print(done)
    sys.exit(1 if failed else 0)

record() if mode == 'record' else restore()
PYEOF
}

# backed_files — every file and link under the backed-up paths.
backed_files() {
    local p rc=0
    for p in $BACKUP_DIRS; do
        if [[ -e "$p" || -L "$p" ]]; then find "$p" \( -type f -o -type l \) ! -name "$OWN_FILES" || rc=1; fi
    done
    return "$rc"
}

# apply_created <backup_dir> <path> — may --unapply delete this path, which the
# backup does not hold? Only if it already existed when the apply finished;
# anything newer (an app's drop-in, the admin's own file) is not ours. Backups
# without the list (older, or an apply that died) restore the exact snapshot.
apply_created() {
    [[ ! -f "$1/files_after.txt" ]] || grep -qxF -- "$2" "$1/files_after.txt" \
        || { [[ -f "$1/files_pending.txt" ]] && ! grep -qxF -- "$2" "$1/files_pending.txt"; }
}

# hold_file_list <orig_dir> <backup_dir> — a repeated apply, before its first change:
# note what exists, so that if it dies, what it created is told from what was already
# there. An earlier dead run's note stays: its leftovers are not in the list yet.
hold_file_list() {
    [[ -f "$1/files_after.txt" && ! -f "$1/files_pending.txt" ]] || return 0
    cp "$2/files_before.txt" "$1/files_pending.tmp" && mv "$1/files_pending.tmp" "$1/files_pending.txt"
}

# add_to_file_list <orig_dir> <backup_dir> — what this run, and any dead one before
# it, created goes on the original backup's list. No list (older backup, or its
# apply died): all that exists now, or files added later would be deleted.
add_to_file_list() {
    if [[ ! -f "$1/files_after.txt" ]]; then
        cp "$2/files_after.txt" "$1/files_after.txt"
        return
    fi
    local base="$1/files_pending.txt"
    [[ -f "$base" ]] || base="$2/files_before.txt"
    only_in "$2/files_after.txt" "$base" >> "$1/files_after.txt"
    rm -f "$1/files_pending.txt"
}

# Keys that sysctl.conf and sysctl.d set, dotted as "sysctl -a" prints them.
sysctl_keys() {
    cat /etc/sysctl.conf /etc/sysctl.d/*.conf 2>/dev/null \
        | sed -n 's/^[[:space:]]*-\{0,1\}\([A-Za-z][A-Za-z0-9_./-]*\)[[:space:]]*=.*/\1/p' \
        | tr / . | sort -u || true
}

# record_sysctl <dir> — runtime values of configured keys that changed since the
# note, as key, old, new. "sysctl --system" cannot take back a key no file sets.
record_sysctl() {
    local key old new
    while read -r key; do
        new=$(sysctl -n "$key" 2>/dev/null) || continue
        old=$(awk -v k="$key" 'index($0, k " = ") == 1 {print substr($0, length(k) + 4); f=1; exit}
                               END{exit !f}' "$1/pending_sysctl.txt") || continue
        [[ "$old" == "$new" ]] || printf '%s\x1f%s\x1f%s\n' "$key" "$old" "$new"
    done < <(sysctl_keys) >> "$1/sysctl_changed.txt"
}

# Only a value still as the apply left it. Some keys cannot be lowered on a
# running kernel, so a refused write is not a failed revert: a reboot does it.
restore_sysctl() {
    local key old new
    [[ -f "$1/sysctl_changed.txt" ]] || return 0
    while IFS=$'\x1f' read -r key old new; do
        [[ "$(sysctl -n "$key" 2>/dev/null)" == "$new" ]] || continue
        sysctl -qw "${key}=${old}" >/dev/null 2>&1 \
            || log_warn "Could not set ${key} back — the hardened value stays until reboot."
    done < <(tac "$1/sysctl_changed.txt")   # newest first: applied twice, unwinds to the original
}

# note_before <dir> <backup_dir> — before the first change: what record_changes
# compares against. It is on disk because the apply may die before it gets there.
# An earlier dead run's note stays: what that run added is not recorded yet.
note_before() {
    local dir="$1"
    [[ ! -f "$dir/pending_services.txt" ]] || return 0
    rm -f "$dir/pending_kargs.txt" "$dir/pending_nosugroup"
    if [[ "$PKG_MANAGER" == dnf || "$PKG_MANAGER" == yum ]]; then
        kernel_args > "$dir/pending_kargs.txt" || return 1
    fi
    if ! sugroup_exists; then : > "$dir/pending_nosugroup" || return 1; fi
    fcontext_rules > "$dir/pending_fcontext.txt" || return 1
    (umask 077; account_state > "$dir/pending_accounts.txt") || return 1
    group_members > "$dir/pending_groups.txt" || return 1
    if [[ -f "$2/sysctl_before.txt" ]]; then cp "$2/sysctl_before.txt" "$dir/pending_sysctl.txt" || return 1; fi
    # Last, and in one step: its presence says the note is complete.
    cp "$2/services_enabled.txt" "$dir/pending_services.tmp" \
        && mv "$dir/pending_services.tmp" "$dir/pending_services.txt"
}

# record_changes <dir> — what was added since the note goes on the lists --unapply
# reads. Called when the remediation ends, or by --unapply if it never did.
record_changes() {
    local dir="$1" now
    [[ -f "$dir/pending_services.txt" ]] || return 0
    now=$(enabled_services) || return 1
    # An empty "before" is a failed query: every service would look added.
    if [[ -s "$dir/pending_services.txt" ]]; then
        { cat "$dir/services_enabled_after.txt" 2>/dev/null || true
          only_in <(printf '%s\n' "$now") "$dir/pending_services.txt"
        } | sort -u > "$dir/services_enabled_after.tmp" \
            && mv "$dir/services_enabled_after.tmp" "$dir/services_enabled_after.txt" || return 1
    fi
    if [[ -f "$dir/pending_nosugroup" ]] && sugroup_exists; then : > "$dir/sugroup_created" || return 1; fi
    if [[ -f "$dir/pending_kargs.txt" ]]; then
        record_kernel_args "$dir" "$(cat "$dir/pending_kargs.txt")" || return 1
    fi
    record_fcontext "$dir" "$(cat "$dir/pending_fcontext.txt")" || return 1
    # A note left by an older version has no accounts or groups.
    if [[ -f "$dir/pending_accounts.txt" ]]; then record_accounts "$dir" || return 1; fi
    if [[ -f "$dir/pending_groups.txt" ]]; then record_groups "$dir" || return 1; fi
    if [[ -f "$dir/pending_sysctl.txt" ]]; then record_sysctl "$dir" || return 1; fi
    rm -f "$dir/pending_services.txt" "$dir/pending_kargs.txt" "$dir/pending_fcontext.txt" \
        "$dir/pending_nosugroup" "$dir/pending_accounts.txt" "$dir/pending_groups.txt" \
        "$dir/pending_sysctl.txt"
}

# record_removed <backup_dir> [orig_dir] — the packages this apply removed, so
# --unapply leaves alone what something else removed later. No list (older
# backup, or an apply that died) means reinstall everything that is missing; the
# next apply to finish writes the original backup's list.
record_removed() {
    local now; now=$(mktemp)
    # No list is safer than one from a failed query: see above.
    if ! snapshot_packages > "$now" || [[ ! -s "$now" ]]; then rm -f "$now"; return 1; fi
    only_in "$1/packages.txt" "$now" > "$1/packages_removed.txt"
    if [[ -n "${2:-}" && -f "$2/packages_removed.prev" ]]; then
        LC_ALL=C sort -u "$2/packages_removed.prev" "$1/packages_removed.txt" > "$2/packages_removed.txt"
    elif [[ -n "${2:-}" ]]; then
        only_in "$2/packages.txt" "$now" > "$2/packages_removed.txt"
    fi
    rm -f "$now"
}

# The CIS su rule creates this group; /etc/group is not backed up.
sugroup_exists() { getent group sugroup >/dev/null 2>&1; }

sugroup_unused() {
    local entry gid members
    entry=$(getent group sugroup) || return 1
    IFS=: read -r _ _ gid members <<< "$entry"
    [[ -z "$members" ]] && ! getent passwd | awk -F: -v g="$gid" '$4==g{f=1} END{exit !f}'
}

# Default boot entry's kernel arguments, one per line. $tuned_params and other
# variables are not arguments.
kernel_args() {
    command -v grubby >/dev/null 2>&1 || return 0
    local info
    info=$(grubby --info=DEFAULT 2>/dev/null) || return 1
    sed -n 's/^args="\(.*\)"$/\1/p' <<< "$info" | tr ' ' '\n' | grep -v -e '^$' -e '^\$' || true
}

# record_kernel_args <dir> <before> — append "added<TAB>replaced" for each
# argument this run added. Without a "before" everything would look added.
record_kernel_args() {
    local before="$2" after new old
    after=$(kernel_args) || return 1
    [[ -n "$before" && -n "$after" ]] || return 0
    while IFS= read -r new; do
        old=$(grep -m1 "^${new%%=*}\(=\|$\)" <<< "$before" || true)
        # still there: a second value of a repeated key, nothing was replaced
        if [[ -n "$old" ]] && grep -qxF -- "$old" <<< "$after"; then old=""; fi
        printf '%s\t%s\n' "$new" "$old" >> "$1/kernel_args.txt"
    done < <(grep -vxF -f <(printf '%s\n' "$before") <<< "$after" || true)
}

# Newest first, so a value changed twice unwinds to the original. An argument
# that is no longer there was changed by someone else: leave it.
# grubby creates /etc/kernel/cmdline; it stays on purpose. Without it a kernel
# installed before the next reboot copies the hardened /proc/cmdline.
restore_kernel_args() {
    local new old current opts rc=0
    while IFS=$'\t' read -r new old; do
        current=$(kernel_args) || return 1
        grep -qxF -- "$new" <<< "$current" || continue
        opts=(--remove-args="$new")
        [[ -z "$old" ]] || opts+=(--args="$old")
        grubby --update-kernel=ALL "${opts[@]}" >/dev/null 2>&1 || rc=1
    done < <(tac "$1/kernel_args.txt")
    return "$rc"
}

fcontext_local() {
    local type
    type=$(sed -n 's/^SELINUXTYPE=//p' /etc/selinux/config 2>/dev/null || true)
    echo "/etc/selinux/${type:-targeted}/contexts/files/file_contexts.local"
}
fcontext_rules() { grep -v -e '^#' -e '^[[:space:]]*$' "$(fcontext_local)" 2>/dev/null || true; }

# record_fcontext <dir> <before> — SSG's fixes run "semanage fcontext", which no
# config archive restores. Append "added<TAB>replaced" for each local rule.
record_fcontext() {
    local new old key
    while IFS= read -r new; do
        [[ -n "$new" ]] || continue
        key=$(awk '{ $NF = ""; print }' <<< "$new")   # path, and file type if any
        old=$(awk -v k="$key" '{ l = $0; $NF = "" } $0 == k { print l; exit }' <<< "$2")
        printf '%s\t%s\n' "$new" "$old" >> "$1/fcontext_added.txt"
    done < <(fcontext_rules | grep -vxF -f <(printf '%s\n' "$2") || true)
}

# A rule that is no longer as the apply left it was changed by someone else.
restore_fcontext() {
    local new old path ftype context opts rc=0
    while IFS=$'\t' read -r new old; do
        grep -qxF -- "$new" <<< "$(fcontext_rules)" || continue
        read -r path ftype context <<< "$new"
        if [[ -z "$context" ]]; then ftype=""; fi
        opts=(-d)
        if [[ -n "$old" ]]; then
            context=${old##* }; context=${context#*:*:}
            opts=(-m -t "${context%%:*}")
        fi
        case "$ftype" in
            "") ;;
            --) opts+=(-f f) ;;
            *)  opts+=(-f "${ftype#-}") ;;
        esac
        if ! semanage fcontext "${opts[@]}" "$path"; then rc=1; continue; fi
        path=${path%'(/.*)?'}
        if [[ -e "$path" ]]; then restorecon -RF "$path" || rc=1; fi
    done < <(tac "$1/fcontext_added.txt")
    return "$rc"
}

grub_defaults() { cat /etc/default/grub /etc/default/grub.d/* 2>/dev/null || true; }

# pkg_owns <path> — does an installed package ship this file?
pkg_owns() {
    case "$PKG_MANAGER" in
        apt-get)        dpkg -S "$1" ;;
        dnf|yum|zypper) rpm -qf "$1" ;;
        *)              return 1 ;;
    esac &>/dev/null
}

# pkg_generated <path> — written by an install script, so dpkg does not list it, but it
# belongs to a package that stays. Not /etc/audit: hardening adds its own rules there.
pkg_generated() {
    case "$1" in
        /etc/postfix/main.cf|/etc/aide/*|/etc/ufw/*) pkg_owns "${1%/*}" ;;
        /etc/default/exim4) pkg_owns /etc/exim4 ;;
        *) return 1 ;;
    esac
}

# pkg_pristine <path> — is this file exactly as its package shipped it? Then the
# apply only installed the package, it did not write the file. Owning is not
# enough: authselect's files belong to a package and still hold the hardening.
pkg_pristine() {
    local sum
    case "$PKG_MANAGER" in
        apt-get)
            sum=$(md5sum < "$1") || return 1
            grep -qxF -- " $1 ${sum%% *}" < <(dpkg-query -W -f='${Conffiles}\n') \
                || grep -qsxF -- "${sum%% *}  $1" /var/lib/ucf/hashfile ;;
        dnf|yum|zypper)
            sum=$(sha256sum < "$1") || return 1
            grep -qxF -- "$1 ${sum%% *}" \
                < <(rpm -qf --qf '[%{FILENAMES} %{FILEDIGESTS}\n]' "$1" 2>/dev/null) ;;
        *)  return 1 ;;
    esac
}

# added_conffiles <backup_dir> — "package<TAB>package at its version<TAB>path" for each
# config file of a package that was not installed before the apply.
added_conffiles() {
    case "$PKG_MANAGER" in
        apt-get)
            dpkg-query -W -f='${db:Status-Abbrev}\t${Package}\t${binary:Package}\t${Version}\n${Conffiles}\n' \
                | awk -F'\t' 'NR==FNR {old[$1]=1; next}
                              /^[^ ]/ {added = $1 ~ /^ii/ && !($2 in old); id = $3 "\t" $3 "=" $4; next}
                              added && split($0, c, " ") == 2 {print id "\t" c[1]}' "$1/packages.txt" - ;;
        dnf|yum)
            # File flags: 1 = config, 64 = ghost (not in the package's archive).
            rpm -qa --qf '[%{=NAME}\t%{=NAME}.%{=ARCH}\t%{=NAME}-%{=VERSION}-%{=RELEASE}.%{=ARCH}\t%{FILEFLAGS}\t%{FILENAMES}\n]' \
                | awk -F'\t' -v OFS='\t' 'NR==FNR {old[$1]=1; next}
                              !($1 in old) && $4 % 2 && int($4 / 64) % 2 == 0 {print $2, $3, $5}' "$1/packages.txt" - ;;
    esac
}

# fetch_pkg_tar <dir> <package> <package at its version> — the package's files as
# <dir>/pkg.tar. Repos drop superseded versions; the current one is the next best.
fetch_pkg_tar() {
    cd "$1" || return 1
    case "$PKG_MANAGER" in
        apt-get)
            apt-get download "$3" || apt-get download "$2" || return 1
            dpkg-deb --fsys-tarfile ./*.deb > pkg.tar ;;
        dnf|yum)
            # reinstall --downloadonly: `download` is a plugin that may be missing.
            "$PKG_MANAGER" -y download "$3" || "$PKG_MANAGER" -y download "$2" \
                || "$PKG_MANAGER" -y reinstall --downloadonly --downloaddir=. "$3" || return 1
            # dnf does not check the signature of a package it only downloads, and
            # rpm -K also accepts an unsigned one ("digests OK").
            [[ "$(LC_ALL=C rpm -K ./*.rpm)" == *"signatures OK" ]] || return 1
            # By file name, rpm 4.16 (EL9) writes a .tgz and 4.19 (EL10) writes to stdout.
            cat ./*.rpm | rpm2archive - > pkg.tar ;;
    esac
}

# restore_added_conffiles <backup_dir> — apt, dnf: a package the apply installed stays,
# but its config files are in no backup: the hardening's version is still there
# (auditd.conf: halt on a full disk) or was deleted above (pwquality.conf). Put the
# shipped file back. Taken out of the package: a reinstall would run its scripts.
restore_added_conffiles() {
    case "$PKG_MANAGER" in apt-get|dnf|yum) ;; *) return 0 ;; esac
    [[ -s "$1/packages.txt" ]] || return 0
    local tmp pkg exact path p hit dir failed=0 count=0
    tmp=$(mktemp -d) || return 1
    if ! added_conffiles "$1" > "$tmp/added"; then
        log_error "Could not list the packages the apply added — their config files were not restored."
        rm -rf "$tmp"; return 1
    fi
    if ! tar tzf "$1/configs.tar.gz" > "$tmp/held"; then rm -rf "$tmp"; return 1; fi
    while IFS=$'\t' read -r pkg exact path; do
        hit=false
        for p in $BACKUP_DIRS; do
            if [[ "$path" == "$p" || "$path" == "$p"/* ]]; then hit=true; break; fi
        done
        if [[ "$hit" == false ]] || grep -qxF -- "${path#/}" "$tmp/held" \
           || ! apply_created "$1" "$path" || pkg_pristine "$path" 2>/dev/null; then continue; fi
        dir="$tmp/$pkg"
        if [[ ! -d "$dir" ]]; then
            mkdir "$dir"
            (fetch_pkg_tar "$dir" "$pkg" "$exact") </dev/null &>/dev/null || rm -f "$dir/pkg.tar"
        fi
        if tar xf "$dir/pkg.tar" -C "$dir" ".$path" 2>/dev/null \
           && mkdir -p "${path%/*}" && cp -a --remove-destination "$dir$path" "$path"; then
            # cp -a brought the temp directory's SELinux label along.
            if command -v restorecon &>/dev/null; then restorecon -F "$path" 2>/dev/null || true; fi
            count=$((count + 1))
        else
            log_error "Could not restore the packaged ${path} (${pkg}) — check network/repos"
            failed=1
        fi
    done < "$tmp/added"
    rm -rf "$tmp"
    if [[ "$count" -gt 0 ]]; then log_info "Packaged config files restored (${count})"; fi
    return "$failed"
}

# restore_rpmsave <backup_dir> <package>... — rpm moves an edited config file of a package
# it removes to <file>.rpmsave, and the reinstall brings the shipped one (tuned: the chosen
# profile was gone). BACKUP_DIRS are already back. By ctime: rpm keeps the old mtime.
restore_rpmsave() {
    case "$PKG_MANAGER" in dnf|yum|zypper) ;; *) return 0 ;; esac
    local path p hit list failed=0 count=0
    if ! list=$(rpm -qc "${@:2}" 2>/dev/null); then
        log_error "Could not list the config files of the reinstalled packages — .rpmsave files were left in place."
        return 1
    fi
    while IFS= read -r path; do
        [[ -n "$(find "${path}.rpmsave" -cnewer "$1/packages.txt" 2>/dev/null || true)" ]] || continue
        hit=false
        for p in $BACKUP_DIRS; do
            if [[ "$path" == "$p" || "$path" == "$p"/* ]]; then hit=true; break; fi
        done
        if [[ "$hit" == true ]]; then continue; fi
        if mv -fT "${path}.rpmsave" "$path"; then
            count=$((count + 1))
        else
            log_error "Could not restore ${path} from ${path}.rpmsave"
            failed=1
        fi
    done <<< "$list"
    if [[ "$count" -gt 0 ]]; then log_info "Edited config files of reinstalled packages restored (${count})"; fi
    return "$failed"
}

# ── Pre-flight ────────────────────────────────────────────────────────────────

# pkg_lock_holder <pm> — print "<pid> (<name>)" of whoever holds the package
# manager; nothing when it is free. Read-only. dnf keeps no lock file it holds
# open between transactions (checked on Rocky 9), so dnf/yum go by process name.
pkg_lock_holder() {
    local pm=$1 pid=""
    case "$pm" in
        apt-get)
            pid=$(find /proc/[0-9]*/fd -lname '/var/lib/dpkg/lock*' 2>/dev/null | head -1 | cut -d/ -f3) ;;
        dnf|yum)
            pid=$(pgrep -x 'dnf|yum|dnf-automatic' 2>/dev/null | head -1 || true) ;;
        zypper)
            [[ -s /run/zypp.pid ]] && pid=$(cat /run/zypp.pid 2>/dev/null)
            [[ -n "$pid" ]] && ! kill -0 "$pid" 2>/dev/null && pid="" ;;
    esac
    if [[ -n "$pid" ]]; then echo "${pid} ($(cat "/proc/${pid}/comm" 2>/dev/null || echo '?'))"; fi
    return 0
}

# pkg_lock_check <pm> <fatal:true|false> — a held lock would otherwise surface
# mid-run as a raw "Could not get lock". Non-fatal for --unapply/--uninstall:
# the dead-man revert runs unattended and its config restore needs no package
# manager — blocking it would leave a locked-out box locked out.
pkg_lock_check() {
    local holder; holder=$(pkg_lock_holder "$1")
    [[ -z "$holder" ]] && return 0
    if [[ "$2" == true ]]; then
        log_error "Package manager is busy — held by ${holder}. Wait for it to finish, then re-run."
        exit 1
    fi
    log_warn "Package manager is busy — held by ${holder}. Configs will be restored; reinstalling removed packages may fail."
    return 0
}

# Checks before --apply touches anything: half-applied hardening is the worst state.
# Returns 1 (after logging every problem) when apply must not start.
preflight_apply() {
    local bad=0 holder
    holder=$(pkg_lock_holder "$PKG_MANAGER")
    if [[ -n "$holder" ]]; then
        log_error "Package manager is busy — held by ${holder}. Wait for it to finish, then re-run."
        bad=1
    fi
    # [[ -w ]] is access(2): false on a read-only mount even for root (verified).
    if [[ ! -w /etc ]]; then
        log_error "/etc is not writable (read-only filesystem?)."
        bad=1
    fi
    local base="$BACKUP_BASE"
    [[ -d "$base" ]] || base=$(dirname "$base")
    if [[ ! -w "$base" ]]; then
        log_error "${base} is not writable — no backup, no apply."
        bad=1
    else
        # Backup = config tarball + three ARFs (~50 MB on Ubuntu L1); the margin
        # also covers packages the remediation installs when it shares the fs.
        local need avail
        # shellcheck disable=SC2086  # BACKUP_DIRS is a word list by design
        need=$(du -sk $BACKUP_DIRS 2>/dev/null | awk '{s+=$1} END{print s+0}' || true)
        need=$(( need + 200 * 1024 ))
        avail=$(df -Pk "$base" 2>/dev/null | awk 'NR==2{print $4}' || true)
        if [[ "$avail" =~ ^[0-9]+$ && "$avail" -lt "$need" ]]; then
            log_error "Not enough disk space in ${base}: ~$(( need / 1024 )) MiB needed, $(( avail / 1024 )) MiB free."
            bad=1
        fi
    fi
    # Warn only: offline hardening works, but the remediation's package installs
    # (and a later --unapply reinstall) will not. No outbound probe on purpose.
    if ! awk 'NR>1 && $2=="00000000"{f=1} END{exit !f}' /proc/net/route 2>/dev/null \
       && ! awk '$1=="00000000000000000000000000000000" && $2=="00" && $NF!="lo"{f=1} END{exit !f}' /proc/net/ipv6_route 2>/dev/null; then
        log_warn "No default route — rules that install packages will fail, and --unapply cannot reinstall packages offline."
    fi
    return "$bad"
}

# ── Report retention ──────────────────────────────────────────────────────────

# Keep the newest runs of one report kind (scan|dryrun|cve|lynis); a run is every
# file sharing a timestamp. Newest by mtime, as --last picks it. Only names
# hardenix writes are touched: --report-dir may hold other files.
prune_reports() {
    local kind="$1" ts old=()
    [[ "$REPORT_KEEP" -gt 0 ]] || return 0
    mapfile -t old < <(find "$REPORT_DIR" -maxdepth 1 -type f -name "${kind}_*" -printf '%T@ %f\n' 2>/dev/null \
        | sort -rn \
        | sed -nE "s/^[^ ]+ ${kind}_([0-9]{8}_[0-9]{6})\.(arf|html|json|stats|err|txt|xml|dat)$/\1/p" \
        | awk '!seen[$0]++' \
        | tail -n "+$(( REPORT_KEEP + 1 ))")
    for ts in "${old[@]}"; do
        rm -f "${REPORT_DIR}/${kind}_${ts}".{arf,html,json,stats,err,txt,xml,dat} || true
    done
}

# ── Posture history ───────────────────────────────────────────────────────────

# Append this scan run to history.jsonl as one JSON line. Called from cleanup(),
# so a failed scan and a --min-score exit are recorded too. A number no layer
# recorded is null, never 0. prune_reports() does not match the file name.
append_history() {
    case "$MODE" in scan|scan_compliance|scan_cve|scan_lynis) ;; *) return 0 ;; esac
    [[ -f "$POSTURE_STATS" ]] || return 0    # stopped before the scan started
    local err
    err=$(python3 - "$POSTURE_STATS" "${REPORT_DIR}/history.jsonl" "$SCRIPT_VERSION" \
                    "$MODE" "$SEC_LEVEL" 2>&1 <<'PYEOF'
import json, os, sys
from datetime import datetime, timezone

stats_f, out, version, mode, level = sys.argv[1:6]

def num(key, conv):
    try:    return conv(st[key])
    except (KeyError, ValueError): return None

try:
    with open(stats_f) as f:
        st = dict(l.rstrip('\n').split('=', 1) for l in f if '=' in l)
    score = num('compliance_score', float)
    # No rule passed or failed: the recorded 0.0 is not a measurement.
    if not (num('compliance_pass', int) or num('compliance_fail', int)):
        score = None
    line = json.dumps({
        'timestamp':   datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'version':     version,
        'mode':        mode.replace('_', '-'),
        # The CVE and Lynis scans do not depend on --level.
        'level':       (int(level) if level.isdigit() else level) if mode in ('scan', 'scan_compliance') else None,
        'score':       score,
        'cve_count':   num('cve_total', int),
        'lynis_index': num('lynis_index', int),
    }) + '\n'
    os.makedirs(os.path.dirname(out), exist_ok=True)
    # Fixed name, written as root: in a --report-dir others can write to, do not
    # follow a planted symlink or block on a planted FIFO.
    fd = os.open(out, os.O_WRONLY | os.O_APPEND | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o644)
    if os.write(fd, line.encode()) != len(line):
        sys.exit('short write')
except OSError as e:
    sys.exit(str(e))
PYEOF
    ) || log_warn "Scan not recorded in ${REPORT_DIR}/history.jsonl: ${err}" >&2
}

# ── Backup ────────────────────────────────────────────────────────────────────

# Keep only the newest $BACKUP_KEEP backups. Every apply writes a full tarball of
# the profile's config paths, so an unbounded history fills the disk on any box
# that is hardened repeatedly. Logs to stderr — create_backup()'s stdout is its
# return value.
prune_backups() {
    [[ "$BACKUP_KEEP" -gt 0 ]] || return 0

    local dirs=()
    mapfile -t dirs < <(find "$BACKUP_BASE" -mindepth 1 -maxdepth 1 -type d \
                        -name '20*_*' -printf '%f\n' 2>/dev/null | sort -r)
    [[ ${#dirs[@]} -le "$BACKUP_KEEP" ]] && return 0

    # Never prune the one --unapply would use, whatever its age.
    local keep_target=""
    [[ -e "${BACKUP_BASE}/latest" ]] && keep_target=$(basename "$(readlink -f "${BACKUP_BASE}/latest")")

    local removed=0 d
    for d in "${dirs[@]:$BACKUP_KEEP}"; do
        [[ "$d" == "$keep_target" ]] && continue
        rm -rf "${BACKUP_BASE:?}/${d}" && removed=$((removed + 1))
    done
    if [[ "$removed" -gt 0 ]]; then
        log_info "Pruned ${removed} old backup(s) — keeping ${BACKUP_KEEP} (--keep)" >&2
    fi
    return 0
}

# Called as `if ! dir=$(create_backup)`, where bash ignores set -e: every step that
# matters needs its own `|| return 1`.
create_backup() {
    local backup_dir; backup_dir="${BACKUP_BASE}/$(date +%Y%m%d_%H%M%S)"
    # 0700: configs.tar.gz carries the SSH host private keys and sudoers.
    mkdir -m 700 "$backup_dir" || return 1

    local dirs_to_backup=()
    IFS=' ' read -ra dirs_to_backup <<< "$BACKUP_DIRS"

    local existing=() absent=()
    for d in "${dirs_to_backup[@]}"; do
        # Skip exclusion paths
        local skip=false
        if [[ -n "$EXCLUSION_PATHS" ]]; then
            for ex in $EXCLUSION_PATHS; do
                [[ "$d" == "$ex" || "$d" == "$ex"/* ]] && skip=true && break
            done
        fi
        [[ "$skip" == true ]] && continue
        if [[ -e "$d" || -L "$d" ]]; then existing+=("$d"); else absent+=("$d"); fi
    done
    # So --unapply can tell "hardening created it" from "never backed up".
    printf '%s\n' "${absent[@]}" > "${backup_dir}/absent_paths.txt" || return 1

    # The archive is not just a convenience: revert_hardening() DELETES files that
    # exist now but are absent from it. A silently partial archive therefore turns
    # --unapply into a config shredder, so verify it here — before anything on the
    # system has changed — and refuse to go on if it is not sound.
    if [[ ${#existing[@]} -gt 0 ]]; then
        local tar_rc=0
        tar czf "${backup_dir}/configs.tar.gz" --exclude="$OWN_FILES" "${existing[@]}" \
            2>"${backup_dir}/tar.err" || tar_rc=$?
        # GNU tar: 1 = "file changed as we read it" (benign on a live box), 2 = fatal.
        if [[ $tar_rc -ge 2 ]]; then
            log_error "Config backup failed (tar exit ${tar_rc})." >&2
            sed 's/^/    /' "${backup_dir}/tar.err" >&2
            return 1
        fi
        if ! tar tzf "${backup_dir}/configs.tar.gz" >"${backup_dir}/tar.list" 2>/dev/null; then
            log_error "Config archive is unreadable — refusing to continue." >&2
            return 1
        fi
        # Every path we meant to archive must actually be in it; a missing one is
        # exactly the case that would delete live config on --unapply.
        local missing=() d pat
        for d in "${existing[@]}"; do
            pat="${d#/}"; pat="${pat//./\\.}"     # /etc/sysctl.conf → literal dots
            grep -qE "^${pat}(/|\$)" "${backup_dir}/tar.list" || missing+=("$d")
        done
        if [[ ${#missing[@]} -gt 0 ]]; then
            log_error "Backup is incomplete — these paths are missing from the archive:" >&2
            printf '    • %s\n' "${missing[@]}" >&2
            return 1
        fi
        rm -f "${backup_dir}/tar.list"
        if [[ $tar_rc -eq 1 ]]; then
            log_warn "tar reported changed files during backup (see ${backup_dir}/tar.err)" >&2
        else
            rm -f "${backup_dir}/tar.err"
        fi
        log_info "Config files archived and verified (${#existing[@]} paths)" >&2
    fi

    # --unapply disables and enables from these two lists; an empty one is a failed query.
    if ! enabled_services > "${backup_dir}/services_enabled.txt" || [[ ! -s "${backup_dir}/services_enabled.txt" ]]; then
        log_error "Could not list the enabled services (systemctl list-unit-files)." >&2
        return 1
    fi
    # Apply also stops services; enable state alone does not bring those back.
    if [[ -d /run/systemd/system ]] \
       && { ! active_units > "${backup_dir}/services_active.txt" || [[ ! -s "${backup_dir}/services_active.txt" ]]; }; then
        log_error "Could not list the running services (systemctl list-units)." >&2
        return 1
    fi
    log_info "Service states saved" >&2
    backed_files > "${backup_dir}/files_before.txt" || return 1

    local roots; mapfile -t roots < <(log_and_home_paths)
    if ! (umask 077; perms record "${backup_dir}/perms.jsonl" "${roots[@]}"); then
        log_error "Could not record log, init and boot file permissions." >&2
        return 1
    fi

    if ! account_perms > "${backup_dir}/account_perms.txt"; then
        log_error "Could not record the permissions of /etc/passwd, shadow and group." >&2
        return 1
    fi

    if ! (umask 077; password_aging > "${backup_dir}/password_aging.txt"); then
        log_error "Could not read password aging from /etc/shadow." >&2
        return 1
    fi

    # Snapshot installed packages so --unapply can reinstall any the
    # remediation removed.
    if ! snapshot_packages > "${backup_dir}/packages.txt" || [[ ! -s "${backup_dir}/packages.txt" ]]; then
        log_error "Could not list the installed packages." >&2
        return 1
    fi
    log_info "Package list saved ($(wc -l < "${backup_dir}/packages.txt") packages)" >&2

    # Save current .yml profile alongside backup
    cp "$CONF_FILE" "${backup_dir}/profile.yml" || return 1
    (umask 077; sysctl -a > "${backup_dir}/sysctl_before.txt" 2>/dev/null) || true
    [[ -s "${backup_dir}/sysctl_before.txt" ]] \
        || log_warn "Could not read the kernel settings — after --unapply some stay until reboot." >&2

    local applied; applied=$(cat "$STATE_FILE" 2>/dev/null || true)
    cat > "${backup_dir}/manifest.conf" <<EOF || return 1
[meta]
timestamp=$(date -Iseconds)
distro_pretty=${DISTRO_PRETTY}
distro_id=${DISTRO_ID}
distro_version=${DISTRO_VERSION}
profile_id=${PROFILE_ID}
active_profile_id=${ACTIVE_PROFILE_ID}
env=${ENV_PROFILE}
xml_path=${XML_PATH}
hook_rollback=${HOOK_ROLLBACK}
applied_level=${applied}
EOF

    # `latest` is what --unapply restores and what pruning spares, so it must stay
    # on the pre-hardening state: a backup of an already hardened box never takes it.
    if [[ -n "$applied" && -f "${BACKUP_BASE}/latest/manifest.conf" ]]; then
        log_info "Already hardened — --unapply will still restore $(basename "$(readlink -f "${BACKUP_BASE}/latest")")" >&2
    else
        ln -sfn "$backup_dir" "${BACKUP_BASE}/latest" || return 1
    fi
    log_info "Backup complete: $backup_dir" >&2
    prune_backups          # after `latest` is settled, so it is never the victim
    echo "$backup_dir"
}

# ── Reports ───────────────────────────────────────────────────────────────────

generate_html_report() {
    local arf="$1" html="$2"
    if command -v oscap-report &>/dev/null; then
        oscap-report --output "$html" "$arf" 2>/dev/null \
            && log_detail "HTML report: $html" \
            || log_warn "oscap-report failed (try: pip3 install openscap-report)"
    else
        oscap xccdf generate report --output "$html" "$arf" 2>/dev/null \
            && log_detail "HTML report: $html" \
            || log_warn "HTML report generation failed"
    fi
}

generate_json_report() {
    local arf="$1" json="$2"
    command -v python3 &>/dev/null || { log_warn "python3 not found — JSON skipped"; return; }

    arf_counts "$arf" "$json" >/dev/null
    log_info "JSON report: $json"
}

# print_failing_rules <arf> [budget]
# budget = how many listing rows may be printed; 0 = unlimited (pipe/--full).
print_failing_rules() {
    local arf="$1" budget="${2:-0}"
    [[ ! -f "$arf" ]] && return
    command -v python3 &>/dev/null || return

    python3 - "$arf" "$budget" <<'PYEOF'
import re, sys
from collections import defaultdict
import xml.etree.ElementTree as ET

NS   = 'http://checklists.nist.gov/xccdf/1.2'
tree = ET.parse(sys.argv[1]).getroot()
budget = int(sys.argv[2]) if len(sys.argv) > 2 else 0

rules = {}
for rule in tree.iter(f'{{{NS}}}Rule'):
    rid   = rule.get('id', '')
    title = re.sub(r'[\x00-\x1f\x7f-\x9f]', ' ', rule.findtext(f'{{{NS}}}title') or '')
    sev   = rule.get('severity', 'unknown')
    rules[rid] = (title.strip(), sev)

SEV_ORDER = {'high': 0, 'medium': 1, 'low': 2, 'unknown': 3}
SEV_COLOR = {
    'high':    '\033[0;31m',
    'medium':  '\033[1;33m',
    'low':     '\033[0;34m',
    'unknown': '\033[0;37m',
}
NC   = '\033[0m'
BOLD = '\033[1m'

failed = []
for rr in tree.iter(f'{{{NS}}}rule-result'):
    r = rr.find(f'{{{NS}}}result')
    if r is not None and r.text and r.text.strip() == 'fail':
        rid = rr.get('idref', '')
        title, sev = rules.get(rid, ('', 'unknown'))
        short = rid.split('_rule_')[-1] if '_rule_' in rid else rid
        short = re.sub(r'[\x00-\x1f\x7f-\x9f]', '', short)
        failed.append((SEV_ORDER.get(sev, 3), sev, short, title))

failed.sort()

if not failed:
    print(f"\n  {BOLD}No failing rules found.{NC}")
    sys.exit(0)

groups = defaultdict(list)
for _, sev, short, title in failed:
    groups[sev].append((short, title))

SEP_W = 72
RW    = 42
TW    = 34

# With a budget, drop the per-severity banners (3 rows each) and print a flat,
# severity-ordered list — the highest-severity findings are what has to survive
# the trim on a console that cannot scroll.
if budget:
    shown = 0
    for _, sev, short, title in failed:
        if shown >= budget:
            break
        col = SEV_COLOR.get(sev, NC)
        r = (short[:RW-1] + '…') if len(short) > RW else short
        t = (title[:TW-1] + '…') if len(title) > TW else title
        print(f"    {col}{sev.upper():<7}{NC} {r:<{RW}}  {t}")
        shown += 1
    if len(failed) > shown:
        print(f"    {BOLD}… +{len(failed) - shown} more{NC} — full list in the report (or use --full)")
else:
  for sev in ['high', 'medium', 'low', 'unknown']:
    items = groups.get(sev, [])
    if not items:
        continue
    col   = SEV_COLOR.get(sev, NC)
    label = f"  {sev.upper()}  ({len(items)} rule{'s' if len(items) != 1 else ''})"
    print(f"\n  {col}{'━' * SEP_W}{NC}")
    print(f"  {col}{BOLD}{label}{NC}")
    print(f"  {col}{'━' * SEP_W}{NC}")
    for short, title in items:
        r = (short[:RW-1] + '…') if len(short) > RW else short
        t = (title[:TW-1] + '…') if len(title) > TW else title
        print(f"    {r:<{RW}}  {t}")

counts = {s: len(groups.get(s, [])) for s in ['high', 'medium', 'low', 'unknown']}
total  = sum(counts.values())
parts  = []
for s in ['high', 'medium', 'low', 'unknown']:
    if counts[s]:
        col = SEV_COLOR.get(s, NC)
        parts.append(f"{col}{counts[s]} {s}{NC}")
print(f"\n  {BOLD}Total: {total} failing rules{NC}  ({'  ·  '.join(parts)})")
if any(short.startswith('rpm_verify_') for _, _, short, _ in failed):
    print("  rpm_verify_*: --apply never fixes these; see which files differ with 'rpm -Va'.")
PYEOF
}

# print_arf_diff <before.arf> <after.arf> [budget]
# Per-rule comparison of two scans. budget as in print_failing_rules, shared by
# both lists, regressions first. Returns 1 when either file is not a usable result.
print_arf_diff() {
    python3 - "$1" "$2" "${3:-0}" <<'PYEOF'
import re, sys
from collections import Counter
import xml.etree.ElementTree as ET

NS     = 'http://checklists.nist.gov/xccdf/1.2'
CTL    = r'[\x00-\x1f\x7f-\x9f]'
budget = int(sys.argv[3])
rules  = {}

def load(path):
    try:
        tree = ET.parse(path).getroot()
    except (OSError, ET.ParseError) as e:
        sys.exit(f"  Cannot read {path}: {e}")
    for rule in tree.iter(f'{{{NS}}}Rule'):
        title = re.sub(CTL, ' ', rule.findtext(f'{{{NS}}}title') or '').strip()
        rules[rule.get('id', '')] = (title, rule.get('severity', 'unknown'))
    res = {}
    for rr in tree.iter(f'{{{NS}}}rule-result'):
        rid = rr.get('idref', '')
        t = re.sub(CTL, '', rr.findtext(f'{{{NS}}}result') or '').strip() or 'unknown'
        if res.get(rid) != 'fail':      # a rule reported twice: the failure counts
            res[rid] = t
    if all(t == 'notselected' for t in res.values()):
        sys.exit(f"  No rule results in {path}")
    return res

before, after = load(sys.argv[1]), load(sys.argv[2])

SEV_ORDER = {'high': 0, 'medium': 1, 'low': 2, 'unknown': 3}
SEV_COLOR = {'high': '\033[0;31m', 'medium': '\033[1;33m', 'low': '\033[0;34m', 'unknown': '\033[0;37m'}
R = '\033[0;31m'; G = '\033[0;32m'; NC = '\033[0m'; BOLD = '\033[1m'
RW, TW = 42, 34

changed, same = {}, Counter()
for rid in before.keys() | after.keys():
    b, a = before.get(rid, 'absent'), after.get(rid, 'absent')
    if a == b:
        same[a] += 1
        continue
    title, sev = rules.get(rid, ('', 'unknown'))
    if sev not in SEV_ORDER:
        sev = 'unknown'
    short = re.sub(CTL, '', rid.split('_rule_')[-1])
    changed.setdefault((b, a), []).append((SEV_ORDER[sev], sev, short, title))

left = budget
for label, col, key in (('Regressions (pass → fail)', R, ('pass', 'fail')),
                        ('Fixed (fail → pass)', G, ('fail', 'pass'))):
    items = sorted(changed.pop(key, []))
    print(f"\n  {col if items else ''}{BOLD}{label}: {len(items)}{NC}")
    shown = items[:left] if budget else items
    left -= len(shown)
    for _, sev, short, title in shown:
        r = (short[:RW-1] + '…') if len(short) > RW else short
        t = (title[:TW-1] + '…') if len(title) > TW else title
        print(f"    {SEV_COLOR[sev]}{sev.upper():<7}{NC} {r:<{RW}}  {t}")
    if len(items) > len(shown):
        print(f"    {BOLD}… +{len(items) - len(shown)} more{NC} — use --full to list all")

def counts(pairs):
    return '  ·  '.join(f"{n} {name}" for name, n in pairs) or 'none'

other = Counter({f"{b} → {a}": len(v) for (b, a), v in changed.items()})
print(f"\n  {BOLD}Other changes:{NC} {counts(other.most_common())}")
print(f"  {BOLD}Unchanged:{NC}     {counts(same.most_common())}")
PYEOF
}

# print_scan_summary <arf>
# Always records the numbers for the combined posture box; prints its own box
# only outside --scan, where that box IS the summary.
print_scan_summary() {
    local arf="$1"
    [[ ! -f "$arf" ]] && return
    command -v python3 &>/dev/null || return

    local counts
    counts=$(arf_counts "$arf") || return 0

    local p f e u o score detail
    read -r p f e u o score detail <<<"$counts"
    stat_put compliance_pass  "$p"
    stat_put compliance_fail  "$f"
    stat_put compliance_score "$score"
    if (( u > 0 )); then
        stat_put compliance_unverified "$detail"
    fi

    [[ "$COMBINED_SCAN" == true ]] && return 0

    local score_str="${score}%"
    echo ""
    printf "  ${BOLD}┌─ Scan Summary %s┐${NC}\n" "$(printf '─%.0s' $(seq 1 31))"
    printf "  │  ${GREEN}Pass       ${NC}: %-6s                         │\n" "$p"
    printf "  │  ${RED}Fail       ${NC}: %-6s                         │\n" "$f"
    printf "  │  ${YELLOW}Error      ${NC}: %-6s                         │\n" "$e"
    printf "  │  Not checked: %-6s                         │\n" "$o"
    printf "  │  Score      : ${BOLD}%s${NC}%*s│\n" "$score_str" $((31 - ${#score_str})) ""
    printf "  ${BOLD}└%s┘${NC}\n" "$(printf '─%.0s' $(seq 1 46))"
    if (( u > 0 )); then
        log_warn "Neither pass nor fail, counted against the score: ${detail}"
    fi
}

# One box for the whole posture scan: every layer's headline number plus the
# findings that matter, sized to the terminal. On a console that cannot scroll
# this is the screen the operator is left looking at, so it has to be complete
# enough to act on and short enough to survive.
# print_posture_summary <arf> <report_path> <finding_rows>
print_posture_summary() {
    local arf="$1" report="$2" rows="${3:-6}"
    command -v python3 &>/dev/null || return 0

    python3 - "$POSTURE_STATS" "$arf" "$report" "$rows" \
              "$SCRIPT_VERSION" "$DISTRO_PRETTY" "$SEC_LEVEL_LABEL" "$TERM_COLS" <<'PYEOF'
import sys, os, re
import xml.etree.ElementTree as ET

stats_f, arf, report, rows, ver, distro, level, cols = sys.argv[1:9]
rows = int(rows)

R='\033[0;31m'; G='\033[0;32m'; Y='\033[1;33m'; C='\033[0;36m'; B='\033[1m'; NC='\033[0m'
ANSI = re.compile(r'\033\[[0-9;]*m')

# Box width. 62 was too narrow for real data: a Rocky 9.8 baseline clipped both
# the title and the severity tail ("… 4 unkno…") because 193 failures make the
# counts three digits wide. 70 is the floor that fits the widest realistic title
# and counts row while the whole box (W+8) still lands inside 80 columns. On a
# wider terminal take the room, capped at 110 — past that the eye has to travel
# further than the content is worth. Off a TTY there is no width to measure, so
# use the floor and keep logs and reports a stable shape.
try:    cols = int(cols)
except ValueError: cols = 0
W = 70 if cols <= 0 else max(cols - 10, 40)
def vlen(s): return len(ANSI.sub('', s))
def row(s):  return f"  │  {s}{' ' * max(0, W - vlen(s))}  │"
def sep():   return "  ├" + "─" * (W + 4) + "┤"

st = {}
if stats_f and os.path.exists(stats_f):
    for line in open(stats_f):
        if '=' in line:
            k, v = line.rstrip('\n').split('=', 1)
            st[k] = v

# Failing rules, worst severity first. Parsed before anything prints because the
# header needs the severity counts and the listing below needs the same list.
SEV_ORDER = {'high': 0, 'medium': 1, 'low': 2, 'unknown': 3}
SEV_COLOR = {'high': R, 'medium': Y, 'low': '\033[0;34m', 'unknown': '\033[0;37m'}
failed = []
if arf and os.path.exists(arf):
    NS = 'http://checklists.nist.gov/xccdf/1.2'
    tree = ET.parse(arf).getroot()
    sev_of = {r.get('id',''): r.get('severity','unknown') for r in tree.iter(f'{{{NS}}}Rule')}
    for rr in tree.iter(f'{{{NS}}}rule-result'):
        res = rr.find(f'{{{NS}}}result')
        if res is not None and res.text and res.text.strip() == 'fail':
            rid = rr.get('idref', '')
            sev = sev_of.get(rid, 'unknown')
            short = rid.split('_rule_')[-1] if '_rule_' in rid else rid
            short = re.sub(r'[\x00-\x1f\x7f-\x9f]', '', short)
            failed.append((SEV_ORDER.get(sev, 3), sev, short))
    failed.sort()

# The inner width between the corners is W+4; the header spends 3 of it on
# "─ " and the space after the title, so the title gets at most W+1.
title = f"hardenix {ver} · {distro} · {level}"
if len(title) > W + 1:
    title = title[:W] + '…'
print()
print(f"  {B}┌─ {title} " + "─" * max(0, W + 1 - len(title)) + f"┐{NC}")

try:
    score = float(st['compliance_score'])
except (KeyError, ValueError):
    score = None
if score is not None:
    col = G if score >= 90 else (Y if score >= 70 else R)
    print(row(f"{'Compliance':<12} {col}{f'{score} %':<9}{NC} "
              f"{st.get('compliance_pass','?')} pass · {st.get('compliance_fail','?')} fail"))
    if 'compliance_unverified' in st:
        note = f"unverified, counted against it: {st['compliance_unverified']}"
        if len(note) > W - 13:
            note = note[:W - 14] + '…'
        print(row(f"{'':<12} {Y}{note}{NC}"))
else:
    print(row(f"{'Compliance':<12} {Y}{'skipped':<9}{NC} scan produced no usable result"))

# "128 fail" is not actionable; "4 high" is. This also gives the trimmed listing
# below a shape — "… +118 more" alone says nothing about what is in those 118.
if failed:
    counts = {}
    for _, sev, _ in failed:
        counts[sev] = counts.get(sev, 0) + 1
    tail = " · ".join(f"{counts[s]} {s}" for s in ('high', 'medium', 'low', 'unknown') if counts.get(s))
    maxtail = W - 23
    if len(tail) > maxtail:
        tail = tail[:maxtail - 1] + '…'
    col = R if counts.get('high') else Y
    print(row(f"{'Failing':<12} {col}{len(failed):<9}{NC} {tail}"))

if 'lynis_index' in st:
    idx = st['lynis_index']
    try:    col = G if int(idx) >= 75 else (Y if int(idx) >= 50 else R)
    except ValueError: col = NC
    print(row(f"{'Lynis':<12} {col}{idx+'/100':<9}{NC} "
              f"{st.get('lynis_warnings','0')} warnings · {st.get('lynis_suggestions','0')} suggestions"))
else:
    print(row(f"{'Lynis':<12} {Y}{'skipped':<9}{NC} not installed or audit failed"))

if 'cve_total' in st:
    def num(k):
        try:    return int(st.get(k, 0))
        except ValueError: return 0
    crit, high = num('cve_critical'), num('cve_high')
    col  = R if (crit or high) else G
    tail = f"{crit} critical · {high} high"
    if 'cve_advisories' in st: tail += f" · {st['cve_advisories']} advisories"
    print(row(f"{'CVE':<12} {col}{st['cve_total']:<9}{NC} {tail}"))
else:
    print(row(f"{'CVE':<12} {Y}{'skipped':<9}{NC} no feed configured or scan failed"))

# One column per severity, side by side, when the terminal is wide enough to
# give each column something legible. Rule names run 28 median / 41 p90 / 48 max
# characters, so below MIN_CELL a column shows prefixes that match five different
# rules and the layout stops carrying information — there we fall back to the
# single-column list. Column heights are capped at the same row budget, so the
# box height does not follow the tallest severity (medium is usually ~75% of
# every failure).
MIN_CELL = 20          # narrowest column that still says something
GUT      = 3           # " │ " between columns

by_sev = {}
for _, sev, short in failed:
    by_sev.setdefault(sev, []).append(short)
present = [s for s in ('high', 'medium', 'low', 'unknown') if by_sev.get(s)]

cell = 0
if present:
    cell = (W - GUT * (len(present) - 1)) // len(present)

if failed and present and cell >= MIN_CELL:
    print(sep())
    cap = len(failed) if rows == 0 else max(1, rows)

    def clip(s, n):
        return s if len(s) <= n else s[:n - 1] + '…'

    heads, bodies = [], []
    for s in present:
        items = by_sev[s]
        body = [clip(x, cell) for x in items[:cap]]
        if len(items) > cap:
            body = body[:max(0, cap - 1)] + [clip(f"… +{len(items) - (cap - 1)} more", cell)]
        heads.append(f"{SEV_COLOR.get(s, NC)}{clip(f'{s.upper()} ({len(items)})', cell):<{cell}}{NC}")
        bodies.append(body)

    print(row((' ' + B + '│' + NC + ' ').join(heads)))
    for i in range(max(len(b) for b in bodies)):
        line = []
        for c, s in enumerate(present):
            txt = bodies[c][i] if i < len(bodies[c]) else ''
            line.append(f"{SEV_COLOR.get(s, NC)}{txt:<{cell}}{NC}")
        print(row((' ' + B + '│' + NC + ' ').join(line)))
elif failed:
    print(sep())
    shown = failed if rows == 0 else failed[:max(1, rows)]
    for _, sev, short in shown:
        col = SEV_COLOR.get(sev, NC)
        print(row(f"{col}{sev.upper():<7}{NC} {short[:W-9]}"))
    if len(failed) > len(shown):
        print(row(f"{B}… +{len(failed) - len(shown)} more failing rules{NC}"))

if report:
    print(sep())
    print(row(f"{C}{report[:W]}{NC}"))
print(f"  {B}└" + "─" * (W + 4) + f"┘{NC}")
PYEOF
}

# ── Dependency Installer ─────────────────────────────────────────────────────

# https_get <url> <file> — every redirect hop must stay on HTTPS. curl and wget
# differ there (wget cannot enforce it) and Debian ships without curl.
https_get() {
    python3 -I - "$1" "$2" <<'PY'
import shutil, sys, urllib.request

def https_only(url):
    if not url.lower().startswith("https://"):
        sys.exit(f"refusing a non-HTTPS URL: {url!r}")

class Redirects(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        https_only(newurl)
        return super().redirect_request(req, fp, code, msg, headers, newurl)

url, dest = sys.argv[1:3]
https_only(url)
try:
    with urllib.request.build_opener(Redirects).open(url, timeout=60) as r, open(dest, "wb") as f:
        shutil.copyfileobj(r, f, 1 << 20)
except OSError as e:
    sys.exit(f"download failed: {e}")
PY
}

install_ssg_from_github() {
    local xml_filename; xml_filename=$(basename "$XML_PATH")
    # Never in the upstream release; same list as DISTRO_ONLY in scripts/check-profiles.py.
    if [[ "$xml_filename" =~ ^ssg-(rl[0-9]+|almalinux(8|10))-ds\.xml$ ]]; then
        log_error "${xml_filename} comes only with the distro package, not with the GitHub release."
        echo -e "  Restore it   : ${BOLD}${PKG_MANAGER} reinstall ${SSG_PKG}${NC}"
        echo -e "  Or update it : ${BOLD}${PKG_MANAGER} upgrade ${SSG_PKG}${NC}"
        exit 1
    fi
    local dest_dir; dest_dir=$(dirname "$XML_PATH")
    local ssg_ver="$SSG_FALLBACK_VER"

    # mktemp, not /tmp/ssg_$$: the PID-based name was guessable and we run as root.
    local work; work=$(mktemp -d "/tmp/hardenix-ssg.XXXXXXXX")
    local tmp_zip="${work}/ssg.zip"

    log_info "Fetching latest SSG release from GitHub..."
    local fv=""
    if https_get "https://api.github.com/repos/ComplianceAsCode/content/releases/latest" \
            "${work}/release.json" 2>/dev/null; then
        fv=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["tag_name"].lstrip("v"))' \
            "${work}/release.json" 2>/dev/null || true)
    fi
    # The tag ends up in a URL and a path: digits and dots only.
    if [[ "$fv" =~ ^[0-9]+(\.[0-9]+)+$ ]]; then ssg_ver="$fv"; fi

    log_info "Downloading SSG v${ssg_ver} (about 200 MB)..."
    local zip_url="https://github.com/ComplianceAsCode/content/releases/download/v${ssg_ver}/scap-security-guide-${ssg_ver}.zip"
    if ! https_get "$zip_url" "$tmp_zip" || ! https_get "${zip_url}.sha512" "${work}/sha512"; then
        log_error "Download failed. Install manually from:"
        echo "  https://github.com/ComplianceAsCode/content/releases"
        rm -rf "$work"
        exit 1
    fi

    # Same release as the zip: catches a broken or cut-off download, not a
    # release that was replaced on GitHub.
    local want="" got=""
    read -r want _ < "${work}/sha512" || true
    got=$(sha512sum "$tmp_zip" | cut -d' ' -f1)
    if [[ ! "$want" =~ ^[0-9a-f]{128}$ || "$got" != "$want" ]]; then
        log_error "Checksum mismatch on SSG v${ssg_ver} — nothing was installed."
        rm -rf "$work"
        exit 1
    fi

    # Only the one file: unpacked, the release is 2.7 GB, more than a /tmp in
    # RAM has on a small machine (the default since Debian 13).
    log_info "Extracting ${xml_filename}..."
    local xml_src="${work}/${xml_filename}" rc=0
    python3 -I - "$tmp_zip" "scap-security-guide-${ssg_ver}/${xml_filename}" "$xml_src" <<'PYEOF' || rc=$?
import shutil, sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    if sys.argv[2] not in z.namelist():
        sys.exit(3)
    with z.open(sys.argv[2]) as src, open(sys.argv[3], 'wb') as dst:
        shutil.copyfileobj(src, dst)
PYEOF
    if [[ $rc -eq 3 ]]; then
        log_error "Expected file not in archive: ${xml_filename}"
        log_warn "This distro may not be supported in SSG v${ssg_ver} yet."
    elif [[ $rc -ne 0 ]]; then
        log_error "Failed to extract archive."
    fi
    if [[ $rc -ne 0 ]]; then rm -rf "$work"; exit 1; fi

    mkdir -p "$dest_dir"
    cp "$xml_src" "$dest_dir/"
    rm -rf "$work"
    log_info "SCAP content installed: ${dest_dir}/${xml_filename}"
}

# Install Lynis. strict=true (--install-lynis): failure exits non-zero.
# strict=false (--install): warn and continue — Lynis is a second-opinion
# layer; its absence must not fail the core OpenSCAP setup.
install_lynis_pkg() {
    local strict="${1:-false}"

    if command -v lynis &>/dev/null; then
        log_info "Lynis already installed."
        return 0
    fi

    # RHEL family keeps lynis in EPEL, which is a third-party repo — adding it
    # changes the package source for the whole system, so it stays opt-in.
    if [[ "$WITH_EPEL" == true && ( "$PKG_MANAGER" == "dnf" || "$PKG_MANAGER" == "yum" ) ]]; then
        if ! rpm -q epel-release &>/dev/null; then
            log_info "Enabling EPEL (--with-epel)..."
            "$PKG_MANAGER" install -y epel-release || log_warn "EPEL could not be enabled."
        fi
    fi

    log_info "Installing Lynis (${LYNIS_PKG})..."
    local rc=0
    # shellcheck disable=SC2086
    case "$PKG_MANAGER" in
        apt-get) apt-get install -y $LYNIS_PKG || rc=$? ;;
        dnf|yum) "$PKG_MANAGER" install -y $LYNIS_PKG || rc=$? ;;
        zypper)  zypper install -y $LYNIS_PKG || rc=$? ;;
    esac

    if [[ $rc -ne 0 ]]; then
        if [[ "$PKG_MANAGER" == @(dnf|yum) && "$DISTRO_ID" != amzn ]]; then
            echo -e "  Hint: Lynis lives in ${BOLD}EPEL${NC} — enable it first:"
            echo -e "        ${BOLD}${PKG_MANAGER} install -y epel-release${NC}"
            echo -e "  Or let hardenix do it: ${BOLD}sudo ${SELF_CMD} --install --with-epel${NC}"
        fi
        if [[ "$strict" == "true" ]]; then
            log_error "Lynis installation failed."
            exit 1
        fi
        log_warn "Lynis could not be installed — skipping (compliance/CVE features unaffected)."
        echo -e "  Retry later with: ${BOLD}sudo ${SELF_CMD} --install-lynis${NC}"
        return 0
    fi
    log_info "Lynis ready."
}

# Ask apt: it reads both source formats (one-line and deb822), but only knows a
# component once its lists are downloaded.
has_universe() {
    local components
    components=$(apt-get indextargets --format '$(COMPONENT)') || return 1
    grep -qx universe <<<"$components"
}

run_install_deps() {
    local component="${1:-all}"    # all | openscap | lynis

    case "$component" in
        all)      log_section "Installing Dependencies (OpenSCAP + Lynis)" ;;
        openscap) log_section "Installing OpenSCAP Dependencies" ;;
        lynis)    log_section "Installing Lynis" ;;
    esac

    # Derive package manager from distro before parse_conf (python3-yaml not yet installed)
    local pm py_pkg
    case "$DISTRO_ID" in
        ubuntu|debian)
            pm="apt-get"; py_pkg="python3-yaml" ;;
        rhel|centos|rocky|almalinux|amzn)
            pm="dnf"; py_pkg="python3-pyyaml" ;;
        opensuse*|sles)
            pm="zypper"; py_pkg="python3-PyYAML" ;;
        *)
            log_error "Unsupported distro for automatic installation: $DISTRO_ID"
            exit 1 ;;
    esac
    pkg_lock_check "$pm" true

    # Update package lists for apt systems
    if [[ "$pm" == "apt-get" ]]; then
        log_info "Updating package lists..."
        apt-get update -q
    fi

    # Ubuntu: openscap is in universe.
    if [[ "$DISTRO_ID" == "ubuntu" ]] && ! has_universe; then
        log_info "Enabling universe repository..."
        # Not on minimal images.
        command -v add-apt-repository &>/dev/null || apt-get install -y software-properties-common
        add-apt-repository -y universe
        apt-get update -q
        # 24.04 can say "Adding component(s)", exit 0 and leave ubuntu.sources as it was.
        if ! has_universe; then
            log_error "The universe repository is still off, and OpenSCAP is in it."
            echo -e "  Add ${BOLD}universe${NC} to the Components lines in /etc/apt/sources.list.d/ubuntu.sources, then run this again."
            exit 1
        fi
    fi

    # Install python3-yaml so parse_conf can run
    log_info "Installing python3-yaml..."
    case "$pm" in
        apt-get) apt-get install -y "$py_pkg" ;;
        # python3: EL8 has only platform-python until it is asked for.
        dnf)     dnf install -y python3 "$py_pkg" ;;
        # python3: PyYAML alone brings only python3.13, without the python3 command.
        zypper)  zypper install -y python3 "$py_pkg" ;;
    esac

    # Parse the profile to get PKG_MANAGER, OSCAP_PKG, SSG_PKG, XML_PATH, LYNIS_PKG
    parse_conf

    if [[ "$component" != "lynis" ]]; then
        # Install openscap
        log_info "Installing OpenSCAP (${OSCAP_PKG})..."
        # shellcheck disable=SC2086
        case "$PKG_MANAGER" in
            apt-get) apt-get install -y $OSCAP_PKG ;;
            dnf)     dnf install -y $OSCAP_PKG ;;
            zypper)  zypper install -y $OSCAP_PKG ;;
        esac

        # At its first scan oscap creates an empty rpm database: Debian 12 in ~/.rpmdb,
        # the default there, Ubuntu 24.04 in /var/lib/rpm. Do it here: a scan must not write.
        if [[ "$PKG_MANAGER" == "apt-get" ]] && command -v rpm &>/dev/null; then
            { rpm --initdb && rpm --dbpath /var/lib/rpm --initdb; } \
                || log_warn "No rpm database: the first scan will create an empty one."
        fi

        # Install SSG packages from distro repo (best-effort)
        if [[ -n "$SSG_PKG" ]]; then
            log_info "Installing SCAP Security Guide (${SSG_PKG})..."
            # shellcheck disable=SC2086
            case "$PKG_MANAGER" in
                apt-get) apt-get install -y $SSG_PKG 2>/dev/null \
                    || log_warn "Some SSG packages not in distro repo — will try GitHub." ;;
                dnf)    dnf install -y $SSG_PKG ;;
                zypper) zypper install -y $SSG_PKG ;;
            esac
        fi

        # If XML content is still missing, download from GitHub
        if [[ -n "$XML_PATH" && ! -f "$XML_PATH" ]]; then
            log_warn "SCAP content not found: $XML_PATH"
            install_ssg_from_github
        else
            log_info "SCAP content: $XML_PATH"
        fi

        local ver; ver=$(oscap --version 2>&1 | awk 'NR==1{print $NF}')
        log_info "oscap ${ver} — ready"
    fi

    if [[ "$component" != "openscap" ]]; then
        local strict="false"
        [[ "$component" == "lynis" ]] && strict="true"
        install_lynis_pkg "$strict"
    fi

    echo ""
    log_info "All requested components installed."
    if [[ "$component" != "lynis" ]]; then
        echo -e "  Next: ${BOLD}sudo ${SELF_CMD} --scan${NC}"
    fi
}

# ── Scan ──────────────────────────────────────────────────────────────────────

run_scan() {
    log_section "Running Compliance Scan"

    mkdir -p "$REPORT_DIR"
    local ts; ts=$(date +%Y%m%d_%H%M%S)
    local arf_file="${REPORT_DIR}/scan_${ts}.arf"

    log_detail "Profile : $ACTIVE_PROFILE_ID"
    log_detail "Content : $XML_PATH"
    log_detail "Reports : $REPORT_DIR"
    log_gap

    local scan_pid err_log="${REPORT_DIR}/scan_${ts}.err"
    oscap_eval "$arf_file" >"$err_log" 2>&1 &
    scan_pid=$!
    _spin "$scan_pid" "Scanning system..."
    local rc=0
    wait "$scan_pid" 2>/dev/null || rc=$?
    oscap_check "$rc" "Compliance scan" "" "$err_log"

    if [[ ! -f "$arf_file" ]]; then
        log_error "Scan produced no output."
        if [[ -s "$err_log" ]]; then
            echo ""
            strip_ctl <"$err_log" | sed 's/^/  /'
        fi
        exit 1
    fi
    rm -f "$err_log"

    case "$REPORT_FORMAT" in
        html) generate_html_report "$arf_file" "${REPORT_DIR}/scan_${ts}.html" ;;
        json) generate_json_report "$arf_file" "${REPORT_DIR}/scan_${ts}.json" ;;
        both)
            generate_html_report "$arf_file" "${REPORT_DIR}/scan_${ts}.html"
            generate_json_report "$arf_file" "${REPORT_DIR}/scan_${ts}.json"
            ;;
    esac

    # In combined mode the posture box carries the findings — printing them here
    # too would defeat the point. Standalone, trim the listing to the screen.
    if [[ "$COMBINED_SCAN" != true ]]; then
        local h budget=0
        h=$(term_height)
        if [[ "$h" -gt 0 ]]; then
            # 26 = measured fixed overhead (banner, detection, section, info
            # lines, the "+N more" line, the totals line and the summary box).
            # Below ~30 rows the budget floors at 3 and the output runs a little
            # long — by design: what overflows is the header, and the findings
            # plus the score box are last, so they are what stays on screen.
            budget=$(( h - 26 ))
            if [[ "$budget" -lt 3 ]]; then budget=3; fi
        fi
        print_failing_rules "$arf_file" "$budget"
        echo ""
    fi
    print_scan_summary "$arf_file"

    # Point at a file that was actually written for the chosen --format.
    case "$REPORT_FORMAT" in
        json) stat_put compliance_report "${REPORT_DIR}/scan_${ts}.json" ;;
        *)    stat_put compliance_report "${REPORT_DIR}/scan_${ts}.html" ;;
    esac
    LAST_SCAN_ARF="$arf_file"
    prune_reports scan
    # --min-score gate — deferred during the combined --scan so the Lynis and
    # CVE layers still run; run_scan_full enforces it at the very end.
    [[ "$DEFER_MIN_SCORE" == true ]] || enforce_min_score "$arf_file"
}

# ── CVE / Vulnerability Scan (OVAL) ─────────────────────────────────────────────

# Download the vendor OVAL feed to $2, decompressing .bz2/.gz. Cached for 1 day.
download_oval_feed() {
    local url="$1" out="$2"
    mkdir -p "$(dirname "$out")"

    # Reuse a fresh cached copy (< 24h old) to avoid re-downloading every run.
    # --refresh-feed skips the cache: vendors publish advisories daily, so a
    # cached feed can be up to a day behind the CVEs it is supposed to report.
    if [[ "$REFRESH_FEED" != true ]] \
       && [[ -f "$out" ]] && [[ -n "$(find "$out" -mtime -1 2>/dev/null)" ]]; then
        log_detail "Using cached OVAL feed ($(date -r "$out" '+%Y-%m-%d %H:%M')) — --refresh-feed to re-download"
        return 0
    fi

    local tmp; tmp="${out}.download"
    log_info "Downloading OVAL feed..."
    if command -v curl &>/dev/null; then
        curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 "$url" -o "$tmp" || { log_error "Feed download failed: $url"; return 1; }
    else
        https_get "$url" "$tmp" || { log_error "Feed download failed: $url"; return 1; }
    fi

    # Decompress via python3 (guaranteed dependency) — no bzip2/gzip binaries needed.
    case "$url" in
        *.bz2|*.gz)
            local mod="bz2"; [[ "$url" == *.gz ]] && mod="gzip"
            # Decompress beside the target and rename: a half-written feed must
            # never be picked up as a "fresh" cache on the next run.
            if ! python3 - "$tmp" "${out}.part" "$mod" <<'PYEOF'
import sys, bz2, gzip, shutil
src, dst, mod = sys.argv[1], sys.argv[2], sys.argv[3]
op = bz2.open if mod == "bz2" else gzip.open
with op(src, "rb") as fi, open(dst, "wb") as fo:
    shutil.copyfileobj(fi, fo, 1 << 20)
PYEOF
            then
                rm -f "$tmp" "${out}.part"
                log_error "Failed to decompress feed (corrupt download?)"; return 1
            fi
            mv "${out}.part" "$out" || { log_error "Could not write the feed: $out"; return 1; }
            rm -f "$tmp"
            ;;
        *) mv "$tmp" "$out" || { log_error "Could not write the feed: $out"; return 1; } ;;
    esac
    log_info "Feed ready: $out"
}

# Summarize OVAL results: count vulnerable definitions, group by severity,
# joining results (true/false) with the feed metadata (severity + CVE refs).
print_cve_summary() {
    local results="$1" feed="$2" budget="${3:-0}"
    command -v python3 &>/dev/null || return 0

    python3 - "$results" "$feed" "$budget" "$POSTURE_STATS" "$COMBINED_SCAN" "$FAIL_ON" <<'PYEOF'
import sys, re
import xml.etree.ElementTree as ET

results_f, feed_f = sys.argv[1], sys.argv[2]
budget    = int(sys.argv[3]) if len(sys.argv) > 3 else 0
stats_f   = sys.argv[4] if len(sys.argv) > 4 else ''
combined  = (len(sys.argv) > 5 and sys.argv[5] == 'true')
gate      = len(sys.argv) > 6 and sys.argv[6] != ''
G='\033[0;32m'; R='\033[0;31m'; Y='\033[1;33m'; C='\033[0;36m'; B='\033[1m'; NC='\033[0m'

def lname(t): return t.rsplit('}', 1)[-1]
CTL = re.compile(r'[\x00-\x1f\x7f-\x9f]')
def clean(s): return CTL.sub('', s)

# 1) definition_ids that evaluated TRUE (i.e. system is vulnerable)
vuln = set()
matched = {}                   # definition id -> installed packages (eval_suse_oval only)
evaluated, unsure = 0, set()   # unsure: oscap could not decide (--fail-on only)
for ev, el in ET.iterparse(results_f, ('end',)):
    if lname(el.tag) == 'definition' and el.get('result') == 'true':
        vuln.add(el.get('definition_id') or el.get('id'))
        matched[el.get('definition_id')] = clean(el.get('packages') or '').split()
    if lname(el.tag) == 'definition' and el.get('result'):
        evaluated += 1
        if el.get('result') in ('error', 'unknown', 'not evaluated'):
            unsure.add(el.get('definition_id') or el.get('id'))
    if lname(el.tag) == 'definition':
        el.clear()

# 2) walk the feed; collect per-CVE severity + the advisory (USN) that fixes it.
# Output is CVE-centric — that's the identifier everyone searches by; the USN is
# shown only as the reference that ships the fix.
rank = {'Critical':0,'High':1,'Medium':2,'Low':3,'Negligible':4,'Untriaged':5,'':6}
def rk(s): return rank.get(s, 9)

cve_map = {}     # CVE-id -> [severity, fixing USN title]
adv_rows = []    # (worst severity, CVE count, title) per advisory (class="patch")
pkg_of = {}      # definition title -> affected (source) package
no_cve = []      # severity of each advisory that names no CVE
prio_of = {}     # vendor priority of the CVEs whose CVSS severity is "none" (0.0)
undecided = 0
for ev, el in ET.iterparse(feed_f, ('end',)):
    if lname(el.tag) != 'definition':
        continue
    if el.get('id') in unsure and el.get('class') in ('patch', 'vulnerability'):
        undecided += 1
    # Ubuntu/Debian DSA defs are class="patch", Debian/SUSE per-CVE defs are
    # class="vulnerability"; skip the 'inventory' (is-OS-installed) def.
    if el.get('id') in vuln and el.get('class') in ('patch', 'vulnerability'):
        title, adv_sev, found, refs = '', 'Untriaged', [], []
        for sub in el.iter():
            ln = lname(sub.tag)
            if ln == 'title' and sub.text and not title: title = clean(sub.text.strip())
            elif ln == 'product' and sub.text and title not in pkg_of:   # Debian
                pkg_of[title] = clean(sub.text.strip())
            elif ln == 'criterion' and title not in pkg_of:              # Ubuntu
                # Kernel USNs test the *running* kernel across many flavours.
                c = sub.get('comment') or ''
                m = re.match(r'(\S+) source package in', c)
                if m: pkg_of[title] = clean(m.group(1))
                elif c.startswith('Is kernel '): pkg_of[title] = 'kernel'
                elif c.startswith('Is livepatch '): pkg_of[title] = 'livepatch'
            elif ln == 'severity' and sub.text: adv_sev = clean(sub.text.strip()).title()
            elif ln == 'cve' and sub.text:
                m = re.search(r'CVE-\d{4}-\d+', sub.text)
                if m:
                    sev = clean(sub.get('cvss_severity') or sub.get('priority') or '').title()
                    if sev == 'None': prio_of[m.group()] = clean(sub.get('priority') or '').title()
                    found.append((m.group(), sev))
            elif ln == 'reference' and sub.get('source') == 'CVE':
                m = re.search(r'CVE-\d{4}-\d+', sub.get('ref_id') or '')
                if m: refs.append((m.group(), ''))
        # SUSE: one CVE can match many packages built from one source; the shortest
        # name is the closest to it. The results file has them all.
        names = sorted(matched.get(el.get('id'), []), key=lambda n: (len(n), n))
        if names:
            pkg_of[title] = names[0] + (f' (+{len(names) - 1})' if len(names) > 1 else '')
        # Debian has no <cve> elements — the CVE only appears as a reference.
        worst, ids = '', set()
        for cid, sev in (found or refs):
            s = sev or adv_sev
            s = {'Important': 'High', 'Moderate': 'Medium'}.get(s, s)  # SUSE scale
            ids.add(cid)
            if not worst or rk(s) < rk(worst): worst = s
            # keep the most severe rating + first USN seen for each CVE
            if cid not in cve_map or rk(s) < rk(cve_map[cid][0]):
                cve_map[cid] = [s, title]
        if not ids:
            no_cve.append({'Important': 'High', 'Moderate': 'Medium'}.get(adv_sev, adv_sev))
        if el.get('class') == 'patch':
            adv_rows.append((worst or adv_sev, len(ids), title))
    el.clear()

# SUSE publishes per-CVE definitions only: the number of advisories is unknown, not 0.
count_advs = bool(adv_rows) or not cve_map

sev_count = {}
for _, (s, _t) in cve_map.items():
    sev_count[s] = sev_count.get(s, 0) + 1

# CVE list first (worst severity first), then the summary box at the bottom —
# same layout as --scan (findings on top, score box last).
items = sorted(cve_map.items(), key=lambda kv: (rk(kv[1][0]), kv[0]))

if stats_f:
    with open(stats_f, 'a') as sf:
        sf.write(f"cve_total={len(cve_map)}\n")
        if count_advs: sf.write(f"cve_advisories={len(adv_rows)}\n")
        for key, label in (('cve_critical','Critical'), ('cve_high','High'),
                           ('cve_medium','Medium'), ('cve_low','Low')):
            sf.write(f"{key}={sev_count.get(label, 0)}\n")
        if gate and evaluated and not undecided:
            sevs = [prio_of.get(c, s) if s == 'None' else s for c, (s, _t) in cve_map.items()] + no_cve
            n = [sevs.count(s) for s in ('Critical', 'High', 'Medium', 'Low')]
            # Negligible is a rating, just below every threshold.
            n.append(len(sevs) - sum(n) - sevs.count('Negligible'))
            sf.write('cve_gate=' + ' '.join(map(str, n)) + '\n')
if gate and undecided:
    print(f"  oscap could not evaluate {undecided} advisory definition(s).", file=sys.stderr)

LIMIT = budget if budget else len(items)

# One kernel advisory can carry 1000+ CVEs and push every other package off the
# CVE list, so show the advisories first: one line per package to update.
if adv_rows and not combined:
    adv_rows.sort(key=lambda r: (rk(r[0]), -r[1], r[2]))
    ADV = len(adv_rows) if not budget else min(len(adv_rows), 10, max(3, LIMIT // 2))
    print(f"\n  {B}Fixing advisories (worst first):{NC}")
    for s, n, t in adv_rows[:ADV]:
        col = R if s in ('Critical','High') else (Y if s == 'Medium' else NC)
        print(f"    {col}{(s or 'Unknown'):<9}{NC} {n:>5} CVE  {t[:60]}")
    if len(adv_rows) > ADV:
        print(f"    … (+{len(adv_rows) - ADV} more advisories)")
    if budget:
        LIMIT = max(3, LIMIT - ADV - 3)

if items and not combined:
    print(f"\n  {B}Vulnerable CVEs:{NC}")
    for cid, (s, t) in items[:LIMIT]:
        col = R if s in ('Critical','High') else (Y if s == 'Medium' else NC)
        u = re.search(r'(USN|LSN|DSA|DLA)-[0-9-]+', t or '')
        # The package makes clear whose CVE it is — a bare CVE id looked up on
        # the web often lands on another vendor's page.
        print(f"    {col}{(s or 'Unknown'):<9}{NC} {cid:<18} {(u.group() if u else ''):<12} {pkg_of.get(t, '')}")
    if len(items) > LIMIT:
        print(f"    … (+{len(items) - LIMIT} more — full list in the report)")

if combined:
    sys.exit(0)

parts = []
for s in sorted(sev_count, key=rk):
    n = sev_count[s]
    if not n: continue
    col = R if s in ('Critical','High') else (Y if s == 'Medium' else NC)
    parts.append(f"{col}{n} {s or 'Unknown'}{NC}")
print()
if parts:
    print("  " + "  ·  ".join(parts))
print(f"  {B}┌─ CVE Scan Summary {'─'*27}┐{NC}")
print(f"  │  {'Vulnerable CVEs':<21} : {len(cve_map):<20}│")
if count_advs: print(f"  │  {'Fixing advisories':<21} : {len(adv_rows):<20}│")
print(f"  {B}└{'─'*46}┘{NC}")
PYEOF
}

# Parse `dnf updateinfo list cves --security` output into the CVE-centric summary. Advisories are counted from <advisories>: dnf4's CVE list
# prints an advisory's references (Rocky: RLSA and RHSA, Amazon: CVEs only), not its name.
# print_cve_summary_dnf <report> <advisories> [budget]
print_cve_summary_dnf() {
    local f="$1" budget="${3:-0}"
    command -v python3 &>/dev/null || { strip_ctl <"$f"; return 0; }
    python3 - "$f" "$budget" "$POSTURE_STATS" "$COMBINED_SCAN" "$FAIL_ON" "$2" <<'PYEOF'
import sys, re
f = sys.argv[1]
budget   = int(sys.argv[2]) if len(sys.argv) > 2 else 0
stats_f  = sys.argv[3] if len(sys.argv) > 3 else ''
combined = (len(sys.argv) > 4 and sys.argv[4] == 'true')
gate     = len(sys.argv) > 5 and sys.argv[5] != ''
R='\033[0;31m'; Y='\033[1;33m'; NC='\033[0m'; B='\033[1m'
rank = {'Critical':0,'Important':1,'Moderate':2,'Low':3,'':4}
cve_map = {}; pkgs_of = {}
with open(sys.argv[6], encoding='utf-8', errors='replace') as fh:
    rows = [line.split() for line in fh]
advs = {p[0] for p in rows if len(p) > 1 and not p[0].startswith('CVE-')}
for line in open(f, encoding='utf-8', errors='replace'):
    p = [re.sub(r'[\x00-\x1f\x7f-\x9f]', '', w) for w in line.split()]
    if len(p) < 2: continue
    ident, sev = p[0], p[1].split('/')[0]
    if sev == 'Medium': sev = 'Moderate'      # Amazon Linux
    if ident.startswith('CVE-'):
        if ident not in cve_map or rank.get(sev,9) < rank.get(cve_map[ident],9):
            cve_map[ident] = sev
        if len(p) > 2:         # name-[epoch:]version-release.arch
            pkgs_of.setdefault(ident, set()).add(p[2].rsplit('-', 2)[0])
sev_count = {}
for _, s in cve_map.items(): sev_count[s] = sev_count.get(s,0)+1
# CVE list first, then the summary box at the bottom — same layout as --scan.
items = sorted(cve_map.items(), key=lambda kv: (rank.get(kv[1],9), kv[0]))

if stats_f:
    with open(stats_f, 'a') as sf:
        sf.write(f"cve_total={len(cve_map)}\n")
        sf.write(f"cve_advisories={len(advs)}\n")
        # dnf errata severities map onto the same four buckets the box prints.
        for key, label in (('cve_critical','Critical'), ('cve_high','Important'),
                           ('cve_medium','Moderate'), ('cve_low','Low')):
            sf.write(f"{key}={sev_count.get(label, 0)}\n")
        if gate:
            rated = list(cve_map.values())
            n = [rated.count(s) for s in ('Critical', 'Important', 'Moderate', 'Low')]
            sf.write('cve_gate=' + ' '.join(map(str, n + [len(rated) - sum(n)])) + '\n')

LIMIT = budget if budget else len(items)
if items and not combined:
    print(f"\n  {B}Vulnerable CVEs:{NC}")
    for c, s in items[:LIMIT]:
        col = R if s in ('Critical','Important') else (Y if s == 'Moderate' else NC)
        names = sorted(pkgs_of.get(c, []), key=lambda n: (len(n), n))
        more = f' (+{len(names) - 1})' if len(names) > 1 else ''
        print(f"    {col}{(s or 'Unknown'):<10}{NC} {c:<18} {names[0] if names else '?'}{more}")
    if len(items) > LIMIT:
        print(f"    … (+{len(items)-LIMIT} more — see the report file)")

if combined:
    sys.exit(0)

parts = []
for s in sorted(sev_count, key=lambda x: rank.get(x,9)):
    n = sev_count[s]
    col = R if s in ('Critical','Important') else (Y if s == 'Moderate' else NC)
    parts.append(f"{col}{n} {s or 'Unknown'}{NC}")
print()
if parts: print("  " + "  ·  ".join(parts))
print(f"  {B}┌─ CVE Scan Summary {'─'*27}┐{NC}")
print(f"  │  {'Vulnerable CVEs':<21} : {len(cve_map):<20}│")
print(f"  │  {'Fixing advisories':<21} : {len(advs):<20}│")
print(f"  {B}└{'─'*46}┘{NC}")
PYEOF
}

is_dnf5() { [[ "$(readlink -f "$(command -v "$1")")" == */dnf5 ]]; }

# RHEL family (dnf/yum): use native updateinfo errata. OVAL is inaccurate on
# RHEL *rebuilds* (Rocky/Alma) because Red Hat's feed gates on redhat-release
# and version strings differ — it massively over-reports.
scan_cve_dnf() {
    local pm="$PKG_MANAGER"; [[ "$pm" == "yum" ]] || pm="dnf"
    mkdir -p "$REPORT_DIR"
    local ts; ts=$(date +%Y%m%d_%H%M%S)
    local report="${REPORT_DIR}/cve_${ts}.txt"

    log_detail "Source : ${pm} updateinfo (vendor errata)"
    log_gap
    ensure_tmpdir || exit 1
    # dnf translates the severity words. Where skip_if_unavailable is on (Amazon
    # Linux) it drops an unreachable repo in silence: that would read as "0 CVEs".
    local cmd=(env LC_ALL=C "$pm" '--setopt=*.skip_if_unavailable=False')
    local pid rc=0 advs="${TMP_DIR}/advisories.txt"
    cmd+=("${DNF_SEC_OPTS[@]}" -q updateinfo)
    {
        "${cmd[@]}" list cves --security >"$report" && "${cmd[@]}" list --security >"$advs"
    } 2>/dev/null &
    pid=$!
    _spin "$pid" "Querying security advisories..."
    wait "$pid" 2>/dev/null || rc=$?

    # A failed query leaves an empty report, which would read as "0 CVEs".
    if [[ $rc -ne 0 ]]; then
        log_error "${pm} updateinfo failed (exit $rc) — repo metadata unreachable?"
        exit 1
    fi
    log_detail "Report : $report"
    stat_put cve_report "$report"
    prune_reports cve
    print_cve_summary_dnf "$report" "$advs" "$(cve_list_budget)"
    warn_third_party third_party_packages_rpm
}

# Debian/Ubuntu (and SUSE): evaluate the vendor OVAL feed with oscap.
# eval_debian_oval <results> <feed> — Debian's feed names source packages ("expat"),
# oscap looks for an installed package of that name ("libexpat1") and calls the rest
# not vulnerable: 0 CVEs with updates pending (measured 2026-12-30). So compare source
# versions here and write the verdicts in the shape print_cve_summary() reads.
eval_debian_oval() {
    python3 - "$1" "$2" <<'PYEOF'
import os, re, subprocess, sys
import xml.etree.ElementTree as ET
from functools import lru_cache
from xml.sax.saxutils import quoteattr

fmt = '${db:Status-Status}\t${source:Package}\t${source:Version}\t${Package}\t${Version}\n'
out = subprocess.run(['dpkg-query', '-W', '-f', fmt], capture_output=True, text=True, check=True).stdout
have = {}
for line in out.splitlines():
    status, src, sver, pkg, ver = line.split('\t')
    if status in ('not-installed', 'config-files'):
        continue
    if src.startswith('linux-signed-'):    # kernel images: what counts is the running one
        if pkg != 'linux-image-' + os.uname().release:
            continue
        src, sver = 'linux', ver
    have.setdefault(src, set()).add(sver)

@lru_cache(None)
def older(a, b):
    rc = subprocess.run(['dpkg', '--compare-versions', a, 'lt', b], stderr=subprocess.DEVNULL).returncode
    if rc not in (0, 1):
        sys.exit(f'  dpkg cannot compare {a!r} with {b!r}')
    return rc == 0

known = 0
with open(sys.argv[1], 'w') as res:
    res.write('<results>\n')
    for _, el in ET.iterparse(sys.argv[2]):
        if el.tag.rsplit('}', 1)[-1] != 'definition':
            continue
        verdict = 'unknown'
        for c in el.iter():
            m = re.fullmatch(r'(\S+) DPKG is earlier than (\S+)', c.get('comment') or '')
            if m:
                known += 1
                verdict = 'true' if any(older(v, m[2]) for v in have.get(m[1], ())) else 'false'
        res.write(f'<definition definition_id={quoteattr(el.get("id"))} result="{verdict}"/>\n')
        el.clear()
    res.write('</results>\n')
if not known or not have:
    sys.exit('  unrecognised Debian feed or package list')
PYEOF
}

# eval_suse_oval <results> <feed> — evaluated here and not by oscap, for two reasons
# (measured 2026-12-31). The feed only counts packages signed with the Leap 15 key and
# Leap 16 uses others: 0 CVEs with outdated packages installed. And oscap needs more
# than 2 GB of memory for it. Same verdicts as oscap once any signature is accepted.
eval_suse_oval() {
    python3 - "$1" "$2" <<'PYEOF'
import re, subprocess, sys
import xml.etree.ElementTree as ET
from xml.sax.saxutils import quoteattr

def lname(e): return e.tag.rsplit('}', 1)[-1]
def bad(what): sys.exit(f'  unknown content in the SUSE feed: {what!r}'[:200])

fmt = '%{NAME}\t%{EPOCHNUM}:%{VERSION}-%{RELEASE}\t%{VERSION}\t%{ARCH}\n'
have = {}
for line in subprocess.run(['rpm', '-qa', '--qf', fmt], capture_output=True, text=True, check=True).stdout.splitlines():
    name, evr, ver, arch = line.split('\t')
    have.setdefault(name, []).append((evr, ver, arch))

names, states, tests = {}, {}, {}
for _, el in ET.iterparse(sys.argv[2]):
    tag = lname(el)
    if tag == 'rpminfo_object':
        names[el.get('id')] = el[0].text
    elif tag == 'rpminfo_state':
        states[el.get('id')] = [(lname(c), c.get('operation'), c.text) for c in el]
    elif tag == 'rpminfo_test':
        ref = {lname(c): c for c in el}
        tests[el.get('id')] = (el.get('check'), ref['object'].get('object_ref'), ref['state'].get('state_ref'))
    elif tag != 'definition':
        continue
    el.clear()

# The tests that name a vulnerable package, unlike the release and signature ones.
pkg_of = {t: names[o] for t, (check, o, s) in tests.items()
          if check != 'none satisfy' and any(kind == 'evr' for kind, _, _ in states[s])}
# A test on a package that is not installed is false. Compare versions for the rest.
tests = {t: (check, have[names[o]], states[s]) for t, (check, o, s) in tests.items() if names[o] in have}
pairs = sorted({(evr, val) for _, pkgs, st in tests.values() for kind, _, val in st if kind == 'evr' for evr, _, _ in pkgs})
order = {}
for i in range(0, len(pairs), 500):
    part = pairs[i:i + 500]
    for v in (v for p in part for v in p):     # it goes into an rpm macro, as root
        if not re.fullmatch(r'[A-Za-z0-9.+~^:_-]+', v): bad(v)
    lua = ''.join(f'print(rpm.vercmp("{a}","{b}").." ")' for a, b in part)
    out = subprocess.run(['rpm', '--eval', '%{lua:' + lua + '}'], capture_output=True, text=True, check=True).stdout.split()
    if len(out) != len(part): sys.exit('  rpm could not compare the versions')
    order.update(zip(part, map(int, out)))

def holds(pkg, kind, op, val):
    evr, ver, arch = pkg
    if kind == 'signature_keyid': return True
    if (kind, op) == ('version', 'equals'): return ver == val
    if (kind, op) == ('arch', 'pattern match'): return re.search(val, arch) is not None
    if kind == 'evr' and op == 'less than': return order[evr, val] < 0
    if kind == 'evr' and op == 'equals': return order[evr, val] == 0
    if kind == 'evr' and op == 'greater than or equal': return order[evr, val] >= 0
    bad(f'{kind} {op}')

truth = {}
for t, (check, pkgs, st) in tests.items():
    hits = [all(holds(p, *c) for c in st) for p in pkgs]
    if check == 'all': truth[t] = all(hits)
    elif check == 'at least one': truth[t] = any(hits)
    elif check == 'none satisfy': truth[t] = not any(hits)
    else: bad(check)

def met(el):
    tag, op = lname(el), el.get('operator', 'AND')
    if el.get('negate') in ('true', '1'): bad('negate')
    if tag == 'criterion': return truth.get(el.get('test_ref'), False)
    if tag != 'criteria' or op not in ('AND', 'OR'): bad(f'{tag} {op}')
    return (all if op == 'AND' else any)([met(c) for c in el])

def matched(el):
    if not met(el): return set()
    if lname(el) == 'criterion': return {pkg_of[t] for t in [el.get('test_ref')] if t in pkg_of}
    return set().union(*map(matched, el))

known = 0
with open(sys.argv[1], 'w') as res:
    res.write('<results>\n')
    for _, el in ET.iterparse(sys.argv[2]):
        if lname(el) != 'definition':
            continue
        # No criteria: software Leap does not ship, nothing to compare.
        top = [c for c in el if lname(c) == 'criteria']
        verdict = 'not applicable' if not top else 'true' if met(top[0]) else 'false'
        known += bool(top)
        pkgs = ' '.join(sorted(matched(top[0]))) if verdict == 'true' else ''
        res.write(f'<definition definition_id={quoteattr(el.get("id"))} result="{verdict}" packages={quoteattr(pkgs)}/>\n')
        el.clear()
    res.write('</results>\n')
# Every definition also asks for the right release: no such test, wrong feed.
if not known or not any(truth.get(t) for t, (_, _, st) in tests.items() if st[0][0] == 'version'):
    sys.exit('  the SUSE feed is empty or for another release')
PYEOF
}

scan_cve_oval() {
    if [[ -z "$OVAL_URL" ]]; then
        log_error "CVE scan unavailable: no OVAL feed configured for ${DISTRO_PRETTY}."
        echo "  Set ${BOLD}scap.oval_url${NC} in the profile .yml to enable --scan-cve."
        exit 1
    fi
    if ! command -v oscap &>/dev/null; then
        log_error "oscap not found — run ${BOLD}--install${NC} first."
        exit 1
    fi

    mkdir -p "$REPORT_DIR"
    local ts; ts=$(date +%Y%m%d_%H%M%S)
    local feed; feed="${REPORT_DIR}/oval-feed/$(basename "${OVAL_URL%.bz2}")"
    feed="${feed%.gz}"

    log_detail "Feed URL : $OVAL_URL"
    download_oval_feed "$OVAL_URL" "$feed" || exit 1

    local results="${REPORT_DIR}/cve_${ts}.xml"
    local report="${REPORT_DIR}/cve_${ts}.html"
    log_gap

    local pid
    if [[ "$DISTRO_ID" == debian ]]; then
        report=""
        eval_debian_oval "$results" "$feed" &
    elif [[ "$PKG_MANAGER" == zypper ]]; then
        report=""
        eval_suse_oval "$results" "$feed" &
    else
        oscap_wd oval eval --results "$results" --report "$report" "$feed" >/dev/null 2>&1 &
    fi
    pid=$!
    _spin "$pid" "Evaluating CVEs against installed packages..."
    local rc=0
    wait "$pid" 2>/dev/null || rc=$?
    if [[ -z "$report" && "$rc" -ne 0 ]]; then
        rm -f "$results"
        log_error "CVE scan: the ${DISTRO_ID} feed could not be evaluated (exit ${rc})."; exit 1
    fi
    oscap_check "$rc" "CVE scan"

    [[ -f "$results" ]] || { log_error "CVE scan produced no output."; exit 1; }
    log_detail "Report : ${report:-$results}"
    prune_reports cve

    print_cve_summary "$results" "$feed" "$(cve_list_budget)"

    if [[ "$PKG_MANAGER" == "apt-get" ]]; then warn_third_party third_party_packages; fi
}

# warn_third_party <function that lists the packages>
warn_third_party() {
    local third; mapfile -t third < <("$1" | strip_ctl)
    if [[ ${#third[@]} -gt 0 ]]; then
        log_warn "${#third[@]} installed package(s) come from outside the distro archive — this CVE scan does not cover them:"
        echo "    $(printf '%s ' "${third[@]:0:12}")$([[ ${#third[@]} -gt 12 ]] && echo "… (+$(( ${#third[@]} - 12 )))" || true)"
    fi
}

# The dnf side goes by the RPM vendor: repo ids differ per distro and are lost for
# local installs. EPEL ("Fedora Project") publishes security errata, so it counts as
# covered. Some distros sign part of their own packages as a second vendor (AlmaLinux 8:
# CloudLinux, shim on Rocky 8, the SSM agent on Amazon Linux). Without a distro vendor
# to compare with, say nothing.
third_party_packages_rpm() {
    local vendor also=""
    vendor=$(rpm -qf --qf '%{VENDOR}\n' /etc/os-release 2>/dev/null | head -1) || return 0
    [[ -n "$vendor" && "$vendor" != "(none)" ]] || return 0
    case "$vendor" in
        Rocky)          also="Rocky Enterprise Software Foundation" ;;
        AlmaLinux)      also="CloudLinux" ;;
        "Amazon Linux") also="Amazon.com" ;;
    esac
    rpm -qa --qf '%{NAME}\t%{VENDOR}\n' 2>/dev/null \
        | V="$vendor" A="$also" awk -F'\t' '$1 != "gpg-pubkey" && $2 != ENVIRON["V"] && $2 != ENVIRON["A"] && $2 != "Fedora Project" { print $1 }' \
        | sort -u || true
}

# Installed packages no Ubuntu/Debian repo ships (Docker, GitLab, local .debs).
# The vendor OVAL feed knows nothing about them, so the CVE scan cannot either.
# Reads apt's own list files — no network, nothing written.
third_party_packages() {
    python3 - <<'PYEOF' 2>/dev/null || true
import glob, gzip, os, re, subprocess
L = '/var/lib/apt/lists/'
rel = {}
for f in glob.glob(L + '*InRelease') + glob.glob(L + '*_Release'):
    m = re.search(r'^Origin:\s*(.+)$', open(f, errors='replace').read(), re.M)
    rel[re.sub(r'_?(In)?Release$', '', os.path.basename(f))] = m.group(1) if m else ''
distro = set()
for f in glob.glob(L + '*_Packages') + glob.glob(L + '*_Packages.gz'):
    name = os.path.basename(f)
    pre = max((p for p in rel if name.startswith(p)), key=len, default=None)
    if pre is None or not re.match(r'(Ubuntu|Debian)', rel[pre]):
        continue
    op = gzip.open if f.endswith('.gz') else open
    with op(f, 'rt', errors='replace') as fh:
        distro.update(l[9:].strip() for l in fh if l.startswith('Package: '))
if not distro:
    raise SystemExit   # can't tell — say nothing rather than flag everything
out = subprocess.run(['dpkg-query', '-W', '-f', '${db:Status-Abbrev} ${Package}\n'],
                     capture_output=True, text=True).stdout
for line in out.splitlines():
    st, _, pkg = line.partition(' ')
    pkg = pkg.strip()
    if st.startswith('ii') and pkg not in distro:
        print(pkg)
PYEOF
}

# How many CVE rows the listing may print. 0 = unlimited (pipe, --full).
cve_list_budget() {
    local h; h=$(term_height)
    if [[ "$h" -eq 0 ]]; then echo 0; return; fi
    local b=$(( h - 18 ))            # section header + feed lines + summary box
    if [[ "$b" -lt 3 ]]; then b=3; fi
    echo "$b"
}

# CVE data is distro-specific: another distro's OVAL feed or package manager
# yields a meaningless "0 CVEs" / "up to date". parse_conf() only warns on a
# --conf mismatch; the CVE modes must refuse.
require_native_profile() {
    [[ -z "$META_DISTRO" || "$META_DISTRO" == "$DISTRO_ID" ]] && return 0
    log_error "Profile $(basename "$CONF_FILE") targets '${META_DISTRO}', this machine is '${DISTRO_ID}' — CVE results would be wrong."
    echo -e "  Use a profile whose ${BOLD}meta.distro${NC} is '${DISTRO_ID}', or drop ${BOLD}--conf${NC}." >&2
    exit 1
}

run_scan_cve() {
    log_section "CVE / Vulnerability Scan"
    require_native_profile

    case "$PKG_MANAGER" in
        dnf|yum) scan_cve_dnf ;;     # RHEL family → native errata
        *)       scan_cve_oval ;;    # apt-get / zypper → OVAL feed
    esac
    report_auto_updates
}

# Say whether the distro's automatic security updates actually run. "Enabled"
# in config is not enough: a box can be set up for unattended-upgrades and not
# have applied anything for months (seen on a live server: stamp 199 days old).
report_auto_updates() {
    local on=false last=0 lists=-1 what="" broken=""
    case "$PKG_MANAGER" in
        apt-get)
            what="unattended-upgrades"
            if [[ "$(dpkg-query -W -f='${db:Status-Abbrev}' unattended-upgrades 2>/dev/null || true)" == ii* ]]; then
                local uu
                uu=$(apt-config dump 2>/dev/null \
                     | sed -n 's/^APT::Periodic::Unattended-Upgrade "\(.*\)";$/\1/p' | tail -1)
                [[ -n "$uu" && "$uu" != "0" ]] && on=true || true
            fi
            local stamp=/var/lib/apt/periodic/unattended-upgrades-stamp
            [[ -f "$stamp" ]] && last=$(stat -c %Y "$stamp" 2>/dev/null || echo 0) || true
            # That one is written after a failed install too, and the service never
            # ends "failed". apt.systemd.daily then writes upgrade-stamp on success only.
            if [[ "$stamp" -nt /var/lib/apt/periodic/upgrade-stamp ]]; then
                broken="the last run failed or was started by hand; see: /var/log/unattended-upgrades/unattended-upgrades.log"
            elif [[ -d /run/systemd/system ]] && ! systemctl is-active -q apt-daily-upgrade.timer 2>/dev/null; then
                broken="the timer is not running; start it: systemctl enable --now apt-daily-upgrade.timer"
            fi
            # Touched by every successful `apt-get update` (15update-stamp).
            stamp=/var/lib/apt/periodic/update-success-stamp
            [[ -f "$stamp" ]] && lists=$(stat -c %Y "$stamp" 2>/dev/null || echo 0) || true
            ;;
        dnf|yum|zypper)
            what="dnf-automatic"
            local t ts apply timers=(dnf-automatic-install.timer dnf-automatic.timer)
            if [[ "$PKG_MANAGER" == zypper ]]; then
                what="no timer" timers=()
            fi
            for t in "${UPDATE_UNIT}.timer" "${timers[@]}"; do
                systemctl is-enabled -q "$t" 2>/dev/null || continue
                on=true; what="$t"
                # Only the -install timer and ours apply updates whatever automatic.conf says.
                if [[ "$t" != dnf-automatic-install.timer && "$t" != "${UPDATE_UNIT}.timer" ]]; then
                    apply=$(sed -n 's/^apply_updates\s*=\s*//p' /etc/dnf/automatic.conf 2>/dev/null | tail -1) || true
                    if [[ ! "${apply,,}" =~ ^(yes|true|1|on)[[:space:]]*$ ]]; then
                        on=false; what="$t downloads only, apply_updates = ${apply:-no}"
                    fi
                fi
                # LastTriggerUSec is a start, not a success. A reboot clears "failed".
                if systemctl is-failed -q "${t%.timer}.service" 2>/dev/null; then
                    broken="the last run failed; see: journalctl -u ${t%.timer}.service"
                elif ! systemctl is-active -q "$t" 2>/dev/null; then
                    broken="the timer is not running; start it: systemctl start $t"
                fi
                ts=$(systemctl show "$t" -p LastTriggerUSec --value 2>/dev/null || true)
                [[ -n "$ts" && "$ts" != "n/a" ]] && last=$(date -d "$ts" +%s 2>/dev/null || echo 0) || true
                break
            done
            ;;
        *) return 0 ;;
    esac

    log_gap
    if [[ "$on" != true ]]; then
        log_warn "Automatic security updates are off (${what}) — patching relies on someone running --fix-cve. Turn them on: --auto-updates on"
        return 0
    fi
    if [[ -n "$broken" ]]; then
        log_warn "Automatic security updates are enabled (${what}) but ${broken}"
        return 0
    fi
    if [[ "$last" -eq 0 ]]; then
        log_warn "Automatic security updates are enabled (${what}) but have never run."
        return 0
    fi
    local days=$(( ( $(date +%s) - last ) / 86400 ))
    local when; when=$(date -d "@$last" '+%Y-%m-%d')
    if [[ "$days" -gt 7 ]]; then
        log_warn "Automatic security updates are enabled (${what}) but last ran ${when} (${days} days ago) — they are not working."
        return 0
    fi
    # A run on stale package lists finds nothing to install and still "succeeds"
    # (seen on a VM up only minutes per boot: apt-daily.timer's 12 h random
    # delay never elapsed, lists stayed 2 months old).
    if [[ "$lists" -ge 0 ]]; then
        local ldays=$(( ( $(date +%s) - lists ) / 86400 ))
        if [[ "$lists" -eq 0 || "$ldays" -gt 7 ]]; then
            local lwhen="never"
            [[ "$lists" -gt 0 ]] && lwhen="$(date -d "@$lists" '+%Y-%m-%d') (${ldays} days ago)" || true
            log_warn "Automatic security updates ran ${when}, but the package lists were last refreshed ${lwhen} — they can only install fixes they know about."
            return 0
        fi
    fi
    log_info "Automatic security updates: on (${what}), last run ${when}."
}

# The [Service] lines that install the same updates as --fix-cve. A repo that is
# down must not hold back the others, but the run still ends as failed.
auto_update_service() {
    local pm; pm=$(command -v "$PKG_MANAGER") || return 1
    case "$PKG_MANAGER" in
        dnf|yum)
            pm+="${DNF_SEC_OPTS[*]:+ ${DNF_SEC_OPTS[*]}} --refresh --setopt=*.skip_if_unavailable"
            printf '%s\n' "ExecStart=${pm}=True upgrade -y --security" "ExecStart=${pm}=False -q makecache" ;;
        zypper)
            # 102: reboot needed. 103: zypper patched itself, the next run does the rest.
            printf '%s\n' 'Environment=ZYPP_LOCK_TIMEOUT=600' 'SuccessExitStatus=102 103' \
                "ExecStartPre=-${pm} --non-interactive refresh" \
                "ExecStart=${pm} patch -y --category security" \
                "ExecStart=${pm} --non-interactive refresh" ;;
        *) return 1 ;;
    esac
}

remove_auto_updates() {
    [[ "$PKG_MANAGER" != apt-get ]] || { rm -f "$UPDATE_APT_CONF"; return; }
    # The service is left alone: stopping it could kill a package transaction.
    systemctl disable --now "${UPDATE_UNIT}.timer" &>/dev/null || true
    rm -f "${DEADMAN_DIR}/${UPDATE_UNIT}.service" "${DEADMAN_DIR}/${UPDATE_UNIT}.timer" \
        "/var/lib/systemd/timers/stamp-${UPDATE_UNIT}.timer" || return 1
    systemctl daemon-reload 2>/dev/null || true
    systemctl reset-failed "${UPDATE_UNIT}.service" 2>/dev/null || true
}

enable_auto_updates_apt() {
    if [[ "$(dpkg-query -W -f='${db:Status-Abbrev}' unattended-upgrades 2>/dev/null || true)" != ii* ]]; then
        pkg_lock_check "$PKG_MANAGER" true
        apt-get update -qq || log_warn "Metadata refresh failed — trying the install anyway."
        DEBIAN_FRONTEND=noninteractive apt-get install -y unattended-upgrades || return 1
    fi
    # What it may install stays with the distro's 50unattended-upgrades.
    printf '%s\n' '// Written by hardenix --auto-updates on; "--auto-updates off" removes it.' \
        'APT::Periodic::Enable "1";' 'APT::Periodic::Update-Package-Lists "1";' \
        'APT::Periodic::Unattended-Upgrade "1";' > "$UPDATE_APT_CONF" || return 1
    chmod 644 "$UPDATE_APT_CONF" || return 1
    systemctl enable -q --now apt-daily.timer apt-daily-upgrade.timer
}

# Not dnf-automatic: it installs every update unless its config is edited, finds
# nothing on Amazon Linux's locked repos, and zypper has no counterpart.
enable_auto_updates_timer() {
    local service unit="${DEADMAN_DIR}/${UPDATE_UNIT}"
    service=$(auto_update_service) || return 1
    printf '%s\n' '[Unit]' 'Description=hardenix automatic security updates' \
        'Wants=network-online.target' 'After=network-online.target' \
        '' '[Service]' 'Type=oneshot' 'Nice=10' "$service" > "${unit}.service" \
        && printf '%s\n' '[Unit]' 'Description=hardenix automatic security updates timer' \
            '' '[Timer]' 'OnCalendar=*-*-* 06:00' 'RandomizedDelaySec=60min' 'Persistent=true' \
            '' '[Install]' 'WantedBy=timers.target' > "${unit}.timer" \
        && chmod 644 "${unit}.service" "${unit}.timer" \
        && systemctl daemon-reload \
        && systemctl enable -q "${UPDATE_UNIT}.timer" \
        && systemctl restart "${UPDATE_UNIT}.timer"
}

run_auto_updates() {
    log_section "Automatic Security Updates (--auto-updates ${AUTO_UPDATES})"
    require_native_profile
    lock_run

    if [[ "$AUTO_UPDATES" == off ]]; then
        confirm "Remove the automatic updates set up by hardenix?" || { log_warn "Aborted."; exit 0; }
        remove_auto_updates || { log_error "Could not remove the automatic updates."; exit 1; }
        log_info "Removed what --auto-updates on had set up. What is left:"
        report_auto_updates
        return 0
    fi

    log_warn "An update can restart the service it touches; a kernel fix still needs a reboot by you."
    confirm "Install security updates automatically every day?" || { log_warn "Aborted."; exit 0; }
    local timer="${UPDATE_UNIT}.timer" enable=enable_auto_updates_timer
    if [[ "$PKG_MANAGER" == apt-get ]]; then timer=apt-daily-upgrade.timer enable=enable_auto_updates_apt; fi
    if ! "$enable" || ! systemctl is-active -q "$timer"; then
        remove_auto_updates || true
        log_error "Could not turn on automatic security updates."
        exit 1
    fi
    log_info "Automatic security updates are on: every day."
    echo -e "  Next run : ${BOLD}systemctl list-timers ${timer}${NC}"
    echo -e "  Run now  : ${BOLD}sudo systemctl start ${timer%.timer}.service${NC}"
    echo -e "  Log      : ${BOLD}journalctl -u ${timer%.timer}.service${NC}"
    echo -e "  Remove   : ${BOLD}sudo ${SELF_CMD} --auto-updates off${NC}"
}

# ── Lynis Audit (second-opinion engine) ─────────────────────────────────────────

# Print hardening index + warnings/suggestions from a lynis-report.dat file.
print_lynis_summary() {
    local dat="$1"
    local index warns sugg
    index=$(awk -F'=' '/^hardening_index=/{print $2}' "$dat")
    warns=$(grep -c '^warning\[\]=' "$dat" || true)
    sugg=$(grep -c '^suggestion\[\]=' "$dat" || true)

    stat_put lynis_index       "${index:-?}"
    stat_put lynis_warnings    "${warns:-0}"
    stat_put lynis_suggestions "${sugg:-0}"

    [[ "$COMBINED_SCAN" == true ]] && return 0

    echo ""
    echo -e "  ┌─ Lynis Audit Summary ────────────────────────┐"
    printf  "  │  Hardening index   : %-23s │\n" "${index:-?}/100"
    printf  "  │  Warnings          : %-23s │\n" "${warns:-0}"
    printf  "  │  Suggestions       : %-23s │\n" "${sugg:-0}"
    echo -e "  └──────────────────────────────────────────────┘"

    if [[ "${warns:-0}" -gt 0 ]]; then
        echo ""
        echo -e "  ${BOLD}Warnings:${NC}"
        grep '^warning\[\]=' "$dat" | cut -d'=' -f2- \
            | strip_ctl | awk -F'|' '{printf "    • [%s] %s\n", $1, $2}'
    fi
}

# Run a full Lynis system audit and summarize the report.
run_scan_lynis() {
    log_section "Lynis Audit (second opinion)"

    if ! command -v lynis &>/dev/null; then
        log_error "lynis not found — run ${BOLD}--install-lynis${NC} first."
        exit 1
    fi

    mkdir -p "$REPORT_DIR"
    local ts; ts=$(date +%Y%m%d_%H%M%S)
    local err_log="${REPORT_DIR}/lynis_${ts}.err"

    # /var/log/lynis-report.dat survives across runs — record its mtime so a
    # failed audit can't silently re-present the previous report as current.
    local prev_mtime=0
    [[ -f "$LYNIS_REPORT_DAT" ]] && prev_mtime=$(stat -c %Y "$LYNIS_REPORT_DAT" 2>/dev/null || echo 0)

    # Lynis runs LVM tools, and those write a metadata backup to /etc/lvm if there is
    # none yet. A scan must not: point them at a throwaway copy.
    local lvm=()
    if [[ -d /etc/lvm ]] && ensure_tmpdir && cp -a /etc/lvm "${TMP_DIR}/lvm"; then
        lvm=(env "LVM_SYSTEM_DIR=${TMP_DIR}/lvm")
    fi

    local pid rc=0
    "${lvm[@]}" lynis audit system --quiet --no-colors >"$err_log" 2>&1 &
    pid=$!
    _spin "$pid" "Auditing system with Lynis..."
    wait "$pid" 2>/dev/null || rc=$?

    local new_mtime=0
    [[ -f "$LYNIS_REPORT_DAT" ]] && new_mtime=$(stat -c %Y "$LYNIS_REPORT_DAT" 2>/dev/null || echo 0)

    if [[ ! -f "$LYNIS_REPORT_DAT" || "$new_mtime" -le "$prev_mtime" ]]; then
        log_error "Lynis did not produce a fresh report (exit ${rc})."
        if [[ -s "$err_log" ]]; then
            echo ""
            tail -20 "$err_log" | strip_ctl | sed 's/^/  /'
            echo -e "  Full output: ${BOLD}${err_log}${NC}"
        fi
        exit 1
    fi
    [[ $rc -ne 0 ]] && log_warn "lynis exited non-zero (${rc}) — report was produced; see ${err_log}"
    [[ $rc -eq 0 ]] && rm -f "$err_log"

    local report_copy="${REPORT_DIR}/lynis_${ts}.dat"
    cp "$LYNIS_REPORT_DAT" "$report_copy"
    log_detail "Report : $report_copy"
    prune_reports lynis
    print_lynis_summary "$LYNIS_REPORT_DAT"
}

# ── Combined Posture Scan (--scan) ──────────────────────────────────────────────
# All read-only layers in one run: compliance (OpenSCAP) → Lynis audit → CVE scan.
# Compliance is required (core); Lynis and CVE layers are skipped with a warning
# when their tooling/feed is missing. --min-score and --fail-on are enforced last.
# Runs a scan layer in a subshell with set -e on. `( f ) || warn` would turn it off
# for everything the layer calls; that is why the warning is issued in here.
run_layer() { # <function> <warning>
    local rc=0
    set +e; ( set -e; "$1" ); rc=$?; set -e
    [[ $rc -eq 0 ]] || log_warn "$2"
}

run_scan_full() {
    DEFER_MIN_SCORE=true
    COMBINED_SCAN=true
    # On a terminal, three layers of full-width section rules and path lines cost
    # more rows than the findings do. Off a terminal (and under --full) keep the
    # verbose form so logs stay self-describing.
    if [[ "$(term_height)" -ne 0 ]]; then COMPACT=true; fi
    ensure_tmpdir
    POSTURE_STATS="${TMP_DIR}/posture.stats"
    : > "$POSTURE_STATS"

    run_scan

    # Each optional layer runs in a subshell so its `exit 1` (stale lynis report,
    # unreachable OVAL feed) degrades to a warning instead of killing the whole
    # posture scan — and, worse, silently skipping the --min-score gate below.
    # Invoked directly (--scan-lynis / --scan-cve) they still hard-fail.
    # The subshell is also why the layers report through POSTURE_STATS (a file)
    # rather than globals, which would not survive the subshell boundary.
    log_gap
    if command -v lynis &>/dev/null; then
        run_layer run_scan_lynis "Lynis layer failed — continuing (run --scan-lynis for details)."
    else
        log_warn "Lynis not installed — skipping audit layer (enable with --install-lynis)."
    fi

    log_gap
    if [[ "$PKG_MANAGER" == "dnf" || "$PKG_MANAGER" == "yum" || -n "$OVAL_URL" ]]; then
        run_layer run_scan_cve "CVE layer failed — continuing (run --scan-cve for details)."
    else
        log_warn "No OVAL feed configured (scap.oval_url) — skipping CVE layer."
    fi

    # The one screen the operator is left with. Off a terminal (pipe, redirect,
    # CI, --full) rows=0 means "list every failing rule" — a log or a report must
    # not silently lose findings just because they arrived via --scan.
    local h rows=0
    h=$(term_height)
    if [[ "$h" -gt 0 ]]; then
        rows=$(( h - 15 ))                   # box chrome: 4 layer rows + 3 rules + report + borders
        if [[ "$rows" -lt 2 ]]; then rows=2; fi
    fi
    local report; report=$(awk -F'=' '/^compliance_report=/{print $2}' "$POSTURE_STATS" 2>/dev/null || true)

    # Persist the stats beside the ARF so --last can replay this box without
    # re-scanning. POSTURE_STATS lives in TMP_DIR and dies with the process, so
    # without this copy only the compliance numbers survive (in the ARF) and the
    # Lynis index and CVE counts would be gone. Distro and level are recorded
    # too: a replayed box must show what was scanned, not what is current.
    if [[ -n "$LAST_SCAN_ARF" && -f "$POSTURE_STATS" ]]; then
        stat_put scan_distro "$DISTRO_PRETTY"
        stat_put scan_level  "$SEC_LEVEL_LABEL"
        stat_put scan_epoch  "$(date +%s)"
        cp -f "$POSTURE_STATS" "${LAST_SCAN_ARF%.arf}.stats" 2>/dev/null || true
    fi

    print_posture_summary "$LAST_SCAN_ARF" "$report" "$rows"

    DEFER_MIN_SCORE=false
    COMBINED_SCAN=false
    COMPACT=false
    # Both gates report before either exits; "no CVE verdict" (1) outranks 2.
    local rc=0
    if [[ -n "$LAST_SCAN_ARF" ]]; then ( enforce_min_score "$LAST_SCAN_ARF" ) || rc=$?; fi
    enforce_fail_on
    [[ $rc -eq 0 ]] || exit "$rc"
}

# ── Security Patching (--fix-cve) ───────────────────────────────────────────────

# List packages with a pending *security* update (per package manager).
security_updates() {
    case "$PKG_MANAGER" in
        apt-get)
            # dist-upgrade, not upgrade: a kernel fix installs a new ABI package,
            # which `upgrade` keeps back — kernel CVEs would never be listed.
            # -t <codename>-security: once -updates ships a newer build than the
            # security fix, the candidate's Inst line no longer says "security"
            # and the fix was skipped (glib2.0, sqlite3 on a live 24.04 box).
            local cn t=()
            cn=$( . /etc/os-release 2>/dev/null && echo "${VERSION_CODENAME:-}" ) || true
            [[ -n "$cn" ]] && t=(-t "${cn}-security") || true
            apt-get -s "${t[@]}" dist-upgrade \
                | awk '/^Inst/ && /[Ss]ecurity/ {print $2}'
            ;;
        dnf|yum)
            # updateinfo compares with the *running* kernel, so it keeps listing
            # an installed one until the reboot. check-update: 0 none, 100 some.
            local rc=0
            "$PKG_MANAGER" "${DNF_SEC_OPTS[@]}" -q check-update --security >/dev/null || rc=$?
            [[ $rc -ne 0 ]] || return 0
            [[ $rc -eq 100 ]] || return 1
            "$PKG_MANAGER" "${DNF_SEC_OPTS[@]}" -q updateinfo list security \
                | awk 'NF>=3 {print $NF}' | sort -u
            ;;
        zypper)
            zypper -q list-patches --category security \
                | awk -F'|' 'NR>2 {gsub(/ /,"",$2); if($2) print $2}'
            ;;
    esac
}

# Echo why a reboot is still needed for the patches to be live ("kernel" or
# "services"), or return 1. Without this, --fix-cve reports success and
# --scan-cve still lists the kernel CVEs, which reads like patching failed
# silently — when in fact the box is simply still running the old kernel.
reboot_pending_reason() {
    local newest="" running; running=$(uname -r)
    local boot_newest
    boot_newest=$(find /boot -maxdepth 1 -name 'vmlinuz-*' -printf '%f\n' 2>/dev/null \
                  | sed 's/^vmlinuz-//' | sort -V | tail -1)

    case "$PKG_MANAGER" in
        dnf|yum) if ! rpm -q kernel &>/dev/null; then
                     # Cloud images carry kernel-core without "kernel", and rpm
                     # prints "not installed" on stdout.
                     newest=$(rpm -q kernel-core --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' 2>/dev/null \
                              | sed '/not installed/d' | sort -V | tail -1)
                 else
                     newest=$(rpm -q kernel --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' 2>/dev/null \
                          | sort -V | tail -1)
                 fi ;;
        *)       newest="$boot_newest" ;;
    esac

    if [[ -n "$newest" && "$newest" != "$running" ]]; then echo "kernel"; return 0; fi

    # No kernel gap, but the package manager may still know that running
    # processes hold the old libraries.
    case "$PKG_MANAGER" in
        apt-get) [[ -f /var/run/reboot-required ]] && { echo "services"; return 0; } ;;
        dnf|yum) if command -v needs-restarting &>/dev/null; then
                     needs-restarting -r &>/dev/null || { echo "services"; return 0; }
                 fi ;;
    esac
    return 1
}

run_fix_cve() {
    log_section "Security Patching (--fix-cve)"
    require_native_profile

    pkg_lock_check "$PKG_MANAGER" true

    # Refresh metadata so the security list is current. apt-get update exits 0
    # on a failed download unless Error-Mode=any.
    log_info "Refreshing package metadata..."
    local stale=false
    case "$PKG_MANAGER" in
        apt-get) apt-get -o APT::Update::Error-Mode=any update -qq || stale=true ;;
        dnf|yum)
            # Amazon Linux skips a broken repo in silence, and its updates with it.
            "$PKG_MANAGER" "${DNF_SEC_OPTS[@]}" -q '--setopt=*.skip_if_unavailable=False' makecache || stale=true ;;
        zypper)  zypper -q refresh || stale=true ;;
    esac
    [[ "$stale" == false ]] || log_warn "Metadata refresh failed — the security list may be incomplete."

    # An empty list means "up to date" only if both the refresh and the query worked.
    local list pkgs=()
    if ! list=$(security_updates); then
        log_error "Could not list security updates — nothing was installed."
        exit 1
    fi
    # Backslashes too: the names pass through `echo -e` below.
    [[ -z "$list" ]] || mapfile -t pkgs < <(strip_ctl <<<"$list" | tr -d '\\')
    if [[ ${#pkgs[@]} -eq 0 ]]; then
        if [[ "$stale" == true ]]; then
            log_error "Cannot tell whether the system is up to date — fix the repositories and retry."
            exit 1
        fi
        if [[ "$(reboot_pending_reason || true)" == "kernel" ]]; then
            log_warn "No security updates left to install, but the newer kernel is not running yet — reboot."
        else
            log_info "No pending security updates — system is up to date."
        fi
        return
    fi

    log_warn "${#pkgs[@]} package(s) have a security update available:"
    printf '    • %s\n' "${pkgs[@]:0:40}"
    [[ ${#pkgs[@]} -gt 40 ]] && echo "    … (+$(( ${#pkgs[@]} - 40 )) more)"
    echo ""

    # The kernel is the one update that needs a reboot, and it is easy to miss
    # in a 40-row list — name both versions up front.
    local running target=""; running=$(uname -r)
    case "$PKG_MANAGER" in
        apt-get) target=$(printf '%s\n' "${pkgs[@]}" | sed -n 's/^linux-image-\([0-9].*\)$/\1/p' | sort -V | tail -1) ;;
        dnf|yum) target=$(printf '%s\n' "${pkgs[@]}" | sed -n 's/^kernel-\([0-9].*\)$/\1/p' | sort -V | tail -1) ;;
    esac
    log_info "Running kernel : ${running}"
    if [[ -z "$target" ]]; then
        [[ "$PKG_MANAGER" == "zypper" ]] || log_info "Kernel update  : none in this batch"
    elif [[ "$target" == "$running" ]]; then
        log_warn "Kernel update  : ${target} (new build of the running version) — active after a reboot"
    else
        log_warn "Kernel update  : ${target} — active after a reboot"
    fi
    echo ""
    confirm "Install these security updates now?" || { log_warn "Aborted."; exit 0; }

    echo ""
    local rc=0
    case "$PKG_MANAGER" in
        apt-get)
            # shellcheck disable=SC2068
            DEBIAN_FRONTEND=noninteractive apt-get install -y --only-upgrade ${pkgs[@]} || rc=$? ;;
        dnf|yum) "$PKG_MANAGER" "${DNF_SEC_OPTS[@]}" upgrade -y --security || rc=$? ;;
        zypper)
            zypper patch -y --category security || rc=$?
            # 103: the package manager itself was patched — run again.
            if [[ $rc -eq 103 ]]; then
                rc=0; zypper patch -y --category security || rc=$?
            fi
            # 102: success, reboot needed (reboot_pending_reason reports it).
            [[ $rc -eq 102 ]] && rc=0 || true
            ;;
    esac

    echo ""
    if [[ $rc -ne 0 ]]; then
        log_error "Security update failed (exit $rc)."
        exit "$rc"
    fi
    log_info "Security updates applied."
    local why
    if why=$(reboot_pending_reason); then
        if [[ "$why" == "kernel" ]]; then
            log_warn "A newer kernel is installed but the machine is still running the old one."
            echo -e "  ${BOLD}Reboot to activate it.${NC} Until then the box stays exposed to the kernel"
            echo -e "  CVEs these updates fix, and ${BOLD}--scan-cve${NC} will keep reporting them."
        else
            log_warn "Updated libraries are still in use by running processes."
            echo -e "  ${BOLD}A reboot is recommended${NC} so every patch takes effect."
        fi
    fi
    log_info "Verify with: ${BOLD}sudo ${SELF_CMD} --scan-cve${NC}"
}

# ── Apply ─────────────────────────────────────────────────────────────────────

# One state-changing run at a time. The dead-man revert waits for the lock
# instead of failing: it fires once, and a slow apply must not swallow it.
lock_run() {
    mkdir -p "$BACKUP_BASE"
    exec {LOCK_FD}>"${BACKUP_BASE}/lock"
    if [[ -n "${HARDENIX_DEADMAN:-}" ]]; then
        flock "$LOCK_FD"
    elif ! flock -n "$LOCK_FD"; then
        log_error "Another --apply, --unapply or dead-man revert is running — try again when it ends."
        exit 1
    fi
}

# A dropped SSH session must not stop a change half-way. Ignoring the signals is
# not enough: the next echo to the dead terminal fails and `set -e` exits, so
# output goes through a relay that outlives the terminal.
RELAY_PIDS=()
survive_hangup() {
    trap '' HUP PIPE
    if [[ /dev/stdout -ef /dev/stderr ]]; then
        exec > >(trap '' INT TERM; exec tee -p /dev/null 2>/dev/null) 2>&1
        RELAY_PIDS=($!)
    else
        exec > >(trap '' INT TERM; exec tee -p /dev/null 2>/dev/null)
        RELAY_PIDS=($!)
        exec 2> >(trap '' INT TERM; exec tee -p /dev/null >&2 2>/dev/null)
        RELAY_PIDS+=($!)
    fi
}

run_apply() {
    if [[ "$DRY_RUN" == true ]]; then
        log_section "Dry Run — Hardening Preview"
        log_warn "No changes will be made to the system."
        echo ""
        log_info "Profile  : $ACTIVE_PROFILE_ID"
        log_info "Level    : ${SEC_LEVEL_LABEL}"
        [[ -n "$EXCLUSION_RULES" ]] && log_info "Excluded : $(echo "$EXCLUSION_RULES" | wc -w) rule(s)"
        echo ""
        mkdir -p "$REPORT_DIR"
        local ts; ts=$(date +%Y%m%d_%H%M%S)
        local arf="${REPORT_DIR}/dryrun_${ts}.arf"

        local scan_pid
        oscap_eval "$arf" >/dev/null 2>&1 &
        scan_pid=$!
        _spin "$scan_pid" "Scanning system..."
        local rc=0
        wait "$scan_pid" 2>/dev/null || rc=$?
        oscap_check "$rc" "Dry-run scan" "Nothing was changed."
        prune_reports dryrun

        if [[ -f "$arf" ]]; then
            print_failing_rules "$arf"
            echo ""
            print_scan_summary "$arf"
        else
            log_warn "Dry-run scan produced no output — check oscap manually."
        fi

        # The preview is exactly where a lockout should be previewed.
        warn_ssh_lockout
        warn_unseen_logins
        warn_firewalld
        echo ""
        log_info "Run without --dry-run to apply the above fixes."
        return
    fi

    apply_guards

    log_section "Applying Hardening"
    echo -e "  ${YELLOW}${BOLD}WARNING:${NC} System configuration will be modified."
    echo -e "  Backup → ${BOLD}${BACKUP_BASE}/${NC}"
    warn_ssh_lockout
    warn_unseen_logins
    warn_firewalld
    echo ""
    confirm "Continue?" || { log_warn "Aborted."; exit 0; }
    survive_hangup

    run_hook "$HOOK_PRE" "pre_hardening"

    mkdir -p "$BACKUP_BASE"
    # Backup → apply → verify: no verified backup, no apply. Bailing out here is
    # the only point where the system is still untouched.
    local backup_dir
    if ! backup_dir=$(create_backup); then
        log_error "Backup failed — hardening aborted, the system is unchanged."
        exit 1
    fi

    # Baseline score before remediation
    echo ""
    local pre_arf="${backup_dir}/pre_hardening.arf"
    local pre_pid
    oscap_eval "$pre_arf" >"${backup_dir}/pre.err" 2>&1 &
    pre_pid=$!
    _spin "$pre_pid" "Baseline scan (before)..."
    local rc=0
    wait "$pre_pid" 2>/dev/null || rc=$?
    oscap_check "$rc" "Baseline scan" \
        "No fix was applied — the system is unchanged. Backup taken: ${backup_dir}" "${backup_dir}/pre.err"
    local pre_score; pre_score=$(get_score "$pre_arf")
    log_info "Baseline score: ${pre_score}%"

    arm_before_changes

    # On a repeated apply --unapply uses the original backup.
    local orig_dir; orig_dir=$(latest_backup_dir || true)
    if [[ "$orig_dir" == "$backup_dir" ]]; then orig_dir=""; fi
    if [[ -n "$orig_dir" ]]; then
        if ! hold_file_list "$orig_dir" "$backup_dir"; then
            log_error "Could not write to ${orig_dir} — no fix was applied."
            exit 1
        fi
        rm -f "${orig_dir}/packages_removed.prev"
        if [[ -f "${orig_dir}/packages_removed.txt" ]]; then
            mv "${orig_dir}/packages_removed.txt" "${orig_dir}/packages_removed.prev"
        fi
    fi

    ensure_tmpdir
    local fix_tailoring="${TMP_DIR}/tailoring_fix.xml"
    if ! write_tailoring "$EXCLUSION_RULES $NO_FIX_RULES" "$fix_tailoring"; then
        log_error "Could not write the tailoring file for the fixes — no fix was applied."
        exit 1
    fi

    if ! note_before "${orig_dir:-$backup_dir}" "$backup_dir"; then
        log_error "Could not record the state before the fixes — no fix was applied."
        exit 1
    fi

    # Right before the first change, after every "no fix was applied" exit: an
    # apply that dies half-way must not let the next one mistake the half-hardened
    # box for the original state, and one that changed nothing must not keep its
    # backup as that state.
    echo "${SEC_LEVEL_LABEL} (incomplete)" > "$STATE_FILE"

    enable_pwquality
    ensure_audit_rules
    if ! seed_packaged_defaults; then
        log_error "Could not copy the packaged defaults to /etc — no fix was applied. Run --unapply to clean up."
        exit 1
    fi

    # Apply fixes. Two passes: oscap evaluates every rule before fixing any, so a
    # rule that only applies (or starts failing) because of an earlier fix — a
    # package it installed, a service that came with it — needs a second look.
    echo ""
    local fix_pid pass
    for pass in 1 2; do
        TAILORING_FILE="$fix_tailoring" ACTIVE_PROFILE_ID="$TAILORED_ID" \
            oscap_eval "${backup_dir}/remediation${pass}.arf" "true" >"${backup_dir}/fix.err" 2>&1 &
        fix_pid=$!
        _spin "$fix_pid" "Applying fixes, pass ${pass}/2 — this may take several minutes..."
        rc=0
        wait "$fix_pid" 2>/dev/null || rc=$?
        if oscap_failed "$rc"; then break; fi
    done
    # The backup of a repeated apply keeps its own list, for --unapply --from.
    enabled_services > "${backup_dir}/services_enabled_after.txt" || true
    record_removed "$backup_dir" "$orig_dir" \
        || log_warn "Could not list the removed packages — --unapply will reinstall every missing one."
    backed_files > "${backup_dir}/files_after.txt" || true
    # --unapply disables only what the apply enabled, never a service installed and
    # enabled after it. Also recorded after oscap failed.
    record_changes "${orig_dir:-$backup_dir}" \
        || log_warn "Could not record what the apply added — --unapply will try again."
    if [[ -n "$orig_dir" ]]; then add_to_file_list "$orig_dir" "$backup_dir"; fi
    # System already (partly) changed: a requested dead-man switch must still
    # arm, or a remote box that just locked us out has no way back.
    if oscap_failed "$rc" && [[ -n "$DEADMAN_MIN" ]]; then arm_deadman "$DEADMAN_MIN" || true; fi
    oscap_check "$rc" "Remediation" \
        "The system may be PARTIALLY hardened. The backup is complete: ${backup_dir} — run --unapply to restore." "${backup_dir}/fix.err"
    log_info "Fixes applied."

    # Verification scan after remediation
    echo ""
    local post_arf="${backup_dir}/post_hardening.arf"
    local post_pid
    oscap_eval "$post_arf" >"${backup_dir}/post.err" 2>&1 &
    post_pid=$!
    _spin "$post_pid" "Verification scan (after)..."
    rc=0
    wait "$post_pid" 2>/dev/null || rc=$?
    if oscap_failed "$rc" && [[ -n "$DEADMAN_MIN" ]]; then arm_deadman "$DEADMAN_MIN" || true; fi
    oscap_check "$rc" "Verification scan" \
        "All fixes were applied; only the check failed. Backup: ${backup_dir} — --scan to re-check, --unapply to restore." "${backup_dir}/post.err"
    local post_score; post_score=$(get_score "$post_arf")

    echo ""
    print_improvement "$pre_score" "$post_score"

    if [[ -f "$post_arf" ]]; then
        print_failing_rules "$post_arf"
        echo ""
        print_scan_summary "$post_arf"
    fi

    run_hook "$HOOK_POST" "post_hardening"
    if [[ -n "$HOOK_POST" ]]; then    # what the hook created is ours too
        record_removed "$backup_dir" "$orig_dir" \
            || log_warn "Could not list the removed packages — --unapply will reinstall every missing one."
        backed_files > "${backup_dir}/files_after.txt" || true
        if [[ -n "$orig_dir" ]]; then add_to_file_list "$orig_dir" "$backup_dir"; fi
    fi

    # Record the applied level so the banner reflects the real state.
    echo "$SEC_LEVEL_LABEL" > "$STATE_FILE" 2>/dev/null || true

    echo ""
    log_info "Backup at: $backup_dir"
    log_warn "A reboot may be required for some changes to take effect."
    echo -e "  To revert: ${BOLD}sudo ${SELF_CMD} --unapply${NC}"

    # NOT `[[ ... ]] && arm_deadman`: as the last statement of the function a
    # false test makes run_apply — and therefore the whole script — return 1,
    # so a successful apply without --deadman reported failure to CI.
    if [[ -n "$DEADMAN_MIN" ]]; then
        arm_deadman "$DEADMAN_MIN" \
            || log_warn "Countdown not restarted — the revert armed before the fixes may still fire."
    fi
    return 0
}

# Everything that must hold before an apply asks for confirmation.
apply_guards() {
    lock_run
    # Its countdown would revert this run too.
    if [[ -z "$DEADMAN_MIN" ]] && deadman_armed; then
        log_error "A dead-man switch is pending — run --confirm or --unapply first, or pass --deadman."
        exit 1
    fi
    if [[ -n "$DEADMAN_MIN" && ! -d /run/systemd/system ]]; then
        log_error "--deadman needs a running systemd — nothing was changed."
        exit 1
    fi

    if ! preflight_apply; then
        log_error "Pre-flight failed — nothing was changed."
        exit 1
    fi
}

# Armed before the first change: an SSH drop during remediation can kill the
# script. The caller restarts the countdown when the apply ends.
arm_before_changes() {
    if [[ -n "$DEADMAN_MIN" ]] && ! arm_deadman "$DEADMAN_MIN"; then
        cancel_deadman
        log_error "No safety net — hardening aborted, the system is unchanged."
        exit 1
    fi
}

# ── Dead-man Switch ─────────────────────────────────────────────────────────────

# Schedule an automatic --unapply N minutes from now. Unit files, not a
# systemd-run transient: they survive a reboot. Every daemon-reload restarts
# OnActiveSec, so OnCalendar holds the deadline; OnActiveSec covers a clock set
# back. RefuseManualStop keeps needrestart from killing a running revert.
arm_deadman() {
    local mins="$1"
    local unit="${DEADMAN_DIR}/${DEADMAN_UNIT}"
    local deadline; deadline=$(date -u -d "+${mins} min" '+%F %T UTC') || return 1

    # The revert runs root-only copies: the checkout may be gone by then (/tmp and
    # a reboot), or writable by someone who wants code run as root. The profile
    # goes where the copy looks for it.
    install -d -m 700 "$DEADMAN_COPY" "${DEADMAN_COPY}/profiles" \
        && install -m 600 "${BASH_SOURCE[0]}" "${DEADMAN_COPY}/linuxharden.sh" \
        && install -m 600 "$CONF_FILE" "${DEADMAN_COPY}/profiles/${DISTRO_ID}-${DISTRO_VERSION}.yml" \
        || return 1

    # A revert that fired meanwhile is waiting for our lock: drop it.
    systemctl kill "${DEADMAN_UNIT}.service" 2>/dev/null || true

    # Every step is checked: callers test this function, which turns set -e off.
    if printf '%s\n' '[Unit]' 'Description=hardenix dead-man revert' 'RefuseManualStop=yes' \
            '' '[Service]' 'Type=oneshot' 'Environment=HARDENIX_DEADMAN=1' \
            "ExecStart=/bin/bash \"${DEADMAN_COPY}/linuxharden.sh\" --unapply --yes" > "${unit}.service" \
        && printf '%s\n' '[Unit]' 'Description=hardenix dead-man countdown' \
            '' '[Timer]' "OnCalendar=${deadline}" "OnActiveSec=${mins}min" \
            'Persistent=true' 'AccuracySec=1s' \
            '' '[Install]' 'WantedBy=timers.target' > "${unit}.timer" \
        && systemctl daemon-reload \
        && systemctl enable "${DEADMAN_UNIT}.timer" &>/dev/null \
        && systemctl restart "${DEADMAN_UNIT}.timer"; then
        echo ""
        log_warn "DEAD-MAN SWITCH ARMED — system auto-reverts in ${mins} minute(s)."
        echo -e "  If you can still log in, keep the changes with:"
        echo -e "    ${BOLD}sudo ${SELF_CMD} --confirm${NC}"
    else
        log_error "Failed to arm dead-man switch."
        return 1
    fi
}

deadman_armed() {
    [[ -f "${DEADMAN_DIR}/${DEADMAN_UNIT}.timer" ]] \
        || systemctl is-active "${DEADMAN_UNIT}.timer" &>/dev/null
}

# Callers hold the lock, so a running service is at most waiting for it — or is
# this very process, which must not signal itself.
cancel_deadman() {
    systemctl disable --now "${DEADMAN_UNIT}.timer" &>/dev/null || true
    if [[ -z "${HARDENIX_DEADMAN:-}" ]]; then
        systemctl kill "${DEADMAN_UNIT}.service" 2>/dev/null || true
    fi
    rm -f "${DEADMAN_DIR}/${DEADMAN_UNIT}.service" "${DEADMAN_DIR}/${DEADMAN_UNIT}.timer" \
        "$DEADMAN_STAMP"
    rm -rf "$DEADMAN_COPY"
    systemctl daemon-reload 2>/dev/null || true
    systemctl reset-failed "${DEADMAN_UNIT}.service" 2>/dev/null || true
}

# ── Scheduled Scan (--schedule) ───────────────────────────────────────────────

# Run --scan from a systemd timer. The timer runs root-only copies: a checkout a
# normal user can write to would otherwise hand that user root on every run. The
# price is that an updated hardenix needs --schedule again.
run_schedule() {
    log_section "Schedule — Recurring Scan"
    # The timer starts in /, so a relative directory must be resolved now.
    local err dir; dir=$(realpath -m -- "$REPORT_DIR") || exit 1
    if [[ "$SCHEDULE$dir" == *[[:cntrl:]\"\\]* ]]; then
        log_error "--schedule and --report-dir cannot contain quotes, backslashes or control characters."
        exit 1
    fi
    if ! err=$(systemd-analyze calendar -- "$SCHEDULE" 2>&1 >/dev/null); then
        log_error "Invalid --schedule: ${SCHEDULE} (daily | weekly | an OnCalendar expression like 'Mon 03:00')"
        printf '%s\n' "$err" | sed 's/^/    /' >&2
        exit 1
    fi

    dir="${dir//%/%%}"; dir="${dir//\$/\$\$}"
    local run_args="--scan --yes --conf ${SCAN_DIR}/profile.yml --level ${SEC_LEVEL} --format ${REPORT_FORMAT}"
    run_args+=" --timeout ${OSCAP_TIMEOUT} --report-dir \"${dir}\""
    if [[ "$REPORT_KEEP" != 30 ]];    then run_args+=" --keep ${REPORT_KEEP}"; fi
    if [[ -n "$MIN_SCORE" ]];         then run_args+=" --min-score ${MIN_SCORE}"; fi
    if [[ -n "$FAIL_ON" ]];           then run_args+=" --fail-on ${FAIL_ON}"; fi
    if [[ "$REFRESH_FEED" == true ]]; then run_args+=" --refresh-feed"; fi

    # install(1) replaces the file instead of writing into it: bash reads a script
    # as it goes, so a scan running right now must keep the old one.
    local unit="${DEADMAN_DIR}/${SCAN_UNIT}"
    if install -d -m 700 "$SCAN_DIR" \
        && install -m 600 "${BASH_SOURCE[0]}" "${SCAN_DIR}/linuxharden.sh" \
        && install -m 600 "$CONF_FILE" "${SCAN_DIR}/profile.yml" \
        && printf '%s\n' '[Unit]' 'Description=hardenix scheduled scan' \
            'Wants=network-online.target' 'After=network-online.target' \
            '' '[Service]' 'Type=oneshot' 'Nice=10' \
            "ExecStart=/bin/bash ${SCAN_DIR}/linuxharden.sh ${run_args}" > "${unit}.service" \
        && printf '%s\n' '[Unit]' 'Description=hardenix scheduled scan timer' \
            '' '[Timer]' "OnCalendar=${SCHEDULE}" 'Persistent=true' 'RandomizedDelaySec=15min' \
            '' '[Install]' 'WantedBy=timers.target' > "${unit}.timer" \
        && systemctl daemon-reload \
        && systemctl enable "${SCAN_UNIT}.timer" &>/dev/null \
        && systemctl restart "${SCAN_UNIT}.timer"; then
        log_info "Scan scheduled: ${SCHEDULE} (up to 15 min random delay)"
        echo -e "  Next run : ${BOLD}systemctl list-timers ${SCAN_UNIT}.timer${NC}"
        echo -e "  Run now  : ${BOLD}sudo systemctl start ${SCAN_UNIT}.service${NC}"
        echo -e "  Result   : ${BOLD}systemctl status ${SCAN_UNIT}.service${NC}   (failed = scan error or gate not met)"
        echo -e "  Remove   : ${BOLD}sudo ${SELF_CMD} --unschedule${NC}"
        log_warn "The timer runs a copy of hardenix ${SCRIPT_VERSION} — run --schedule again after an update."
    else
        remove_schedule || true
        log_error "Could not set up the scan timer — no scan is scheduled."
        exit 1
    fi
}

scan_scheduled() {
    [[ -e "${DEADMAN_DIR}/${SCAN_UNIT}.timer" || -e "${DEADMAN_DIR}/${SCAN_UNIT}.service" || -d "$SCAN_DIR" ]]
}

# Stops a scan that is running, too: its script is about to go.
remove_schedule() {
    systemctl disable --now "${SCAN_UNIT}.timer" &>/dev/null || true
    systemctl stop "${SCAN_UNIT}.service" &>/dev/null || true
    rm -rf "${DEADMAN_DIR}/${SCAN_UNIT}.service" "${DEADMAN_DIR}/${SCAN_UNIT}.timer" \
        "$SCAN_STAMP" "$SCAN_DIR" || return 1
    systemctl daemon-reload 2>/dev/null || true
    systemctl reset-failed "${SCAN_UNIT}.service" 2>/dev/null || true
}

run_unschedule() {
    log_section "Unschedule — Remove Scan Timer"
    if ! scan_scheduled; then
        log_warn "No scheduled scan found (nothing to remove)."
        return 0
    fi
    remove_schedule || { log_error "Could not remove the scan timer."; exit 1; }
    log_info "Scheduled scan removed. Reports are kept."
}

# Reprint the last posture box from disk. Read-only by construction: it opens
# the newest ARF and its .stats sibling and prints, nothing else.
#
# Staleness is stated loudly on purpose. This repo already treated silently
# reprinting an old Lynis index as a defect; --last is legitimate because the
# operator asked for history, but a cached 92.9 % that reads as "now" is the
# most expensive misunderstanding this tool could cause.
run_show_last() {
    local arf=""
    # `|| true` is load-bearing: with pipefail a missing REPORT_DIR makes find
    # fail, the assignment fails with it, and set -e kills the script before the
    # emptiness check below — exiting 1 with no message at all.
    arf=$(find "$REPORT_DIR" -maxdepth 1 -type f -name 'scan_*.arf' -printf '%T@ %p\n' 2>/dev/null \
          | sort -rn | head -1 | cut -d' ' -f2- || true)
    if [[ -z "$arf" ]]; then
        log_error "No previous scan found in ${REPORT_DIR}"
        echo -e "  Run one with: ${BOLD}sudo ${SELF_CMD} --scan${NC}"
        exit 1
    fi

    local stats="${arf%.arf}.stats"
    [[ -f "$stats" ]] || stats=""

    local epoch="" when="" age_s=0
    [[ -n "$stats" ]] && epoch=$(awk -F'=' '/^scan_epoch=/{print $2}' "$stats" 2>/dev/null || true)
    [[ "$epoch" =~ ^[0-9]+$ ]] || epoch=$(stat -c %Y "$arf" 2>/dev/null || echo 0)
    age_s=$(( $(date +%s) - epoch ))
    [[ "$age_s" -lt 0 ]] && age_s=0
    if   [[ "$age_s" -lt 3600   ]]; then when="$(( age_s / 60 ))m ago"
    elif [[ "$age_s" -lt 86400  ]]; then when="$(( age_s / 3600 ))h ago"
    else                                 when="$(( age_s / 86400 ))d ago"
    fi

    local distro="$DISTRO_PRETTY" level="$SEC_LEVEL_LABEL" report=""
    if [[ -n "$stats" ]]; then
        local d l
        d=$(awk -F'=' '/^scan_distro=/{print $2}' "$stats" 2>/dev/null || true)
        l=$(awk -F'=' '/^scan_level=/{print $2}'  "$stats" 2>/dev/null || true)
        [[ -n "$d" ]] && distro="$d"
        [[ -n "$l" ]] && level="$l"
        report=$(awk -F'=' '/^compliance_report=/{print $2}' "$stats" 2>/dev/null || true)
    fi

    # Anything past a day is a different machine in practice — packages moved,
    # CVEs were published. Say so above the box, where it cannot be missed.
    if [[ "$age_s" -ge 86400 ]]; then
        log_warn "Cached result from $(date -d "@${epoch}" '+%Y-%m-%d %H:%M' 2>/dev/null || echo '?') (${when}) — NOT the current state."
        echo -e "  Re-scan with: ${BOLD}sudo ${SELF_CMD} --scan${NC}"
    else
        log_info "Cached result from $(date -d "@${epoch}" '+%Y-%m-%d %H:%M' 2>/dev/null || echo '?') (${when}) — no scan was run."
    fi
    [[ -z "$stats" ]] && log_warn "No stats sidecar for this scan — Lynis and CVE layers will show as unavailable."

    local h rows=0
    h=$(term_height)
    if [[ "$h" -gt 0 ]]; then
        rows=$(( h - 15 ))
        if [[ "$rows" -lt 2 ]]; then rows=2; fi
    fi

    POSTURE_STATS="$stats"
    DISTRO_PRETTY="$distro" SEC_LEVEL_LABEL="${level} · ${when}" \
        print_posture_summary "$arf" "$report" "$rows"
    return 0
}

run_confirm() {
    log_section "Confirm — Cancel Dead-man Switch"
    lock_run

    if deadman_armed; then
        cancel_deadman
        log_info "Dead-man switch cancelled — hardening will stay in place."
    else
        log_warn "No pending dead-man switch found (nothing to cancel)."
    fi
}

# ── Unapply ───────────────────────────────────────────────────────────────────

# Locate the most recent backup directory; echo its path, or return 1 if none.
# latest_backup_dir [timestamp] — default: what `latest` points to.
latest_backup_dir() {
    local latest="${BACKUP_BASE}/${1:-latest}"
    [[ -e "$latest" ]] || return 1
    local dir; dir=$(readlink -f "$latest")
    [[ -f "${dir}/manifest.conf" ]] || return 1
    echo "$dir"
}

# needs_revert — false when no apply is recorded. A pending dead-man switch always
# counts: the marker must never talk a safety net out of firing.
needs_revert() {
    [[ -e "$STATE_FILE" || -n "${HARDENIX_DEADMAN:-}" ]] || deadman_armed
}

# save_current_configs <backup_dir> — archive the config paths as they are now,
# next to the backup about to overwrite them: edits made since the apply are in
# neither the backup nor, a moment later, on the system.
save_current_configs() {
    local out p err rc=0 existing=()
    out="$1/before_revert_$(date +%Y%m%d_%H%M%S).tar.gz"
    for p in $BACKUP_DIRS; do
        if [[ -e "$p" || -L "$p" ]]; then existing+=("$p"); fi
    done
    [[ ${#existing[@]} -gt 0 ]] || return 0
    err=$(umask 077; tar czf "$out" --exclude="$OWN_FILES" "${existing[@]}" 2>&1) || rc=$?
    # tar 1 = a file changed while being read; 2 = fatal
    if [[ "$rc" -ge 2 ]] || ! tar tzf "$out" >/dev/null 2>&1; then
        rm -f "$out"
        log_error "Could not save the current config files (tar exit ${rc}):"
        printf '%s\n' "$err" | sed 's/^/    /' >&2
        return 1
    fi
    log_info "Current config saved: ${out}"
}

# --diff: what the apply behind `latest` changed, rule by rule, from the two scans
# it stored in its backup. Reads files only.
run_diff() {
    log_section "Rule Changes — Before vs After Apply"

    local backup_dir
    if ! backup_dir=$(latest_backup_dir); then
        log_error "No usable backup found at ${BACKUP_BASE}/latest — run --apply first."
        exit 1
    fi

    local before="${backup_dir}/pre_hardening.arf" after="${backup_dir}/post_hardening.arf" f
    for f in "$before" "$after"; do
        if [[ ! -s "$f" ]]; then
            log_error "Scan result missing or empty: ${f} — that apply left no complete before/after pair."
            exit 1
        fi
    done
    log_info "Backup: ${backup_dir}"
    log_info "Recorded during that apply, not the current state — --scan shows that."

    local h budget=0
    h=$(term_height)
    if [[ "$h" -gt 0 ]]; then
        budget=$(( h - 28 ))    # 28 = measured: everything around the two lists
        if [[ "$budget" -lt 3 ]]; then budget=3; fi
    fi
    if ! print_arf_diff "$before" "$after" "$budget"; then
        log_error "Comparison failed — the two scans were not compared."
        exit 1
    fi
}

# use_backup_profile <backup_dir> — the apply may have had --conf: its config_dirs
# and service exclusions are what the backup was made with. Same root-only
# directory as the archive itself, so it is as trusted.
use_backup_profile() {
    local saved="$1/profile.yml" current="$CONF_FILE"
    [[ -z "$LOCAL_CONF" && -f "$saved" ]] || return 0
    CONF_FILE="$saved"
    # A subshell first: parse_conf exits on a bad file, and a revert must go on.
    if (parse_conf) >/dev/null 2>&1; then
        parse_conf
    else
        CONF_FILE="$current"
        log_warn "The profile saved with the backup cannot be read — using ${current}."
    fi
}

# restore_aging <backup_dir>
restore_aging() {
    local user min max warn inactive now aged=0 rc=0
    if ! now=$(password_aging); then
        log_error "Could not read password aging from /etc/shadow — none was restored."
        return 1
    fi
    while IFS=: read -r user min max warn inactive; do
        awk -F: -v u="$user" '$1==u{f=1} END{exit !f}' <<< "$now" || continue   # deleted since
        # chage: -1 empties a field
        if chage -m "${min:--1}" -M "${max:--1}" -W "${warn:--1}" -I "${inactive:--1}" "$user" >/dev/null 2>&1; then
            aged=$((aged + 1))
        else
            log_error "Could not restore password aging of ${user}"
            rc=1
        fi
    done < <(grep -vxF -f <(printf '%s\n' "$now") "$1/password_aging.txt")
    log_info "Password aging restored (${aged} account(s) changed)"
    return "$rc"
}

# restore_services <backup_dir> — enable state must come back or it is an error;
# a unit that will not stop or start now (auditd refuses a manual stop) is not.
restore_services() {
    local current changed svc rc=0
    log_info "Restoring service states..."
    # The unit files are back on disk; systemd may still see the apply's masks.
    systemctl daemon-reload 2>/dev/null || true
    if ! current=$(enabled_services); then
        log_error "Could not list the enabled services — what the apply enabled stays enabled."
        current="" rc=1
    fi

    # Disable what the hardening enabled and is still enabled. Older backups
    # have no after-list: skip rather than guess — "enabled now, not before"
    # would also catch apps installed after the apply.
    if [[ -f "$1/services_enabled_after.txt" ]]; then
        if ! changed=$(only_in "$1/services_enabled_after.txt" "$1/services_enabled.txt"); then
            log_error "Could not compare the service lists — nothing was disabled."
            changed="" rc=1
        fi
        while read -r svc; do
            [[ -n "$svc" ]] && grep -qxF -- "$svc" <<< "$current" || continue
            log_info "Disabling: $svc"
            if ! systemctl disable "$svc" >/dev/null 2>&1; then
                log_error "Could not disable ${svc}"
                rc=1
            fi
            systemctl stop "$svc" >/dev/null 2>&1 \
                || log_warn "${svc} did not stop — it stays running until reboot."
        done <<< "$changed"
    fi

    # Re-enable services that were originally enabled — unmask first, since
    # hardening may have masked them (a masked service cannot be enabled).
    if ! changed=$(only_in "$1/services_enabled.txt" <(printf '%s\n' "$current")); then
        log_error "Could not compare the service lists — nothing was re-enabled."
        changed="" rc=1
    fi
    while read -r svc; do
        [[ -n "$svc" ]] || continue
        systemctl unmask "$svc" >/dev/null 2>&1 || true   # a mask left on fails the enable
        if ! systemctl enable "$svc" >/dev/null 2>&1; then
            if systemctl cat "$svc" >/dev/null 2>&1; then
                log_error "Could not enable ${svc}"
                rc=1
            else
                log_warn "${svc} is no longer installed — not enabled."
            fi
            continue
        fi
        systemctl start "$svc" >/dev/null 2>&1 \
            || log_warn "${svc} is enabled but did not start — check 'systemctl status ${svc}'."
    done <<< "$changed"

    # Start what ran before, is enabled and is stopped now (apport): with the
    # configs back it already counts as enabled, so the loop above skips it.
    # Older backups have no list.
    if [[ -f "$1/services_active.txt" ]]; then
        if current=$(active_units) \
           && changed=$(only_in "$1/services_active.txt" <(printf '%s\n' "$current")); then
            while read -r svc; do
                [[ -n "$svc" ]] && grep -qxF -- "$svc" "$1/services_enabled.txt" || continue
                log_info "Starting: $svc"
                systemctl start "$svc" >/dev/null 2>&1 \
                    || log_warn "${svc} was running before but did not start — check 'systemctl status ${svc}'."
            done <<< "$changed"
        else
            log_error "Could not list the running services — what the apply stopped stays stopped."
            rc=1
        fi
    fi

    [[ "$rc" -ne 0 ]] || log_info "Service states restored"
    return "$rc"
}

# Revert the hardening changes recorded in a backup: restore config files,
# reinstall packages the hardening removed, and restore service enable/disable
# state. Deliberately does NOT remove any package or the OpenSCAP tooling —
# --unapply only undoes the settings the hardening wrote. (Use --uninstall to
# also remove OpenSCAP afterwards.) A failed step never stops the later ones — a
# locked-out box needs all it can get — but sets REVERT_FAILED for the caller.
revert_hardening() {
    local backup_dir="$1"
    local rollback_hook; rollback_hook=$(awk -F'=' '/^hook_rollback/{print $2}' "${backup_dir}/manifest.conf")
    local configs_ok=false
    REVERT_FAILED=false
    local grub_before; grub_before=$(grub_defaults)
    # The marker is set before the file comes back: a run killed between the two
    # would otherwise find no difference next time.
    local grub_owed=false
    [[ ! -f "${backup_dir}/grub_pending" ]] || grub_owed=true
    if [[ "$PKG_MANAGER" == "apt-get" || "$PKG_MANAGER" == zypper ]]; then
        : > "${backup_dir}/grub_pending" || log_warn "Could not write the GRUB marker."
    fi

    # Before anything is restored: a dead apply's changes are told from the state now.
    if [[ -f "${backup_dir}/pending_services.txt" ]]; then
        log_warn "An apply did not finish — what was added since it started is undone as its work."
        if ! record_changes "$backup_dir"; then
            log_error "Could not work out what that apply added — its services may stay enabled."
            REVERT_FAILED=true
        fi
    fi

    # Restore config files to their EXACT backed-up state. Plain `tar x` only
    # overwrites/adds files, so anything the hardening *created* in a backed-up
    # directory (e.g. /etc/modprobe.d/cramfs.conf, new /etc/sysctl.d drop-ins)
    # would survive and keep the system hardened. So we extract to a staging
    # dir and, per backed-up path, delete files that are no longer in the backup
    # before copying the originals back.
    if [[ -f "${backup_dir}/configs.tar.gz" ]]; then
        local tmp; tmp=$(mktemp -d)
        local err="$tmp/.errors"
        if tar xzf "${backup_dir}/configs.tar.gz" -C "$tmp" 2>"$err"; then
            : > "$err"
            local path rel src f
            if [[ ! -f "${backup_dir}/files_after.txt" ]]; then
                log_warn "No list of what the apply created — files added since the backup are removed too."
            fi
            for path in $BACKUP_DIRS; do
                rel="${path#/}"
                src="$tmp/$rel"
                if [[ ! -e "$src" && ! -L "$src" ]]; then
                    grep -qxF "$path" "${backup_dir}/absent_paths.txt" 2>/dev/null || continue
                    # Hardening created it (cron.allow). A package's own file stays:
                    # unapply keeps added packages.
                    if [[ ! -d "$path" || -L "$path" ]]; then
                        if [[ -f "$path" || -L "$path" ]] \
                           && apply_created "$backup_dir" "$path" \
                           && ! pkg_owns "$path" \
                           && ! pkg_generated "$path"; then
                            rm -f "$path" 2>>"$err" || true
                        fi
                        continue
                    fi
                    # A directory (/etc/audit, when the apply installed auditd) takes
                    # the loop below. Package files stay there even if hardened: without
                    # auditd.conf the next apply writes one that lacks log_file.
                fi
                if [[ -d "$src" || ! -e "$src" && ! -L "$src" ]]; then
                    # Remove files the apply added (see apply_created).
                    if [[ -d "$path" ]]; then
                        while IFS= read -r -d '' f; do
                            if [[ -e "$src/${f#"$path"/}" || -L "$src/${f#"$path"/}" ]] \
                               || ! apply_created "$backup_dir" "$f"; then continue; fi
                            # Added packages stay, and so do their files; in /etc
                            # only the ones the hardening did not write to.
                            if [[ "$f" == /usr/* || ! -d "$src" ]] && pkg_owns "$f"; then continue; fi
                            if pkg_pristine "$f"; then continue; fi
                            if pkg_generated "$f"; then continue; fi
                            # Made by the package's install script, included by its
                            # profile: without it apparmor.service fails at boot.
                            if [[ "$f" == /etc/apparmor.d/local/* ]] \
                               && pkg_owns "/etc/apparmor.d/${f##*/}"; then continue; fi
                            rm -f "$f" 2>>"$err" || true
                        done < <(find "$path" -type f ! -name "$OWN_FILES" -print0 2>>"$err")
                    fi
                    [[ -d "$src" ]] || continue
                    mkdir -p "$path"
                    # --remove-destination: apply may have turned a file into a
                    # symlink (authselect). Writing through it, then deleting the
                    # target, leaves PAM dangling and locks everyone out.
                    cp -a --remove-destination "$src/." "$path/" 2>>"$err" || true
                else
                    cp -a --remove-destination "$src" "$path" 2>>"$err" || true
                fi
            done
            # PAM profile of a package that stays (pwquality): unseen, the next
            # pam-auth-update would turn it on by itself.
            if [[ -f "$tmp/var/lib/pam/seen" ]]; then
                for f in /usr/share/pam-configs/*; do
                    [[ -f "$f" && ! -e "$tmp$f" ]] || continue
                    grep -qxF -- "${f##*/}" /var/lib/pam/seen \
                        || echo "${f##*/}" 2>>"$err" >> /var/lib/pam/seen || true
                done
            fi
            # Links hardening left: unit masks, and links whose target went away
            # above (so after the loop). Any other new link stays — it may be the
            # enable link of an app installed since. So does a mask set since.
            for path in $BACKUP_DIRS; do
                [[ -d "$path" ]] || continue
                [[ -d "$tmp$path" ]] || grep -qxF "$path" "${backup_dir}/absent_paths.txt" 2>/dev/null || continue
                # rc?.d: disabling renames S01x to K01x, a valid link — so all.
                local stray=(\( -lname /dev/null -o -xtype l \))
                [[ "$path" != /etc/rc?.d ]] || stray=()
                while IFS= read -r -d '' f; do
                    [[ -L "$tmp$f" || -e "$tmp$f" ]] \
                        || ! apply_created "$backup_dir" "$f" || rm -f "$f" 2>>"$err" || true
                done < <(find "$path" -type l "${stray[@]}" -print0 2>>"$err")
            done
            if [[ -s "$err" ]]; then
                log_error "Some config files could not be restored:"
                sed 's/^/    /' "$err" >&2
            else
                configs_ok=true
                log_info "Config files restored"
            fi

            # CRITICAL on SELinux systems (RHEL/Rocky/Alma): a tar/cp restore does
            # not carry SELinux contexts, so restored files come back mislabeled —
            # which on an enforcing system can freeze boot ("Failed to initialize
            # SELinux support"). Reset the contexts of the restored paths from the
            # policy's file_contexts.
            if command -v restorecon &>/dev/null \
               && [[ "$(getenforce 2>/dev/null)" != "Disabled" ]]; then
                log_info "Restoring SELinux contexts..."
                local rp
                for rp in $BACKUP_DIRS; do
                    [[ -e "$rp" ]] || continue
                    if ! restorecon -RF "$rp" 2>"$err"; then
                        log_error "Wrong SELinux labels may be left on ${rp} — do NOT reboot before 'restorecon -RF ${rp}' works:"
                        sed 's/^/    /' "$err" >&2
                        REVERT_FAILED=true
                    fi
                done
            fi
        else
            log_error "Could not extract the config archive — no config file was restored:"
            sed 's/^/    /' "$err" >&2
        fi
        rm -rf "$tmp"
    else
        log_error "No config archive in backup — no config file was restored."
    fi
    [[ "$configs_ok" == true ]] || REVERT_FAILED=true

    # apt, zypper: grub.cfg is generated from the file just restored. The marker makes
    # a second --unapply retry after a failed run.
    local mkgrub=(update-grub)
    if [[ "$PKG_MANAGER" == zypper ]]; then mkgrub=(grub2-mkconfig -o /boot/grub2/grub.cfg); fi
    if [[ "$PKG_MANAGER" == "apt-get" || "$PKG_MANAGER" == zypper ]]; then
        if [[ "$grub_owed" == false && "$(grub_defaults)" == "$grub_before" ]]; then
            rm -f "${backup_dir}/grub_pending"
        elif "${mkgrub[@]}" >/dev/null 2>&1; then
            rm -f "${backup_dir}/grub_pending"
            log_info "GRUB configuration regenerated"
        else
            log_error "${mkgrub[0]} failed — the hardened boot settings are still in grub.cfg"
            REVERT_FAILED=true
        fi
    fi
    if [[ -f "${backup_dir}/kernel_args.txt" ]]; then
        if restore_kernel_args "$backup_dir"; then
            log_info "Kernel arguments restored"
        else
            log_error "grubby could not restore the kernel arguments"
            REVERT_FAILED=true
        fi
    fi
    if [[ -f "${backup_dir}/fcontext_added.txt" ]]; then
        if restore_fcontext "$backup_dir"; then
            log_info "SELinux file context rules restored"
        else
            log_error "Could not remove the SELinux file context rules the apply added — see 'semanage fcontext -l -C'"
            REVERT_FAILED=true
        fi
    fi

    # Only with /etc/pam.d back: hardened su rules still name the group.
    if [[ "$configs_ok" == true && -f "${backup_dir}/sugroup_created" ]] && sugroup_unused; then
        if groupdel sugroup; then
            log_info "Removed the empty sugroup group"
        else
            log_error "Could not remove the sugroup group"
            REVERT_FAILED=true
        fi
    fi

    if [[ -f "${backup_dir}/password_aging.txt" ]] && ! restore_aging "$backup_dir"; then
        REVERT_FAILED=true
    fi

    if [[ -f "${backup_dir}/accounts_changed.txt" ]]; then
        local back
        if back=$(restore_accounts "$backup_dir"); then
            log_info "Account shells and password locks restored (${back} changed)"
        else
            log_error "Some account shells or password locks could not be restored."
            REVERT_FAILED=true
        fi
    fi

    if [[ -f "${backup_dir}/groups_removed.txt" ]]; then
        local members
        if members=$(restore_groups "$backup_dir"); then
            log_info "Group members restored (${members} added back)"
        else
            log_error "Some group members could not be restored."
            REVERT_FAILED=true
        fi
    fi

    if [[ -f "${backup_dir}/perms.jsonl" ]]; then
        local roots changed; mapfile -t roots < <(log_and_home_paths)
        if changed=$(perms restore "${backup_dir}/perms.jsonl" "${roots[@]}"); then
            log_info "Log, init and boot file permissions restored (${changed} changed)"
        else
            log_error "Some log, init or boot file permissions could not be restored."
            REVERT_FAILED=true
        fi
    fi

    if [[ -f "${backup_dir}/account_perms.txt" ]]; then
        local accounts
        if accounts=$(restore_account_perms "${backup_dir}/account_perms.txt"); then
            log_info "Account file permissions restored (${accounts} changed)"
        else
            log_error "Could not restore the permissions of /etc/passwd, shadow or group."
            REVERT_FAILED=true
        fi
    fi

    # Reinstall packages the hardening removed. Packages the hardening *added*
    # are left in place — unapply must not delete applications.
    if [[ -f "${backup_dir}/packages.txt" ]]; then
        log_info "Checking for packages removed by hardening..."
        # An apply stopped by a signal or --timeout can leave dpkg half-way, and
        # apt-get then refuses to install anything.
        if [[ "$PKG_MANAGER" == "apt-get" && -n "$(dpkg --audit 2>/dev/null || true)" ]]; then
            log_info "Finishing an interrupted package configuration..."
            DEBIAN_FRONTEND=noninteractive dpkg --force-confdef --force-confold --configure -a \
                </dev/null >/dev/null 2>&1 \
                || log_warn "dpkg --configure -a failed — run it by hand to see why."
        fi
        local cur_pkgs; cur_pkgs=$(mktemp)
        local removed=() gone=""
        if snapshot_packages > "$cur_pkgs" \
           && gone=$(only_in "${backup_dir}/packages.txt" "$cur_pkgs" \
                        | if [[ -f "${backup_dir}/packages_removed.txt" ]]; then
                              grep -xFf "${backup_dir}/packages_removed.txt" || true
                          else cat; fi); then
            [[ -z "$gone" ]] || mapfile -t removed <<< "$gone"
        else
            log_error "Could not list the installed packages — removed ones were not reinstalled."
            REVERT_FAILED=true
        fi
        if [[ ${#removed[@]} -gt 0 ]]; then
            log_info "Reinstalling ${#removed[@]} package(s): ${removed[*]}"
            if ! pkg_install "${removed[@]}" 2>/dev/null; then
                log_error "Some packages could not be reinstalled (check network/repos)"
                REVERT_FAILED=true
            fi
            if ! restore_rpmsave "$backup_dir" "${removed[@]}"; then REVERT_FAILED=true; fi
        else
            log_info "No removed packages to reinstall."
        fi
        rm -f "$cur_pkgs"
    fi

    if [[ "$configs_ok" == true ]] && ! restore_added_conffiles "$backup_dir"; then REVERT_FAILED=true; fi

    if [[ -f "${backup_dir}/services_enabled.txt" ]] && ! restore_services "$backup_dir"; then
        REVERT_FAILED=true
    fi

    # Reload system. (xargs cannot invoke a shell function — the previous
    # `| xargs -I{} log_info` only ever printed an xargs error to stderr.)
    restore_sysctl "$backup_dir"
    local reloaded; reloaded=$(sysctl --system 2>/dev/null | grep -c 'Applying' || true)
    log_info "sysctl: ${reloaded:-0} settings reloaded"
    systemctl daemon-reload 2>/dev/null && log_info "systemd daemon reloaded" || true

    for svc in sshd ssh auditd postfix; do
        systemctl is-active "$svc" &>/dev/null \
            && systemctl restart "$svc" 2>/dev/null \
            && log_info "Restarted: $svc" || true
    done

    # Rollback hook (read from manifest so it's the hook that was set at install time)
    if [[ -n "$rollback_hook" ]]; then run_hook "$rollback_hook" "on_rollback"; fi

    # The marker follows the configs: back to what it was at backup time, or kept
    # when they did not come back, so the next apply cannot adopt this state.
    if [[ "$configs_ok" == true ]]; then
        local level; level=$(sed -n 's/^applied_level=//p' "${backup_dir}/manifest.conf")
        if [[ -n "$level" ]]; then
            echo "$level" > "$STATE_FILE"
            log_warn "This backup was taken on an already hardened system (${level}) — it is still hardened."
        else
            rm -f "$STATE_FILE" 2>/dev/null || true
        fi
    fi
    # Reverted: a dead run's note is spent, and would list later files as its own.
    if [[ "$REVERT_FAILED" == false ]]; then rm -f "${backup_dir}/files_pending.txt"; fi
    return 0
}

run_unapply() {
    log_section "Reverting Hardening"
    lock_run

    local backup_dir
    if ! backup_dir=$(latest_backup_dir "$UNAPPLY_FROM"); then
        log_error "No usable backup found at ${BACKUP_BASE}/${UNAPPLY_FROM:-latest}"
        local avail; avail=$(find "$BACKUP_BASE" -mindepth 2 -maxdepth 2 -name manifest.conf \
                              -printf '%h\n' 2>/dev/null | xargs -r -n1 basename | sort -r)
        if [[ -n "$avail" ]]; then
            echo "  Available backups (newest first):"
            echo "$avail" | sed 's/^/    /'
        else
            echo "  Run --apply first."
        fi
        exit 1
    fi

    local ts; ts=$(awk -F'=' '/^timestamp/{print $2}' "${backup_dir}/manifest.conf")
    if [[ -z "$UNAPPLY_FROM" ]] && ! needs_revert; then
        log_error "No hardening is recorded on this system — nothing was changed."
        echo "  The last backup (${ts}) would overwrite every config change made since."
        echo -e "  To restore it anyway: ${BOLD}sudo ${SELF_CMD} --unapply --from $(basename "$backup_dir")${NC}"
        exit 1
    fi
    use_backup_profile "$backup_dir"
    log_info "Restoring from: $ts"
    confirm "Continue?" || { log_warn "Aborted."; exit 0; }

    pkg_lock_check "$PKG_MANAGER" false
    save_current_configs "$backup_dir" || confirm "Revert without a copy of the current config?" \
        || { log_warn "Aborted."; exit 0; }
    survive_hangup
    revert_hardening "$backup_dir"

    if [[ "$REVERT_FAILED" == true ]]; then
        log_error "Revert INCOMPLETE — see the errors above. The backup is kept: ${backup_dir}. Fix the cause, then run --unapply --from $(basename "$backup_dir")."
        exit 1
    fi
    cancel_deadman
    log_info "Revert complete. OpenSCAP stays installed — use --uninstall to remove it."
    log_warn "A reboot is strongly recommended."
}

# ── Uninstall ─────────────────────────────────────────────────────────────────

run_uninstall() {
    log_section "Reverting Hardening + Removing OpenSCAP/Lynis"
    echo -e "  ${YELLOW}${BOLD}WARNING:${NC} Hardening settings will be reverted first, then"
    echo -e "  OpenSCAP, SCAP content and Lynis packages will be removed."
    echo -e "  You will no longer be able to run ${BOLD}--scan${NC} or ${BOLD}--apply${NC}."
    echo ""
    lock_run
    confirm "Continue?" || { log_warn "Aborted."; exit 0; }
    survive_hangup

    # Without the packages a scheduled scan could only fail.
    if scan_scheduled; then
        if remove_schedule; then log_info "Scheduled scan removed."
        else log_warn "Could not remove the scan timer — run --unschedule."; fi
    fi

    # These need nothing of ours to run; dropping them would silently end patching.
    if [[ -e "$UPDATE_APT_CONF" || -e "${DEADMAN_DIR}/${UPDATE_UNIT}.timer" ]]; then
        log_info "Automatic security updates stay on — --auto-updates off removes them."
    fi

    # Step 1: revert hardening settings (if a backup exists).
    local backup_dir
    if ! needs_revert; then
        log_warn "No hardening is recorded on this system — skipping settings revert, removing packages only."
    elif backup_dir=$(latest_backup_dir); then
        local ts; ts=$(awk -F'=' '/^timestamp/{print $2}' "${backup_dir}/manifest.conf")
        echo ""
        log_info "Reverting hardening from: $ts"
        use_backup_profile "$backup_dir"
        pkg_lock_check "$PKG_MANAGER" false
        save_current_configs "$backup_dir" || confirm "Revert without a copy of the current config?" \
            || { log_warn "Aborted."; exit 0; }
        revert_hardening "$backup_dir"
        if [[ "$REVERT_FAILED" != true ]]; then cancel_deadman; fi
    else
        log_warn "No backup found — skipping settings revert, removing packages only."
    fi

    # Step 2: remove the OpenSCAP tooling.
    echo ""
    log_info "Removing OpenSCAP/Lynis packages..."

    local lynis_rm=""
    command -v lynis &>/dev/null && lynis_rm="$LYNIS_PKG"

    # Note: stderr is intentionally NOT suppressed — a silent `|| true` here
    # once masked an apt-lock failure and reported a removal that never happened.
    local rc=0
    # shellcheck disable=SC2086
    case "$PKG_MANAGER" in
        apt-get)
            apt-get remove -y $OSCAP_PKG $SSG_PKG $lynis_rm || rc=$?
            apt-get autoremove -y || true
            ;;
        dnf)
            dnf remove -y $OSCAP_PKG $SSG_PKG $lynis_rm || rc=$?
            ;;
        zypper)
            zypper remove -y $OSCAP_PKG $SSG_PKG $lynis_rm || rc=$?
            ;;
    esac

    if [[ $rc -ne 0 ]]; then
        log_error "Package removal failed (exit $rc) — packages may still be installed."
        exit "$rc"
    fi
    log_info "OpenSCAP/Lynis packages removed."
    if [[ "$REVERT_FAILED" == true ]]; then
        log_error "Hardening was NOT fully reverted — see the errors above. Fix the cause, then run --unapply --from $(basename "$backup_dir")."
        exit 1
    fi
    log_warn "A reboot is strongly recommended."
}

# ── Cleanup ───────────────────────────────────────────────────────────────────

# Every `|| true`: a failing EXIT trap must not overwrite the script's exit status.
cleanup() {
    local rc=$?
    # A signalled run must not leave its scan or remediation running as root.
    local job
    for job in $(jobs -pr); do
        kill "$job" 2>/dev/null || true
        wait "$job" 2>/dev/null || true
    done
    # A subshell, so nothing in it can change the exit status or skip the rest.
    ( append_history ) || true
    [[ -d "${TMP_DIR:-}" ]] && rm -rf "$TMP_DIR" || true
    _logf END "exit ${rc}"
    # Wait for the relay, or the last lines can be lost when the session closes.
    if [[ ${#RELAY_PIDS[@]} -gt 0 ]]; then
        exec >&- 2>&- || true
        # set -e exiting inside a redirected command leaves bash's saved copy of
        # the relay pipe open, and tee would never see EOF.
        local fd
        for fd in /proc/$$/fd/*; do
            fd="${fd##*/}"
            if [[ "$fd" -gt 2 && -p "/proc/$$/fd/${fd}" ]]; then exec {fd}>&- || true; fi
        done
        wait "${RELAY_PIDS[@]}" || true
    fi
}

# Persistent trace of what a run did — the only record an apply from cron or
# the dead-man timer leaves. Root-only (0700/0600); never fatal; newest 100 kept.
# Under /var/lib, not /var/log: Ubuntu's /var/log is root:syslog 0775, and no
# path check inside a directory someone else can write to is race-free (v1.11.0
# needed three rounds of fixes there). Every directory above this one is root's.
open_run_log() {
    # shellcheck disable=SC2174  # 0700 is meant for logs/ only; its parents stay 0755
    mkdir -p -m 700 "$LOG_DIR" 2>/dev/null || return 0
    local f fd="" old_umask
    f="${LOG_DIR}/run-$(date +%Y%m%d_%H%M%S)-$$.log"
    old_umask=$(umask); umask 077
    { exec {fd}>>"$f"; } 2>/dev/null || fd=""
    umask "$old_umask"
    [[ -n "$fd" ]] || return 0
    LOG_FD="$fd"
    printf '# hardenix %s on %s\n# args: %s\n' "$SCRIPT_VERSION" \
        "$(hostname 2>/dev/null || echo '?')" "$*" 1>&"$LOG_FD" 2>/dev/null || true
    find "$LOG_DIR" -maxdepth 1 -type f -name 'run-*.log' -printf '%f\n' 2>/dev/null \
        | sort -r | tail -n +101 | sed "s|^|${LOG_DIR}/|" | xargs -r -d '\n' rm -f || true
    return 0
}
trap cleanup EXIT
# Without these the EXIT trap sees $? = 0 and logs a killed run as a success.
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 141' PIPE
trap 'exit 143' TERM

# Backups made before v1.11.5 were world-readable, SSH host keys included.
# Runs in every mode: a box that is only ever scanned from now on leaks too.
lock_down_backups() {
    find "$BACKUP_BASE" -mindepth 1 -maxdepth 1 -type d -name '20*_*' -perm /077 \
        -exec chmod 700 {} + 2>/dev/null || true
}

# ── Main ──────────────────────────────────────────────────────────────────────

main() {
    detect_term_rows        # before anything runs inside $( ) — see the function
    # parse_args() before banner(): --help and usage errors then start at the top
    # of the screen instead of below the logo, which is what makes them readable
    # on a console with no scrollback.
    parse_args "$@"
    banner
    check_root "$@"
    open_run_log "$@"
    lock_down_backups
    detect_distro
    resolve_profile

    case "$MODE" in
        install)          run_install_deps all;      return ;;
        install_openscap) run_install_deps openscap; return ;;
        install_lynis)    run_install_deps lynis;    return ;;
    esac

    # --last only reads files in REPORT_DIR; it needs neither a profile, nor
    # oscap, nor PyYAML, so dispatch it before any of that is required.
    if [[ "$MODE" == "show_last" ]]; then
        run_show_last
        return
    fi

    if [[ "$MODE" == "diff" ]]; then
        run_diff
        return
    fi

    if [[ "$MODE" == "confirm" ]]; then
        run_confirm
        return
    fi

    if [[ "$MODE" == "unschedule" ]]; then
        run_unschedule
        return
    fi

    check_pyyaml
    parse_conf

    # CVE scan needs only oscap + the OVAL feed — skip the XCCDF/profile prep.
    if [[ "$MODE" != "unapply" && "$MODE" != "uninstall" \
          && "$MODE" != "scan_cve" && "$MODE" != "fix_cve" && "$MODE" != "scan_lynis" \
          && "$MODE" != "auto_updates" ]]; then
        # Service protection only matters for --apply (it stops hardening from
        # removing/disabling a running service). --scan is read-only, so don't
        # prompt there — just report the real compliance state.
        if [[ "$MODE" == "apply" ]]; then
            detect_active_services
        fi
        check_dependencies
        validate_profile
        if [[ "$MODE" == "apply" ]]; then limit_severity; protect_sudo; protect_ssh_keys; protect_su; protect_password_age; fi
        setup_tailoring
    fi

    # The single-layer scans record their numbers for history.jsonl; --scan sets
    # this up itself. The echo claims disk space now: a full /tmp must cost the
    # history line, not the scan.
    case "$MODE" in
        scan_compliance|scan_cve|scan_lynis)
            if ensure_tmpdir && echo > "${TMP_DIR}/posture.stats"; then
                POSTURE_STATS="${TMP_DIR}/posture.stats"
            else
                log_warn "No scratch file in /tmp — this scan will not be recorded in history.jsonl." >&2
            fi ;;
    esac

    case "$MODE" in
        scan)                 run_scan_full ;;
        scan_compliance)      run_scan ;;
        scan_lynis)           run_scan_lynis ;;
        scan_cve)             run_scan_cve; enforce_fail_on ;;
        schedule)             run_schedule ;;
        fix_cve)              run_fix_cve ;;
        auto_updates)         run_auto_updates ;;
        apply)                run_apply ;;
        unapply)              run_unapply ;;
        uninstall)            run_uninstall ;;
    esac
}

main "$@"
