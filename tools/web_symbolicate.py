#!/usr/bin/env python3
"""Name the Dart files and lines in a web error report from Sentry.

The web build's stack frames are positions in the built file: a byte offset in
main.dart.wasm (Chromium, and Firefox and Safari where they run it), a line and
column in main.dart.js. Deploy to Web keeps each build's source maps as the
`symbols-web` artifact for 90 days (docs/diagnostics.md):

    gh run download <deploy-all run> -R invoiceninja/app -n symbols-web -D /tmp/webmaps
    python3 -I tools/web_symbolicate.py /tmp/webmaps main.dart.wasm:1:1715005 main.dart.js:1234:56

A position is file:line:column as Sentry shows it, counted from 1, or
main.dart.wasm:0x1a2b3c as a browser prints it. With none given, every position
in the text on standard input is named (paste the trace). Only reads.
"""
import bisect
import json
import os
import re
import sys

DIGITS = {c: i for i, c in enumerate('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/')}
POSITION = re.compile(
    r'(main\.dart\.(?:wasm|js))(?:\?[^\s:]*)?(?::wasm-function\[\d+\])?:(?:0x([0-9a-fA-F]+)|(\d+):(\d+))'
)


def segments(mappings, wanted):
    """Each wanted line -> its (columns, targets), a target being (source, line, name)."""
    found = {}
    source = source_line = name = 0
    for number, line in enumerate(mappings.split(';'), 1):
        keep = number in wanted
        columns, targets = [], []
        column = 0
        for segment in line.split(',') if line else ():
            fields, value, shift = [], 0, 0
            for char in segment:
                digit = DIGITS[char]
                value |= (digit & 31) << shift
                if digit & 32:
                    shift += 5
                else:
                    fields.append(-(value >> 1) if value & 1 else value >> 1)
                    value = shift = 0
            column += fields[0]
            target = None
            if len(fields) > 1:
                source += fields[1]
                source_line += fields[2]
                if len(fields) > 4:
                    name += fields[4]
                target = (source, source_line, name if len(fields) > 4 else None)
            if keep:
                columns.append(column)
                targets.append(target)
        if keep:
            found[number] = (columns, targets)
        if number >= max(wanted):
            break
    return found


def shown(source):
    """A path from the repo's, a package's or the SDK's own root."""
    if source.startswith('org-dartlang-sdk:'):
        return source
    return re.sub(r'^.*?/(?=(?:pub\.dev|packages|lib)/)', '', source)


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    folder, given = sys.argv[1], sys.argv[2:]
    text = '\n'.join(given) if given else sys.stdin.read()
    positions = []
    for file, offset, line, column in POSITION.findall(text):
        # A map counts columns from 0; an offset already does.
        positions.append((file, 1, int(offset, 16)) if offset else (file, int(line), int(column) - 1))
    if not positions:
        sys.exit('No position like main.dart.wasm:1:1715005 or main.dart.js:1234:56.')
    maps = {}
    for file in {p[0] for p in positions}:
        with open(os.path.join(folder, file + '.map'), encoding='utf-8') as f:
            data = json.load(f)
        maps[file] = data, segments(data['mappings'], {p[1] for p in positions if p[0] == file})
    for file, line, column in positions:
        data, lines = maps[file]
        columns, targets = lines.get(line, ([], []))
        i = bisect.bisect_right(columns, column) - 1
        target = targets[i] if i >= 0 else None
        where = 'no Dart code there'
        if target:
            source, source_line, name = target
            where = f"{shown(data['sources'][source])}:{source_line + 1}"
            if name is not None:
                where += f"  {data['names'][name]}"
        print(f'{file}:{line}:{column + 1}  {where}')


if __name__ == '__main__':
    main()
