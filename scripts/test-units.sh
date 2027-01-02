#!/bin/bash
# Unit tests for the functions of linuxharden.sh that need no root and change nothing.
# Usage: bash scripts/test-units.sh   (bash, python3 + PyYAML)
# Everything that writes to the system is tested on the VMs instead.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK=$(mktemp -d) || exit 1
trap 'rm -rf "$WORK"' EXIT

# The script without its last line, the call to main.
[[ "$(tail -n 1 "$ROOT/linuxharden.sh")" == 'main "$@"' ]] || { echo "linuxharden.sh does not end in main"; exit 1; }
sed '$d' "$ROOT/linuxharden.sh" > "$WORK/lib.sh"

passed=0 failed=0
# check <name> <exit code> <text the output must contain> <command...>
# Runs in a fresh bash, with set -e active like in a real run.
check() {
    local name=$1 want_rc=$2 want=$3 out rc
    shift 3
    out=$(WORK="$WORK" ROOT="$ROOT" bash -c '
        source "$WORK/lib.sh"; trap - EXIT
        TMP_DIR=$(mktemp -d "$WORK/run.XXXXXX")
        source "$WORK/cases.sh"
        "$@"' _ "$@" 2>&1)
    rc=$?
    if [[ $rc -eq $want_rc && "$out" == *"$want"* ]]; then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
        printf 'FAIL %s\n  wanted exit %s and: %s\n  got exit %s:\n%s\n' "$name" "$want_rc" "$want" "$rc" "$out" | cat -v
    fi
}

# ── Fixtures and wrappers that print the state a function leaves behind ───────
cat > "$WORK/cases.sh" <<'EOF_CASES'
# file_list <died runs> — apply, admin adds a file, dead applies, optional full one;
# prints what --unapply may delete.
file_list() {
    local o b f; o=$(mktemp -d "$TMP_DIR/o.XXXXXX"); b=$(mktemp -d "$TMP_DIR/b.XXXXXX")
    echo /e/base > "$o/files_before.txt"; printf '/e/base\n/e/first\n' > "$o/files_after.txt"
    printf '/e/base\n/e/first\n/e/admin\n' > "$b/files_before.txt"
    hold_file_list "$o" "$b"                          # this run dies and leaves /e/dead
    if [[ "$1" == rerun ]]; then
        printf '/e/base\n/e/first\n/e/admin\n/e/dead\n' > "$b/files_before.txt"
        hold_file_list "$o" "$b"
        printf '/e/base\n/e/first\n/e/admin\n/e/dead\n/e/second\n' > "$b/files_after.txt"
        add_to_file_list "$o" "$b"
    fi
    for f in base first admin dead second; do
        if apply_created "$o" "/e/$f"; then printf '%s ' "$f"; fi
    done; echo .
}
# dead_apply <died | rerun> — an apply dies after enabling b.service and changing the
# rest; then a second apply finishes (rerun), or not. Prints what --unapply would read.
dead_apply() {
    local o b; o=$(mktemp -d "$TMP_DIR/o.XXXXXX"); b=$(mktemp -d "$TMP_DIR/b.XXXXXX")
    PKG_MANAGER=dnf SVC="a.service" KARGS="ro" FC="" GROUP=false
    enabled_services() { printf '%s\n' $SVC; }
    kernel_args() { printf '%s\n' $KARGS; }
    fcontext_rules() { printf '%s' "$FC"; }
    sugroup_exists() { [[ "$GROUP" == true ]]; }
    ACC=$'svc:/bin/bash:0\nown:/bin/sh:0'
    account_state() { printf '%s\n' "$ACC"; }
    GRP=$'sugroup:alice\nshadow:bob'
    group_members() { printf '%s\n' "$GRP"; }
    enabled_services > "$o/services_enabled.txt"
    note_before "$o" "$o"
    SVC="a.service b.service" KARGS="ro audit=1" FC="/x system_u:object_r:a_t:s0" GROUP=true
    ACC=$'svc:/sbin/nologin:1\nown:/bin/sh:0\nadded:/bin/sh:0'
    GRP=""
    if [[ "$1" == rerun ]]; then
        enabled_services > "$b/services_enabled.txt"
        note_before "$o" "$b"
        SVC="a.service b.service c.timer"
    fi
    record_changes "$o"
    echo "services=$(only_in "$o/services_enabled_after.txt" "$o/services_enabled.txt" | tr '\n' ' ')"
    echo "kargs=$(cut -f1 "$o/kernel_args.txt") fc=$(cut -f1 "$o/fcontext_added.txt")"
    echo "accounts=$(tr '\n' ' ' < "$o/accounts_changed.txt")"
    echo "groups=$(tr '\n' ' ' < "$o/groups_removed.txt")"
    [[ ! -f "$o/sugroup_created" ]] || echo sugroup
    echo "notes=$(find "$o" -name 'pending_*' | wc -l)"
}
backup() { # <ok | fail | empty> for systemctl, then for the package query
    sed -e "s|^readonly BACKUP_BASE=.*|readonly BACKUP_BASE=$TMP_DIR|" -e "s|^readonly STATE_FILE=.*|readonly STATE_FILE=$TMP_DIR/state|" "$WORK/lib.sh" > "$TMP_DIR/lib.sh"
    SVC=$1 PKG=$2 bash -c 'source "$1"; trap - EXIT
        answer() { case $1 in ok) echo "$2" ;; fail) return 1 ;; esac; }
        systemctl() { answer "$SVC" a.service; }; rpm() { answer "$PKG" bash; }
        backed_files() { :; }; log_and_home_paths() { :; }; perms() { :; }; account_perms() { :; }; password_aging() { :; }
        PKG_MANAGER=dnf BACKUP_DIRS= EXCLUSION_PATHS= EXCLUSION_SERVICES= BACKUP_KEEP=0
        CONF_FILE=$1 DISTRO_PRETTY=x DISTRO_ID=x DISTRO_VERSION=1 PROFILE_ID=x ACTIVE_PROFILE_ID=x
        ENV_PROFILE=x XML_PATH=x HOOK_ROLLBACK=
        if ! create_backup >/dev/null; then echo refused; else echo accepted; fi
        [[ -L "$BACKUP_BASE/latest" ]] && echo latest || echo no-latest' _ "$TMP_DIR/lib.sh"
}
first_apply_died() { # the original backup has no lists: the first apply died, this one finishes
    local o b; o=$(mktemp -d "$TMP_DIR/o.XXXXXX"); b=$(mktemp -d "$TMP_DIR/b.XXXXXX")
    printf '/e/base\n' > "$o/files_before.txt"
    printf '/e/base\n/e/dead\n' > "$b/files_before.txt"; printf '/e/base\n/e/dead\n/e/second\n' > "$b/files_after.txt"
    add_to_file_list "$o" "$b"
    for f in dead second later; do
        if apply_created "$o" "/e/$f"; then printf '%s ' "$f"; fi
    done; echo .
    printf 'by-dead\nby-second\nkept\n' > "$o/packages.txt"; printf 'by-second\nkept\n' > "$b/packages.txt"
    snapshot_packages() { echo kept; }
    record_removed "$b" "$o"; echo "removed=$(tr '\n' ' ' < "$o/packages_removed.txt")"
}
removed_query_fails() { # the package query fails after the apply
    local b=$TMP_DIR; echo bash > "$b/packages.txt"; PKG_MANAGER=dnf; rpm() { return 1; }
    record_removed "$b" || echo failed
    [[ ! -f "$b/packages_removed.txt" ]] && echo no-list
}
layers() { # the optional layers of --scan, each failing half-way
    run_scan() { :; }; print_posture_summary() { :; }; enforce_fail_on() { :; }; command() { :; }
    run_scan_lynis() { false; echo lynis-went-on; }
    run_scan_cve() { false; echo cve-went-on; }
    PKG_MANAGER=dnf; run_scan_full; echo done
}
grubby_fails() { # <note | restore>
    PKG_MANAGER=dnf; command() { :; }; grubby() { return 1; }
    echo a.service > "$TMP_DIR/services_enabled.txt"; printf 'audit=1\t\n' > "$TMP_DIR/kernel_args.txt"
    sugroup_exists() { :; }; fcontext_rules() { :; }; account_state() { :; }; group_members() { :; }
    if [[ $1 == note ]]; then note_before "$TMP_DIR" "$TMP_DIR" && echo ok || echo failed
    else restore_kernel_args "$TMP_DIR" && echo ok || echo failed; fi
}
feed_unmovable() { # <url suffix>
    curl() { : > "${@: -1}"; }; mv() { return 1; }; python3() { cat >/dev/null; }
    download_oval_feed "https://x/f$1" "$TMP_DIR/feed" && echo ready || echo failed
}
conffiles_query_fails() {
    PKG_MANAGER=dnf BACKUP_DIRS=/etc; echo bash > "$TMP_DIR/packages.txt"
    tar czf "$TMP_DIR/configs.tar.gz" -C "$TMP_DIR" packages.txt
    added_conffiles() { return 1; }
    restore_added_conffiles "$TMP_DIR" && echo ok || echo failed
}
rpmsave_query_fails() {
    PKG_MANAGER=dnf BACKUP_DIRS=/etc; rpm() { return 1; }
    restore_rpmsave "$TMP_DIR" pkg && echo ok || echo failed
}
services_back() { # <ok | list | disable | enable | gone | stop | stopped>
    printf 'was.service\n' > "$TMP_DIR/services_enabled.txt"
    printf 'added.service\nwas.service\n' > "$TMP_DIR/services_enabled_after.txt"
    F=$1
    enabled_services() { [[ $F != list ]] && echo added.service; }
    # stopped: the restored configs already show was.service as enabled; apply had stopped it.
    if [[ $F == stopped ]]; then
        enabled_services() { printf 'added.service\nwas.service\n'; }
        printf 'static.service\nwas.service\n' > "$TMP_DIR/services_active.txt"
    fi
    active_units() { :; }
    systemctl() {
        case $1 in
            start)   echo "started $2" >> "$TMP_DIR/did" ;;
            disable) [[ $F != disable ]] ;;
            enable)  [[ $F != enable && $F != gone ]] && echo "enabled $2" >> "$TMP_DIR/did" ;;
            cat)     [[ $F != gone ]] ;;
            stop)    [[ $F != stop ]] ;;
        esac
    }
    restore_services "$TMP_DIR" && echo ok || echo failed
    cat "$TMP_DIR/did" 2>/dev/null || true
}
aging_query_fails() {
    echo 'admin:0:99999:7:' > "$TMP_DIR/password_aging.txt"
    password_aging() { return 1; }; chage() { echo CHAGE; }
    restore_aging "$TMP_DIR" && echo ok || echo failed
}
grub_interrupted() { # update-grub is killed, then --unapply runs again
    PKG_MANAGER=apt-get BACKUP_DIRS=; : > "$TMP_DIR/manifest.conf"
    local g=$TMP_DIR/g; echo hardened > "$g"
    grub_defaults() { cat "$g"; }
    restore_added_conffiles() { :; }; systemctl() { return 1; }; sysctl() { :; }
    # first run: the configs come back, then it dies inside update-grub
    tar czf "$TMP_DIR/configs.tar.gz" -C "$TMP_DIR" manifest.conf
    tar() { echo restored > "$g"; command tar "$@"; }
    ( update-grub() { exit 9; }; revert_hardening "$TMP_DIR" ) >/dev/null 2>&1 || true
    tar() { command tar "$@"; }
    update-grub() { echo REGENERATED >> "$TMP_DIR/did"; }
    ( revert_hardening "$TMP_DIR" ) >/dev/null 2>&1 || true
    cat "$TMP_DIR/did"
}
sysctl_back() { # apply sets two keys; one is changed by the admin afterwards
    local -A K=([net.a]=0 [net.b]=$'1\t2' [net.c]=5)
    sysctl() {
        case $1 in
            -n) [[ -n ${K[$2]+x} ]] && echo "${K[$2]}" ;;
            -qw) [[ ${2%%=*} != "$RO" ]] && K[${2%%=*}]=${2#*=} ;;
        esac
    }
    sysctl_keys() { printf '%s\n' net.a net.b net.c gone.key; }
    printf 'net.a = 0\nnet.b = 1\t2\nnet.c = 5\n' > "$TMP_DIR/pending_sysctl.txt"
    K[net.a]=1 K[net.b]=3 RO=${1:-}
    record_sysctl "$TMP_DIR"
    [[ $1 == admin ]] && K[net.a]=7
    restore_sysctl "$TMP_DIR"
    echo "a=${K[net.a]} b=${K[net.b]} c=${K[net.c]}" | tr '\t' ,
}
backup_profile() { # <ok | broken | conf>
    printf 'saved\n' > "$TMP_DIR/profile.yml"; CONF_FILE=/current LOCAL_CONF= BACKUP_DIRS=/now
    parse_conf() { [[ $(cat "$CONF_FILE") == saved ]] || exit 1; BACKUP_DIRS=/saved; }
    [[ $1 != broken ]] || echo junk > "$TMP_DIR/profile.yml"
    [[ $1 != conf ]] || LOCAL_CONF=/current
    use_backup_profile "$TMP_DIR"; echo "dirs=$BACKUP_DIRS"
}
no_went_on() { local o; o=$(layers 2>&1); [[ $o == *went-on* ]] && echo "$o" || echo .; }
args() { parse_args "$@"; echo "mode=$MODE dry=$DRY_RUN env=$ENV_PROFILE format=$REPORT_FORMAT min=$MIN_SCORE keep=$BACKUP_KEEP/$REPORT_KEEP timeout=$OSCAP_TIMEOUT deadman=$DEADMAN_MIN from=$UNAPPLY_FROM."; }
conf() { # <file> <mode> <level>
    parse_args "--$2" --level "$3"; CONF_FILE=$1; parse_conf
    echo "mode=$MODE id=$PROFILE_ID rules=[$EXCLUSION_RULES] label=[$SEC_LEVEL_LABEL] hook=[$HOOK_PRE]"
}
dirs() { CONF_FILE=$1; parse_conf; echo "dirs=[$BACKUP_DIRS]"; }
audit_rules() { # <installed packages> <install exit code>
    PKG_MANAGER=dnf
    rpm() { [[ " $INSTALLED " == *" $2 "* ]]; }; profile_selects() { :; }
    command() { [[ "$2" != augenrules || " $INSTALLED " == *" audit-rules "* ]]; }
    pkg_install() { return "$RC"; }
    INSTALLED=$1 RC=$2; echo "[$(ensure_audit_rules 2>&1)]"
}
ssh_rules() { # <rules the profile selects> <policy value> — one admin, ed25519 key only
    XML_PATH=$PWD/linuxharden.sh HOME_=$WORK/ssh SELECTED=$1 VALUE=$2
    mkdir -p "$HOME_/.ssh"; echo "ssh-ed25519 AAAA x" > "$HOME_/.ssh/authorized_keys"
    command() { :; }; getent() { echo "admin:x:1000:1000::$HOME_:/bin/sh"; }
    profile_selects() { [[ " $SELECTED " == *" $1 "* ]]; }; crypto_policy_value() { echo "$VALUE"; }
    protect_ssh_keys >/dev/null 2>&1; echo "[${EXCLUSION_RULES//xccdf_org.ssgproject.content_rule_/}]"
}
lockout() { # <PermitRootLogin now> — run without any SSH_* variable, as under sudo
    unset SSH_CONNECTION SSH_CLIENT SSH_TTY
    local now=$1
    sshd() { echo "permitrootlogin $now"; }; profile_selects() { return 0; }; getent() { :; }
    warn_ssh_lockout 2>&1; echo done
}
lockout_admin() { # an admin with a key, sudo from sudoers.d, in no admin group
    HOME_=$WORK/lockout; mkdir -p "$HOME_/.ssh"; echo "ssh-rsa AAAA x" > "$HOME_/.ssh/authorized_keys"
    getent() { [[ $1 == passwd ]] && echo "admin:x:1000:1000::$HOME_:/bin/sh"; }
    sshd() { echo "permitrootlogin yes"; }; profile_selects() { return 0; }; id() { echo admin; }
    sudo() { echo "    (ALL) ALL"; }; has_password() { :; }
    warn_ssh_lockout 2>&1
}
two_admins() { # <protect function> — "pw" has password sudo and no key, "key" has an RSA key and NOPASSWD sudo
    XML_PATH=$ROOT/linuxharden.sh HOME_=$WORK/two; mkdir -p "$HOME_/key/.ssh"; echo "ssh-rsa AAAA x" > "$HOME_/key/.ssh/authorized_keys"
    mkdir -p "$HOME_/ed/.ssh"; echo "ssh-ed25519 AAAA x" > "$HOME_/ed/.ssh/authorized_keys"
    getent() { printf '%s:x:1000:1000::%s:/bin/sh\n' pw "$HOME_/pw" key "$HOME_/key" ed "$HOME_/ed"; }
    sudo() { case ${!#} in pw) echo "    (ALL : ALL) ALL" ;; key) echo "    (ALL) NOPASSWD: ALL" ;; esac; }
    command() { :; }; sshd() { echo "passwordauthentication no"; }; has_password() { [[ $1 == pw ]]; }
    profile_selects() { :; }; crypto_policy_value() { echo FIPS; }
    "$1" 2>&1; echo "[${EXCLUSION_RULES//xccdf_org.ssgproject.content_rule_/}]"
}
deadman_moved() { # arm, delete the checkout, load what the unit would run
    local d=$TMP_DIR/dm; mkdir -p "$d/src" "$d/base" "$d/units"; echo "the profile" > "$d/src/my.yml"
    sed -e "s|^readonly BACKUP_BASE=.*|readonly BACKUP_BASE=$d/base|" \
        -e "s|^readonly DEADMAN_DIR=.*|readonly DEADMAN_DIR=$d/units|" "$WORK/lib.sh" > "$d/src/linuxharden.sh"
    bash -c 'source "$1/src/linuxharden.sh"; trap - EXIT; systemctl() { :; }
        DISTRO_ID=x DISTRO_VERSION=1 CONF_FILE=$1/src/my.yml; arm_deadman 15' _ "$d" >/dev/null 2>&1
    rm -rf "$d/src"
    local run; run=$(sed -n 's|^ExecStart=/bin/bash "\([^"]*\)" --unapply --yes$|\1|p' "$d/units/hardenix-deadman.service")
    bash -c 'source "$1"; trap - EXIT; DISTRO_ID=x DISTRO_VERSION=1 DISTRO_VERSION_MAJOR=1
        resolve_profile >/dev/null; cat "$CONF_FILE"' _ "$run"
}
moved_keys() { # <AuthorizedKeysFile> — a key in ~/.ssh and one under keys/<user>
    local h=$WORK/moved/home; mkdir -p "$h/.ssh" "$WORK/moved/keys"; echo "ssh-rsa AAAA old" > "$h/.ssh/authorized_keys"
    echo "ssh-rsa AAAA new" > "$WORK/moved/keys/admin"
    local line=${1//WORK/$WORK\/moved}
    sshd() { echo "authorizedkeysfile $line"; }
    user_keys admin "$h"; echo .
}
unseen() { # <active services> <sshd -T lines> [sshd -T exit code]
    ACTIVE=$1 LINES_=$2 RC=${3:-0}
    systemctl() { [[ " $ACTIVE " == *" ${!#} "* ]]; }
    command() { :; }; sshd() { echo "$LINES_"; return "$RC"; }
    echo "[$(warn_unseen_logins 2>&1)]"
}
su_rules() { # <selected rules> <groups of "admin"> <its sudo -l line> [accounts with a password]
    XML_PATH=$ROOT/linuxharden.sh HOME_=$WORK/su SELECTED=$1 GROUPS_=$2 SUDO_=$3 PW=${4-root}
    mkdir -p "$HOME_/.ssh"; echo "ssh-rsa AAAA x" > "$HOME_/.ssh/authorized_keys"
    getent() { echo "admin:x:1000:1000::$HOME_:/bin/sh"; }; id() { echo "$GROUPS_"; }
    sudo() { echo "$SUDO_"; }; has_password() { [[ " $PW " == *" $1 "* ]]; }
    profile_selects() { [[ " $SELECTED " == *" $1 "* ]]; }; profile_value() { echo sugroup; }
    protect_su >/dev/null 2>&1; echo "[${EXCLUSION_RULES//xccdf_org.ssgproject.content_rule_/}]"
}
password_admin() { # password sudo, no key, sshd takes passwords
    two_admins true >/dev/null; sshd() { printf 'permitrootlogin yes\npasswordauthentication yes\n'; }
    warn_ssh_lockout 2>&1
}
aging() { # <max value> <shadow line>... — "admin" has sudo, "user" does not, D<n> = n days ago
    XML_PATH=$ROOT/linuxharden.sh VALUE=$1; shift
    local today=$(( $(date +%s) / 86400 )) l; : > "$TMP_DIR/shadow"
    for l in "$@"; do [[ $l =~ D([0-9]+) ]] && l=${l/D${BASH_REMATCH[1]}/$((today - BASH_REMATCH[1]))}; echo "$l" >> "$TMP_DIR/shadow"; done
    getent() { cat "$TMP_DIR/shadow"; }; profile_value() { [[ $1 == var_accounts_* ]] && echo "$VALUE" || echo 45; }
    sudo() { if [[ ${!#} == admin ]]; then echo "    (ALL : ALL) ALL"; fi; }
    profile_selects() { :; }
    protect_password_age; echo "[${EXCLUSION_RULES//xccdf_org.ssgproject.content_rule_/}]"
}
fcontext() { # <local before> <local after apply> <local at unapply> [semanage exit code]
    fcontext_local() { echo "$WORK/fc"; }
    semanage() { echo "semanage $*"; return "$SEM_RC"; }; restorecon() { :; }
    local d before; d=$(mktemp -d "$WORK/fc.XXXXXX"); SEM_RC=${4:-0}
    printf '%b' "$1" > "$WORK/fc"; before=$(fcontext_rules)
    printf '%b' "$2" > "$WORK/fc"; record_fcontext "$d" "$before"
    printf '%b' "$3" > "$WORK/fc"
    [[ ! -f "$d/fcontext_added.txt" ]] || restore_fcontext "$d"
}
R=xccdf_org.ssgproject.content_rule_
tailor() { # <exclusions> [only-severity]
    XML_PATH="$WORK/ds.xml" PROFILE_ID=child EXCLUSION_RULES=$1 ONLY_SEVERITY=${2:-}
    limit_severity; setup_tailoring
    echo "active=$ACTIVE_PROFILE_ID file=[${TAILORING_FILE##*/}]"
    [[ -n "$TAILORING_FILE" ]] || return 0
    python3 - "$TAILORING_FILE" <<'PY'
import sys, xml.etree.ElementTree as ET
N = '{http://checklists.nist.gov/xccdf/1.2}'
p = ET.parse(sys.argv[1]).getroot().find(N + 'Profile')
s = p.findall(N + 'select')
assert all(x.get('selected') == 'false' for x in s)
print(p.get('extends'), 'off:', ' '.join(x.get('idref').split('_rule_')[1] for x in s) + '.')
PY
}
fix_tailor() { # <exclusions> — what the remediation passes leave out
    XML_PATH="$WORK/ds.xml" PROFILE_ID=child
    write_tailoring "$1 $NO_FIX_RULES" "$TMP_DIR/fix.xml"
    python3 - "$TMP_DIR/fix.xml" <<'PY'
import sys, xml.etree.ElementTree as ET
s = ET.parse(sys.argv[1]).getroot().findall('.//{http://checklists.nist.gov/xccdf/1.2}select')
print('off:', ' '.join(x.get('idref').split('_rule_')[1] for x in s) + '.')
PY
}
tailor_unwritable() { mkdir "$TMP_DIR/tailoring.xml"; tailor "${R}low1"; }
fix_cve_list() { # <number of pending packages>
    PKG_MANAGER=stub; require_native_profile() { :; }; pkg_lock_check() { :; }
    eval "security_updates() { seq -f 'package-with-a-long-name-%g.x86_64' $1; }"
    confirm() { echo "asked"; exit 0; }
    run_fix_cve
}
unverified() { get_score "$WORK/arf-unverified.xml"; POSTURE_STATS="$TMP_DIR/stats"; print_scan_summary "$WORK/arf-unverified.xml"
    generate_json_report "$WORK/arf-unverified.xml" "$TMP_DIR/j"; python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["summary"]["score_pct"], d["summary"]["unverified"], len(d["unverified_rules"]))' "$TMP_DIR/j"; }
min_score() { parse_args --scan --min-score "$1"; enforce_min_score "$WORK/arf.xml"; }
gate() { # <severity> <cve_gate line>
    FAIL_ON=$1 POSTURE_STATS="$TMP_DIR/stats"; echo "$2" > "$POSTURE_STATS"; enforce_fail_on
}
account() {      # record, tighten, restore; a link is never followed
    local d="$WORK/etc"; rm -rf "$d"; mkdir -p "$d"
    touch "$d/passwd" "$d/shadow" "$d/target"; chmod 644 "$d/passwd"; chmod 640 "$d/shadow" "$d/target"; ln -s target "$d/group"
    account_perms "$d" > "$WORK/acc.txt"; chmod 0 "$d/shadow"; chmod 600 "$d/target"
    restore_account_perms "$WORK/acc.txt" "$d" || return 1
    stat -c '%n=%a' "$d/passwd" "$d/shadow" "$d/target" | sed 's#.*/##' | xargs
}
# The apply locked svc, nopw and gone and closed their shells; since then the admin
# gave kept another shell, and gone was deleted.
accounts_back() {
    local d="$TMP_DIR/etc"; mkdir -p "$d"
    printf '%s:x:9:9::/:%s\n' svc /sbin/nologin nopw /sbin/nologin kept /bin/zsh admin /sbin/nologin > "$d/passwd"
    printf '%s:%s:1::::::\n' svc '!$6$h' nopw '!!' kept '$6$h' admin '!$6$h' > "$d/shadow"
    printf '%s\n' svc:shell:/bin/bash:/sbin/nologin svc:lock:0:1 nopw:lock:0:1 kept:shell:/bin/bash:/sbin/nologin \
        kept:lock:0:1 gone:shell:/bin/bash:/sbin/nologin > "$TMP_DIR/accounts_changed.txt"
    echo "state=$(account_state "$d" | tr '\n' ' ')"
    usermod() { echo "usermod $*" >> "$TMP_DIR/calls"; }
    echo "changed=$(restore_accounts "$TMP_DIR" "$d")"; cat "$TMP_DIR/calls"
}
no_unlock() { accounts_back | grep -q -- '-U nopw'; }
# The apply emptied both groups; since then the admin put kept back, and gone was deleted.
groups_back() {
    local d="$TMP_DIR/getc"; mkdir -p "$d"
    printf '%s\n' 'sugroup:x:1002:kept' 'shadow:x:42:' 'other:x:9:zed' > "$d/group"
    printf '%s\n' sugroup:alice sugroup:kept shadow:bob shadow:gone nogroup:alice > "$TMP_DIR/groups_removed.txt"
    echo "state=$(group_members "$d" | tr '\n' ' ')"
    getent() { [[ $2 != gone ]]; }
    gpasswd() { echo "gpasswd $*" >> "$TMP_DIR/gcalls"; }
    : > "$TMP_DIR/gcalls"
    echo "changed=$(restore_groups "$TMP_DIR" "$d" 2>/dev/null)"; cat "$TMP_DIR/gcalls"
}
# cve_oval_as <ids>: those definitions are per-CVE records (Debian mixes them with DSAs, SUSE has nothing else).
cve_oval_as() {
    local id out; cp "$WORK/feed.xml" "$WORK/feed-cve.xml"
    for id in $1; do sed -i "s/\"$id\" class=\"patch\"/\"$id\" class=\"vulnerability\"/" "$WORK/feed-cve.xml"; done
    POSTURE_STATS="$TMP_DIR/stats"; : > "$POSTURE_STATS"
    out=$(print_cve_summary "$WORK/res.xml" "$WORK/feed-cve.xml"); echo "$out"
    grep -q '^cve_total=3$' "$POSTURE_STATS" || return 1
    grep -qi advisor <<<"$out$(cat "$POSTURE_STATS")" || echo "no advisory count"
}
# rpm is a stub: a-lib 1 and a 1 are older than 2, b is not.
suse_oval() {
    mkdir -p "$TMP_DIR/bin"; cp "$WORK/rpm-stub" "$TMP_DIR/bin/rpm"; chmod +x "$TMP_DIR/bin/rpm"
    PATH="$TMP_DIR/bin:$PATH" eval_suse_oval "$TMP_DIR/res.xml" "$WORK/suse.xml" || return 1
    grep -o 'result=.*' "$TMP_DIR/res.xml"
    print_cve_summary "$TMP_DIR/res.xml" "$WORK/suse.xml" | grep -E 'CVE-[0-9]' | sed $'s/\\x1b\\[[0-9;]*m//g; s/  */ /g; s/$/./'
}
cve_oval() { FAIL_ON=high POSTURE_STATS="$TMP_DIR/stats"; print_cve_summary "$1" "$WORK/feed.xml"; cat "$POSTURE_STATS"; echo "."; }
cve_dnf() { FAIL_ON=high POSTURE_STATS="$TMP_DIR/stats"; print_cve_summary_dnf "$WORK/cves.txt" "$WORK/advs.txt"; cat "$POSTURE_STATS"; }
cve_rows_dnf() { print_cve_summary_dnf "$1" "$1" | grep -E 'CVE-[0-9]' | sed $'s/\\x1b\\[[0-9;]*m//g; s/  */ /g; s/$/./'; }
conf_dnf5() { is_dnf5() { true; }; conf "$@"; }
auto_service() { PKG_MANAGER=$1; DNF_SEC_OPTS=("${@:2}"); eval "$1() { :; }"; auto_update_service; echo "."; }
generated() { # <installed package dirs> <path>
    INSTALLED=$1; pkg_owns() { [[ " $INSTALLED " == *" $1 "* ]]; }
    if pkg_generated "$2"; then echo "keep."; else echo "delete."; fi
}
EOF_CASES

cat > "$WORK/ds.xml" <<'EOF_XML'
<Benchmark xmlns="http://checklists.nist.gov/xccdf/1.2">
  <Profile id="base"><select idref="xccdf_org.ssgproject.content_rule_high1" selected="true"/>
    <select idref="xccdf_org.ssgproject.content_rule_low1" selected="true"/></Profile>
  <Profile id="child" extends="base"><select idref="xccdf_org.ssgproject.content_rule_odd1" selected="true"/></Profile>
  <Rule id="xccdf_org.ssgproject.content_rule_high1" selected="false" severity="high"/>
  <Rule id="xccdf_org.ssgproject.content_rule_low1" selected="false" severity="low"/>
  <Rule id="xccdf_org.ssgproject.content_rule_odd1" selected="false" severity="invented"/>
  <Rule id="xccdf_org.ssgproject.content_rule_off1" selected="false" severity="high"/>
</Benchmark>
EOF_XML

# One pass, one fail: 50 %.
cat > "$WORK/arf.xml" <<'EOF_XML'
<r xmlns="http://checklists.nist.gov/xccdf/1.2"><rule-result><result>pass</result></rule-result>
<rule-result><result>fail</result></rule-result><rule-result><result>notapplicable</result></rule-result></r>
EOF_XML

# 1 pass, 2 error, 1 invented: 25 %. notapplicable stays out.
{ echo '<r xmlns="http://checklists.nist.gov/xccdf/1.2">'
  for t in pass error error invented notapplicable; do echo "<rule-result idref=\"x_rule_$t\"><result>$t</result></rule-result>"; done
  echo '</r>'; } > "$WORK/arf-unverified.xml"

# Vulnerable to d1 and d2, not to d3. The two CVSS words of CVE-2026-0001 differ: the worse one counts.
cat > "$WORK/feed.xml" <<'EOF_XML'
<defs><definition id="d1" class="patch"><title>USN-1-1: a</title><severity>Medium</severity>
<cve cvss_severity="low">CVE-2026-0001</cve><cve cvss_severity="medium">CVE-2026-0002</cve></definition>
<definition id="d2" class="patch"><title>USN-2-1: b</title><severity>High</severity>
<cve cvss_severity="high">CVE-2026-0001</cve><cve cvss_severity="invented">CVE-2026-0003</cve></definition>
<definition id="d3" class="patch"><title>USN-3-1: c</title><cve cvss_severity="critical">CVE-2026-0004</cve></definition></defs>
EOF_XML
cat > "$WORK/res.xml" <<'EOF_XML'
<r><definition definition_id="d1" result="true"/><definition definition_id="d2" result="true"/><definition definition_id="d3" result="false"/></r>
EOF_XML
sed 's/"d3" result="false"/"d3" result="error"/' "$WORK/res.xml" > "$WORK/res-error.xml"

cat > "$WORK/rpm-stub" <<'EOF_STUB'
#!/usr/bin/env python3
import re, sys
if sys.argv[1] == '-qa':
    for n, v in (('Leap-release', '16.0'), ('a', '1'), ('a-lib', '1'), ('b', '3')): print(f'{n}\t0:{v}-1\t{v}\tx86_64')
else:
    for x, y in re.findall(r'vercmp\("([^"]+)","([^"]+)"\)', sys.argv[2]): print((x > y) - (x < y), end=' ')
EOF_STUB
python3 - > "$WORK/suse.xml" <<'EOF_PY'
crit = lambda *t: ''.join(f'<criterion test_ref="t-{x}"/>' for x in t)
print('<oval><definitions>')
for n, body in ((1, crit('a', 'a-lib', 'b', 'gone')), (2, crit('b')), (3, crit('a-lib'))):
    print(f'<definition id="s{n}" class="vulnerability"><metadata><title>CVE-2026-000{n}</title><severity>Moderate</severity>'
          f'<reference source="CVE" ref_id="CVE-2026-000{n}"/></metadata>'
          f'<criteria operator="AND">{crit("rel")}<criteria operator="OR">{body}</criteria></criteria></definition>')
print('</definitions><tests>')
for t, obj, st in (('rel', 'Leap-release', 'rel'), *((n, n, 'old') for n in ('a', 'a-lib', 'b', 'gone'))):
    print(f'<rpminfo_test id="t-{t}" check="at least one"><object object_ref="o-{obj}"/><state state_ref="s-{st}"/></rpminfo_test>')
print('</tests><objects>')
for n in ('Leap-release', 'a', 'a-lib', 'b', 'gone'):
    print(f'<rpminfo_object id="o-{n}"><name>{n}</name></rpminfo_object>')
print('</objects><states><rpminfo_state id="s-rel"><version operation="equals">16.0</version></rpminfo_state>'
      '<rpminfo_state id="s-old"><evr operation="less than">0:2-1</evr></rpminfo_state></states></oval>')
EOF_PY

cat > "$WORK/cves.txt" <<'EOF_TXT'
CVE-2026-0001 Moderate/Sec.  a-1.0-1.el9.x86_64
CVE-2026-0001 Important/Sec. b-libs-1:1.0-1.el9.x86_64
CVE-2026-0001 Important/Sec. b-libs-1:1.0-1.el9.i686
CVE-2026-0002 Medium/Sec.    a-1.0-1.el9.x86_64
CVE-2026-0003 Invented/Sec.  c-1.0-1.el9.x86_64
EOF_TXT
printf 'RLSA-1 Important/Sec. a\nRLSA-1 Important/Sec. b\nRLSA-2 Low/Sec. c\n' > "$WORK/advs.txt"

cat > "$WORK/p.yml" <<'EOF_YML'
packages: {manager: dnf}
scap: {xml_path: /x.xml, profiles: {production: xccdf_org.ssgproject.content_profile_cis}}
exclusions: {rules: [one, two]}
hooks: {pre_hardening: "/opt/a b; touch $(id)"}
EOF_YML
echo 'packages: {}' > "$WORK/no-manager.yml"
echo 'packages: {manager: apt' > "$WORK/broken.yml"

# ── parse_args ────────────────────────────────────────────────────────────────
check "lockout warning without SSH_*" 0 "No account survives this" lockout yes
check "sudoers.d admin survives"      0 "Still able to log in" lockout_admin
check "root login already off"        0 "done" lockout no
check "sudo without a way in"          0 "[sudo_remove_nopasswd sudo_require_authentication]" two_admins protect_sudo
check "password login counts as a way in" 0 "Still able to log in" password_admin
check "key without surviving sudo"     0 "fips_custom_stig_sub_policy]" two_admins protect_ssh_keys
G="use_pam_wheel_group_for_su ensure_pam_wheel_group_empty" SUDO_ALL="    (ALL : ALL) ALL" SUDO_NP="    (ALL) NOPASSWD: ALL"
check "su: no sudo, root password"   0 "[use_pam_wheel_group_for_su]" su_rules "$G" admin ""
check "su: root has no password"     0 "[]" su_rules "$G" admin "" ""
check "su: password sudo stays"      0 "[]" su_rules "$G" admin "$SUDO_ALL" "root admin"
check "su: sudo that will be removed" 0 "[use_pam_wheel_group_for_su]" su_rules "$G sudo_remove_nopasswd" admin "$SUDO_NP"
check "su: NOPASSWD sudo stays"      0 "[]" su_rules "$G" admin "$SUDO_NP"
check "su: group gets emptied"       0 "[use_pam_wheel_group_for_su]" su_rules "$G" "admin sugroup" ""
check "su: group member stays"       0 "[]" su_rules use_pam_wheel_group_for_su "admin sugroup" ""
check "su: wheel member (STIG)"      0 "[]" su_rules use_pam_wheel_for_su "admin wheel" ""
check "su: not in wheel (STIG)"      0 "[use_pam_wheel_for_su]" su_rules use_pam_wheel_for_su admin ""
check "defaults"               0 "mode=scan dry=false env=production format=html min= keep=5/30 timeout=60 deadman= from=." args --scan
check "dry-run implies apply"  0 "mode=apply dry=true" args --dry-run
check "schedule wants json"    0 "mode=schedule dry=false env=production format=json" args --schedule daily
check "level 1"                0 "env=development" args --scan --level 1
check "level stig"             0 "env=stig" args --apply --level stig
check "--from"                 0 "from=20261204_203042." args --unapply --from 20261204_203042
check "--from with a path"     1 "Invalid --from" args --unapply --from ../../etc
check "no arguments"           1 "" args
check "no mode"                1 "No mode specified" args --yes
check "unknown option"         1 "Unknown option: --scna" args --scna
check "two modes"              1 "Conflicting modes: --scan and --apply" args --scan --apply
check "missing value"          1 "--level requires a value" args --scan --level
check "flag as value"          1 "--level requires a value" args --apply --level --yes
check "auto-updates on"        0 "mode=auto_updates" args --auto-updates on
check "auto-updates bad"       1 "Invalid --auto-updates: yes" args --auto-updates yes
check "auto-updates no value"  1 "--auto-updates requires a value" args --auto-updates --yes
check "auto-updates + dry-run" 1 "nothing was run" args --auto-updates on --dry-run
check "bad level"              1 "Invalid --level: 3" args --scan --level 3
check "bad format"             1 "Invalid --format" args --scan --format pdf
check "bad fail-on"            1 "Invalid --fail-on" args --scan --fail-on severe
check "fail-on with apply"     1 "--fail-on only applies" args --apply --fail-on high
check "bad only-severity"      1 "Invalid --only-severity" args --apply --only-severity low
check "only-severity on scan"  1 "--only-severity only applies" args --scan --only-severity high
check "dry-run with unapply"   1 "nothing was run" args --unapply --dry-run --yes
check "deadman 0"              1 "Invalid --deadman" args --apply --deadman 0
check "deadman 00"             1 "Invalid --deadman" args --apply --deadman 00
check "deadman with scan"      1 "--deadman only applies" args --scan --deadman 5
check "bad keep"               1 "Invalid --keep" args --apply --keep -1
check "bad timeout"            1 "Invalid --timeout" args --scan --timeout 1h
check "min-score over 100"     1 "Invalid --min-score" args --scan --min-score 101
check "min-score overflow"     1 "Invalid --min-score" args --scan --min-score 18446744073709551616
# Bash reads a leading zero as octal.
check "leading zeros"          0 "min=90 keep=10/10 timeout=8 deadman=60" args --apply --min-score 090 --keep 010 --timeout 08 --deadman 060
check "zero stays zero"        0 "min=0 keep=0/0 timeout=0" args --scan --min-score 0 --keep 00 --timeout 000

# ── Automatic updates ─────────────────────────────────────────────────────────
check "dnf service"            0 "ExecStart=dnf --refresh --setopt=*.skip_if_unavailable=True upgrade -y --security
ExecStart=dnf --refresh --setopt=*.skip_if_unavailable=False -q makecache
." auto_service dnf
check "dnf service, Amazon"    0 "ExecStart=dnf --releasever=latest --refresh" auto_service dnf --releasever=latest
check "zypper service"         0 "ExecStart=zypper patch -y --category security" auto_service zypper
check "no service, unknown"    1 "" auto_service nosuch

# ── Gates ─────────────────────────────────────────────────────────────────────
check "score meets"            0 "Score 50.0% meets" min_score 50
check "score below"            2 "is below" min_score 51
check "score below, 0-prefix"  2 "is below" min_score 090
check "unverified: score"      0 $'25.0\n' unverified
check "unverified: raw text"   0 "error 2, invented 1" unverified
check "unverified: json"       0 "25.0 {'error': 2, 'invented': 1} 3" unverified
check "fail-on hit"            2 "3 pending" gate high "cve_gate=1 2 4 0 0"
check "fail-on below"          0 "No pending CVE" gate critical "cve_gate=0 2 4 0 0"
check "fail-on unrated warned" 0 "3 pending CVE(s) have no known severity" gate critical "cve_gate=0 1 0 0 3"
check "fail-on all unrated"    1 "no verdict" gate low "cve_gate=0 0 0 0 3"
check "fail-on no result"      1 "no verdict" gate low "cve_total=0"

# ── parse_conf ────────────────────────────────────────────────────────────────
check "profile fields"         0 "mode=scan id=xccdf_org.ssgproject.content_profile_cis rules=[one two] label=[CIS Level 2 (strict)] hook=[/opt/a b; touch \$(id)]" conf "$WORK/p.yml" scan 2
check "one baseline"           0 "has only one baseline" conf "$WORK/p.yml" scan 1
check "stig never falls back"  1 "no STIG baseline" conf "$WORK/p.yml" scan stig
check "no package manager"     1 "missing packages.manager" conf "$WORK/no-manager.yml" scan 2
check "dnf5 refused"           1 "dnf5 is not supported" conf_dnf5 "$WORK/p.yml" scan 2
check "dnf5 may still revert"  0 "mode=unapply" conf_dnf5 "$WORK/p.yml" unapply 2
check "broken YAML"            1 "Failed to parse profile YAML" conf "$WORK/broken.yml" scan 2
printf 'packages: {manager: dnf}\nscap: {xml_path: /x, profiles: {production: x}}\nbackup: {config_dirs: [/etc/ssh, /etc/selinux/, /etc/selinux/targeted, /etc/selinux.d]}\n' > "$WORK/selinux.yml"
check "SELinux store not backed up" 0 "dirs=[/etc/ssh /etc/selinux/config /etc/selinux.d]" dirs "$WORK/selinux.yml"
check "audit-rules missing"    0 "Installed audit-rules" audit_rules "audit" 0
check "audit-rules: no repo"   0 "will not be applied" audit_rules "audit" 1
check "audit-rules present"    0 "[]" audit_rules "audit audit-rules" 0
printf 'packages: {manager: pacman}\n' > "$WORK/pacman.yml"
check "unsupported manager"    1 "unsupported packages.manager: pacman" conf "$WORK/pacman.yml" scan 2
for f in "$ROOT"/profiles/*.yml; do
    for level in 1 2; do check "${f##*/} level $level" 0 "mode=scan" conf "$f" scan "$level"; done
done

# ── Exclusions and tailoring ──────────────────────────────────────────────────
R=xccdf_org.ssgproject.content_rule_
check "no exclusions"          0 "active=child file=[]" tailor ""
check "tailoring"              0 "child off: low1." tailor "${R}low1"
check "repeated exclusion"     0 "child off: high1 low1." tailor "${R}low1 ${R}high1  ${R}low1"
check "typo in an exclusion"   0 "1 exclusion rule(s) not found" tailor "${R}low1 ${R}lwo"
rule='/var/log/faillock(/.*)?    system_u:object_r:faillog_t:s0\n'
check "ed25519 admin: every FIPS policy rule excluded" 0 "[configure_crypto_policy crypto_policy_not_overridden fips_custom_stig_sub_policy]" \
    ssh_rules "configure_crypto_policy crypto_policy_not_overridden fips_custom_stig_sub_policy" FIPS
check "a DEFAULT policy rule stays" 0 "[]" ssh_rules "configure_crypto_policy" DEFAULT
check "added fcontext rule is removed" 0 "semanage fcontext -d /var/log/faillock(/.*)?" \
    fcontext '' "# header\n$rule" "$rule"
check "fcontext rule with a file type" 0 "semanage fcontext -d -f d /srv/x" \
    fcontext '' '/srv/x -d system_u:object_r:a_t:s0\n' '/srv/x -d system_u:object_r:a_t:s0\n'
check "changed fcontext rule gets its old type back" 0 "semanage fcontext -m -t a_t /srv/x" \
    fcontext '/srv/x system_u:object_r:a_t:s0\n' '/srv/x system_u:object_r:b_t:s0\n' '/srv/x system_u:object_r:b_t:s0\n'
check "fcontext rule changed by someone else stays" 0 "" \
    fcontext '' "$rule" '/var/log/faillock(/.*)?    system_u:object_r:other_t:s0\n'
check "failing semanage is reported" 1 "semanage fcontext -d" fcontext '' "$rule" "$rule" 1
check "fix passes skip rpm -V" 0 "off: low1 rpm_verify_hashes rpm_verify_permissions rpm_verify_ownership rpm_verify_groupownership." \
    fix_tailor "${R}low1 ${R}rpm_verify_hashes"
check "tailoring unwritable"   1 "nothing was changed" tailor_unwritable
check "only high"              0 "1 of 3 rules; left out: 1 low, 1 invented" tailor "" high
check "only high + exclusion"  0 "child off: high1 low1 odd1." tailor "${R}high1" high
check "no rule left"           1 'no rule of severity "critical"' tailor "" critical

check "account file modes"     0 $'1\npasswd=644 shadow=640 target=600' account

# ── Password aging ────────────────────────────────────────────────────────────
check "old admin password"     0 "[accounts_password_set_max_life_existing accounts_password_set_max_life_root accounts_set_post_pw_existing]" aging 365 'admin:$y$x:D579:0:99999:7:::'
check "old root password"      0 "[accounts_password_set_max_life_existing accounts_password_set_max_life_root accounts_set_post_pw_existing]" aging 365 'root:$y$x:D579:0:99999:7:::'
check "expires within a week"  0 "[accounts_password_set_max_life_existing accounts_password_set_max_life_root accounts_set_post_pw_existing]" aging 365 'admin:$y$x:D360:0:99999:7:::'
check "fresh admin password"   0 "[]" aging 365 'admin:$y$x:D10:0:99999:7:::'
check "no password, key only"  0 "[]" aging 365 'admin:!:D579:0:99999:7:::'
check "aging already in force" 0 "[]" aging 365 'admin:$y$x:D579:0:365:7:45::'
check "inactivity would lock"  0 "[accounts_password_set_max_life_existing accounts_password_set_max_life_root accounts_set_post_pw_existing]" aging 365 'admin:$y$x:D579:0:365:7:::'
check "unreadable limit"       0 "[accounts_password_set_max_life_existing accounts_password_set_max_life_root accounts_set_post_pw_existing]" aging "" 'admin:$y$x:D10:0:99999:7:::'
check "only another account"   0 "expire at once: user" aging 365 'user:$y$x:D579:0:99999:7:::'
check "other account: applied" 0 "[]" aging 365 'user:$y$x:D579:0:99999:7:::'

check "keys: sshd's file only"   0 $'ssh-rsa AAAA new\n\n.' moved_keys "WORK/keys/%u"
check "keys: relative to home"   0 "AAAA old" moved_keys ".ssh/authorized_keys .ssh/authorized_keys2"
check "keys: %h token"           0 "AAAA old" moved_keys "%h/.ssh/authorized_keys"
check "keys: none"               0 "." moved_keys "none"
check "unseen: nothing"          0 "[]" unseen "" "authorizedkeyscommand none"
check "unseen: directory"        0 "Directory accounts (sssd)" unseen "sssd" ""
check "unseen: key command"      0 "AuthorizedKeysCommand" unseen "" "authorizedkeyscommand /usr/bin/x %u"
check "unseen: SSH certificates" 0 "TrustedUserCAKeys" unseen "" "trustedusercakeys /etc/ssh/ca.pub"
check "unseen: sshd unreadable"  0 "sshd -T failed" unseen "" "" 255

# ── CVE summaries ─────────────────────────────────────────────────────────────
check "OVAL counts"            0 $'cve_total=3\ncve_advisories=2\ncve_critical=0\ncve_high=1\ncve_medium=1\ncve_low=0\ncve_gate=0 1 1 0 1' cve_oval "$WORK/res.xml"
check "OVAL unknown severity"  0 "Invented" cve_oval "$WORK/res.xml"
check "OVAL undecided"         0 "could not evaluate 1 advisory" cve_oval "$WORK/res-error.xml"
check "OVAL undecided: no gate" 0 $'cve_low=0\n.' cve_oval "$WORK/res-error.xml"
check "OVAL Debian: DSAs only" 0 "Fixing advisories     : 1 " cve_oval_as "d2"
check "OVAL SUSE: no count"    0 "no advisory count" cve_oval_as "d1 d2"
check "OVAL SUSE: packages"    0 $'result="true" packages="a a-lib"/>\nresult="false" packages=""/>\nresult="true" packages="a-lib"/>\n Medium CVE-2026-0001 a (+1).\n Medium CVE-2026-0003 a-lib.' suse_oval
check "dnf counts"             0 $'cve_total=3\ncve_advisories=2\ncve_critical=0\ncve_high=1\ncve_medium=1\ncve_low=0\ncve_gate=0 1 1 0 1' cve_dnf
check "dnf packages"           0 $' Important CVE-2026-0001 a (+1).\n Moderate CVE-2026-0002 a.\n Invented CVE-2026-0003 c.' cve_rows_dnf "$WORK/cves.txt"
check "dnf unknown severity"   0 "Invented" cve_dnf

# 5000 names overflow the pipe buffer: `| head` killed the run before the prompt.
check "fix-cve: long list"     0 $'… (+4960 more)' fix_cve_list 5000
check "fix-cve: long list asks" 0 "asked" fix_cve_list 5000
check "fix-cve: short list"    0 "asked" fix_cve_list 3

check "generated: postfix"     0 "keep."   generated "/etc/postfix" /etc/postfix/main.cf
check "generated: ufw"         0 "keep."   generated "/etc/ufw" /etc/ufw/user.rules
check "generated: exim4"       0 "keep."   generated "/etc/exim4" /etc/default/exim4
check "generated: no exim4"    0 "delete." generated "/etc/default" /etc/default/exim4
check "generated: no package"  0 "delete." generated "" /etc/ufw/ufw.conf
check "generated: audit rules" 0 "delete." generated "/etc/audit" /etc/audit/audit.rules

# --unapply deletes a file it does not hold only if an apply made it.
check "file list: died apply"   0 "first dead second ." file_list died
check "file list: then a full"  0 "first dead second ." file_list rerun

check "died apply: services"     0 "services=b.service " dead_apply died
check "died apply: kargs, fc"    0 "kargs=audit=1 fc=/x system_u:object_r:a_t:s0" dead_apply died
check "died apply: sugroup"      0 $'sugroup\nnotes=0' dead_apply died
check "died apply: accounts"     0 "accounts=svc:shell:/bin/bash:/sbin/nologin svc:lock:0:1 " dead_apply died
check "accounts: state, no hash" 0 "state=svc:/sbin/nologin:1 nopw:/sbin/nologin:1 kept:/bin/zsh:0 admin:/sbin/nologin:1 " accounts_back
check "accounts: restored"       0 $'changed=2\nusermod -s /bin/bash svc\nusermod -U svc' accounts_back
check "accounts: no unlock of ''" 1 "" no_unlock
check "accounts: left locked"    0 "nopw had no password before" accounts_back
check "died apply: groups"       0 "groups=shadow:bob sugroup:alice " dead_apply died
check "groups: state"            0 "state=sugroup:kept " groups_back
check "groups: members back"     0 $'changed=2\ngpasswd -a alice sugroup\ngpasswd -a bob shadow' groups_back
check "died apply: then a full"  0 "services=b.service c.timer " dead_apply rerun

check "dead-man: checkout gone" 0 "the profile" deadman_moved

# An incomplete backup makes --unapply disable or reinstall the wrong things: no "Backup complete".
check "backup: queries answer"   0 $'accepted\nlatest' backup ok ok
check "backup: systemctl fails"  0 $'refused\nno-latest' backup fail ok
check "backup: no services"      0 $'refused\nno-latest' backup empty ok
check "backup: rpm fails"        0 $'refused\nno-latest' backup ok fail
check "backup: no packages"      0 $'refused\nno-latest' backup ok empty
check "first apply died: later files stay" 0 "dead second ." first_apply_died
check "first apply died: removed list"     0 "removed=by-dead by-second " first_apply_died
check "removed list: rpm fails"  0 $'failed\nno-list' removed_query_fails

# Inside `if`, `||` and `&&` bash ignores set -e: a failed step must still stop or report.
check "layers: failure stops it"  0 $'CVE layer failed' layers
check "layers: no step after it"  0 "." no_went_on
check "grubby fails: note"        0 "failed" grubby_fails note
check "grubby fails: restore"     0 "failed" grubby_fails restore
check "feed: plain not moved"     0 "failed" feed_unmovable .xml
check "feed: unpacked not moved"  0 "failed" feed_unmovable .bz2
check "conffiles: query fails"    0 "failed" conffiles_query_fails
check "rpmsave: query fails"      0 "failed" rpmsave_query_fails

check "services: restored"       0 $'ok\nenabled was.service\nstarted was.service' services_back ok
check "services: stopped by apply" 0 $'ok\nstarted was.service' services_back stopped
check "services: list fails"     0 "failed" services_back list
check "services: disable fails"  0 "failed" services_back disable
check "services: enable fails"   0 "failed" services_back enable
check "services: unit gone"      0 "no longer installed" services_back gone
check "services: stop fails"     0 $'did not stop' services_back stop
check "aging: query fails"       0 "failed" aging_query_fails
check "grub: killed, run again"  0 "REGENERATED" grub_interrupted
check "sysctl: live values back" 0 "a=0 b=1,2 c=5" sysctl_back ""
check "sysctl: admin's change"   0 "a=7 b=1,2 c=5" sysctl_back admin
check "sysctl: one-way value"    0 $'stays until reboot' sysctl_back net.a
check "unapply: saved profile"   0 "dirs=/saved" backup_profile ok
check "unapply: broken profile"  0 "dirs=/now" backup_profile broken
check "unapply: --conf wins"     0 "dirs=/now" backup_profile conf

echo "${passed} passed, ${failed} failed"
[[ $failed -eq 0 ]]
