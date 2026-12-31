#!/bin/bash
# Runs --install, --scan-compliance (every level) and --scan-cve in a fresh container per
# profile, and checks that the scans changed no file. Needs docker and internet.
# Usage: bash scripts/test-containers.sh [image...]   (default: one image per profile)
#        JOBS=4 bash scripts/test-containers.sh       (containers at once, 3 GB at most each)
# An up-to-date image can have 0 CVEs; an old one (debian:trixie-20250811) must not.
# Apply and unapply need systemd and a kernel of their own: those are tested on the VMs.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK=$(mktemp -d) || exit 1
LABEL="hardenix-test=$$"
trap 'docker ps -aq --filter "label=$LABEL" | xargs -r docker rm -f >/dev/null; rm -rf "$WORK"' EXIT
trap 'exit 130' INT TERM
# A copy: an edit during the run must not reach the containers.
mkdir "$WORK/tool" && cp -R "$ROOT/linuxharden.sh" "$ROOT/profiles" "$WORK/tool/" || exit 1

images=("$@")
if [[ $# -eq 0 ]]; then
    for f in "$ROOT"/profiles/*.yml; do
        name=$(basename "$f" .yml)
        case "$name" in
            almalinux-*)     images+=("almalinux:${name##*-}") ;;
            amzn-*)          images+=("amazonlinux:${name##*-}") ;;
            debian-*)        images+=("debian:${name##*-}") ;;
            fedora)          images+=("fedora:latest") ;;
            opensuse-leap-*) images+=("opensuse/leap:${name##*-}") ;;
            rocky-*)         images+=("rockylinux/rockylinux:${name##*-}") ;;
            ubuntu-*)        images+=("ubuntu:${name##*-}") ;;
            rhel-*)          echo "SKIP $name: the UBI repos have no SCAP packages" ;;
            arch)            echo "SKIP $name: no SCAP content" ;;
            *)               echo "no image known for profiles/$name.yml"; exit 1 ;;
        esac
    done
fi

# ── What runs inside the container ───────────────────────────────────────────
cat > "$WORK/inside.sh" <<'EOF_INSIDE'
set -uo pipefail
tool=(bash /hardenix/linuxharden.sh)
fail() { echo "RESULT FAIL $*"; exit 1; }
# Everything but what a scan may write: its reports, scratch files, the caches and logs of
# the package manager, and the lock files of the rpm database.
files() {
    find / -xdev \( -path /tmp -o -path /var/tmp -o -path /var/lib/linuxharden -o -path /var/cache \
        -o -path '/var/log/dnf*.log' -o -path /var/log/hawkey.log \
        -o -path '*/rpmdb.sqlite-shm' -o -path '/var/lib/rpm/__db.00?' \) -prune \
        -o -type d -printf '%p %y %m %U:%G %T@\n' -o -printf '%p %y %m %U:%G %s %T@ %l\n' | sort
}

"${tool[@]}" --install || fail "--install"
files > /tmp/before
line=""
levels=(1 2)
# shellcheck source=/dev/null
. /etc/os-release
for f in "/hardenix/profiles/$ID-${VERSION_ID:-}.yml" "/hardenix/profiles/$ID-${VERSION_ID%%.*}.yml"; do
    if grep -q '^ *stig:' "$f" 2>/dev/null; then levels+=(stig); break; fi
done
for level in "${levels[@]}"; do
    "${tool[@]}" --scan-compliance --level "$level" --format json --report-dir "/tmp/r$level" || fail "--scan-compliance --level $level"
    # No rule passed or failed: the content does not fit this distro.
    part=$(python3 -I - "/tmp/r$level" <<'PY'
import glob, json, sys
s = json.load(open(glob.glob(sys.argv[1] + '/scan_*.json')[0]))['summary']
print(f"{s['score_pct']}% ({s['pass']}/{s['fail']}/{s['error']})")
sys.exit(not s['pass'] + s['fail'])
PY
    ) || fail "level $level measured nothing: $part"
    line+=" L$level=$part"
done
"${tool[@]}" --scan-cve --report-dir /tmp/rcve || fail "--scan-cve"
cves=$(python3 -I -c 'import json; print(int(json.loads(open("/tmp/rcve/history.jsonl").readlines()[-1])["cve_count"]))') || fail "no CVE count"
files > /tmp/after
if ! diff /tmp/before /tmp/after; then fail "a scan changed the files above"; fi
echo "RESULT ok  $line CVE=$cves"
EOF_INSIDE

run_one() {
    local log="$WORK/${1//[\/:]/_}.log" result start=$SECONDS
    docker run --rm --label "$LABEL" --memory 3g \
        -v "$WORK/tool:/hardenix:ro" -v "$WORK/inside.sh:/inside.sh:ro" "$1" bash /inside.sh > "$log" 2>&1
    result=$(grep '^RESULT ' "$log" | tail -n 1)
    printf '%-28s %4ss  %s\n' "$1" "$((SECONDS - start))" "${result#RESULT }"
    if [[ "$result" != "RESULT ok"* ]]; then
        tail -n 25 "$log" | sed 's/\x1b\[[0-9;]*m//g' | tr -d '\000-\010\013-\037' | sed 's/^/    /'
        return 1
    fi
}

echo "image, time, score (pass/fail/error) per level, pending CVEs"
failed=0 running=0
for image in "${images[@]}"; do
    if [[ $running -ge ${JOBS:-3} ]]; then wait -n || failed=$((failed + 1)); running=$((running - 1)); fi
    run_one "$image" &
    running=$((running + 1))
done
while [[ $running -gt 0 ]]; do wait -n || failed=$((failed + 1)); running=$((running - 1)); done

echo "${#images[@]} images, ${failed} failed"
[[ $failed -eq 0 ]]
