#!/usr/bin/env python3
"""Name the functions in a Mac or iPhone crash or hang report from Sentry.

Sentry has no dSYMs of the store builds, so their reports read "<redacted>".
Deploy to all keeps each release's as the `symbols-macos` / `symbols-ios`
artifacts for 90 days (docs/diagnostics.md):

    gh run download <deploy-all run> -R invoiceninja/app -n symbols-macos -D /tmp/dsyms
    python3 -I tools/sentry_symbolicate.py FLUTTER-ADMIN-3 /tmp/dsyms --release 5.1.51

Reports are grouped by their stack, most frequent first, innermost call on top.
Only reads. macOS only (`atos`, `dwarfdump`).
"""
import argparse
import collections
import json
import os
import re
import subprocess
import urllib.request

API = 'https://sentry2.invoicing.co/api/0'


def get(path):
    with open(os.path.expanduser('~/.sentryclirc')) as f:
        token = re.search(r'token\s*=\s*(\S+)', f.read())[1]
    request = urllib.request.Request(API + path, headers={'Authorization': f'Bearer {token}'})
    with urllib.request.urlopen(request, timeout=40) as response:
        return json.load(response)


def symbols(folder):
    """Each binary's UUID -> (file, architecture)."""
    found = {}
    for root, _, files in os.walk(folder):
        if not root.endswith('/DWARF') and '.dSYM' in root:
            continue
        for name in files:
            path = os.path.join(root, name)
            out = subprocess.run(['xcrun', 'dwarfdump', '--uuid', path], capture_output=True, text=True).stdout
            for uuid, arch in re.findall(r'UUID: (\S+) \((\w+)\)', out):
                found[uuid.lower()] = (path, arch)
    return found


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('issue', help='a short id, as FLUTTER-ADMIN-3')
    parser.add_argument('dsyms', help='the folder the dSYMs are in')
    parser.add_argument('--release', help='only this version')
    parser.add_argument('--frames', type=int, default=25)
    parser.add_argument('--stacks', type=int, default=8)
    parser.add_argument(
        '--assume-app', action='store_true',
        help="use the folder's App binary though its UUID differs (a local rebuild of the same tag); check the names make sense",
    )
    args = parser.parse_args()

    known = symbols(args.dsyms)
    issues = get(f'/projects/invoiceninja/flutter-admin/issues/?query=is:unresolved&statsPeriod=14d&sort=date&limit=100')
    issue = next((i for i in issues if i['shortId'] == args.issue), None)
    if issue is None:
        raise SystemExit(f'{args.issue} is not an open issue of the last 14 days')
    stacks = collections.defaultdict(list)
    unnamed = 0
    for event in get(f"/issues/{issue['id']}/events/?full=true"):
        tags = {t['key']: t['value'] for t in event['tags']}
        if args.release and args.release not in tags.get('release', ''):
            continue
        entries = {e['type']: e['data'] for e in event['entries']}
        images = {i.get('code_file'): i for i in entries.get('debugmeta', {}).get('images', [])}
        trace = (entries.get('exception', {}).get('values') or [{}])[0].get('stacktrace') or {}
        frames = [(f.get('package'), f.get('instructionAddr')) for f in trace.get('frames') or []][::-1]
        names = {}
        for package in {p for p, _ in frames}:
            image = images.get(package) or {}
            symbol = known.get((image.get('debug_id') or '').lower())
            if symbol is None and args.assume_app and (package or '').endswith('/App'):
                symbol = next((s for s in known.values() if s[0].endswith('/App') and s[1] == 'arm64'), None)
            if symbol is None:
                continue
            addresses = [a for p, a in frames if p == package and a]
            lines = subprocess.run(
                ['xcrun', 'atos', '-arch', symbol[1], '-o', symbol[0], '-l', image['image_addr'], *addresses],
                capture_output=True, text=True,
            ).stdout.splitlines()
            names.update(zip(addresses, lines))
        unnamed += not names
        stack = tuple(
            f"{(p or '?').split('/')[-1]}: {names.get(a, a)}" for p, a in frames[: args.frames]
        )
        stacks[stack].append((event['dateCreated'][:16], tags.get('os', ''), tags.get('device', '')))
    for stack, seen in sorted(stacks.items(), key=lambda s: -len(s[1]))[: args.stacks]:
        print(f'\n== {len(seen)}x, last {seen[0]}')
        print('\n'.join('  ' + line for line in stack))
    if unnamed:
        print(f'\n{unnamed} reports are from a build whose dSYMs are not in {args.dsyms}')


if __name__ == '__main__':
    main()
