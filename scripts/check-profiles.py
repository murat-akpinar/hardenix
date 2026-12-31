#!/usr/bin/env python3
"""Verify the XCCDF profile and exclusion rule IDs in profiles/*.yml against
extracted SSG datastreams. Usage: check-profiles.py DIR_WITH_ssg-*-ds.xml"""
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
import yaml

ROOT = Path(__file__).resolve().parent.parent
XCCDF = '{http://checklists.nist.gov/xccdf/1.2}'
# Shipped only in the distro's own package, never in the upstream zip.
DISTRO_ONLY = {'ssg-rl8-ds.xml', 'ssg-rl9-ds.xml', 'ssg-rl10-ds.xml',
               'ssg-almalinux8-ds.xml', 'ssg-almalinux10-ds.xml'}

def ids(path):
    profiles, rules = set(), set()
    for _, el in ET.iterparse(path):
        if el.tag == XCCDF + 'Profile':
            profiles.add(el.get('id'))
        elif el.tag == XCCDF + 'Rule':
            rules.add(el.get('id'))
    return profiles, rules

if len(sys.argv) != 2 or not Path(sys.argv[1]).is_dir():
    sys.exit(__doc__)
content = Path(sys.argv[1])
files = sorted((ROOT / 'profiles').glob('*.yml'))
failed = skipped = warned = 0

for path in files:
    conf = yaml.safe_load(path.read_text(encoding='utf-8'))
    scap = conf.get('scap') or {}
    ds = Path(scap.get('xml_path') or '').name
    if not ds and (conf.get('meta') or {}).get('arch_fallback'):
        print(f"SKIP {path.name}: no SCAP content (arch_fallback)")
        skipped += 1
        continue
    if ds in DISTRO_ONLY and not (content / ds).is_file():
        print(f"SKIP {path.name}: not checkable, {ds} comes only with the distro package")
        skipped += 1
        continue
    if not ds or not (content / ds).is_file():
        print(f"FAIL {path.name}: datastream not found: {ds or '(empty xml_path)'}")
        failed += 1
        continue

    profiles, rules = ids(content / ds)
    wanted = {k: v for k, v in (scap.get('profiles') or {}).items() if v}
    excluded = [r for r in (conf.get('exclusions') or {}).get('rules') or [] if r]
    missing = [f"{k}: {v}" for k, v in wanted.items() if v not in profiles]
    if 'production' not in wanted:  # parse_conf() falls back to it
        missing.append("production: (not set)")
    unknown = [r for r in excluded if r not in rules]
    print(f"{'FAIL' if missing else 'OK  '} {path.name}: {ds}, "
          f"{len(wanted)} profile ID(s), {len(excluded)} exclusion(s)")
    for m in missing:
        print(f"     missing profile -> {m}")
    for r in unknown:
        print(f"     WARN unknown exclusion rule -> {r}")
    failed += bool(missing)
    warned += len(unknown)

print(f"{len(files)} profiles: {failed} failed, {skipped} not checked, {warned} warning(s)")
sys.exit(1 if failed else 0)
