#!/usr/bin/env python3
# Writes the cases of args_dump.cpp whose output differs between upstream and
# upstream with tool/upstream_func/deviations.patch (the port's deviations
# from proven upstream bugs, applied to upstream) to stdout:
#
#   args_deviations.py <upstream-output> <patched-output>
#
# test/asmjit/upstream_args_test.dart expects the port to print the patched
# text for these cases and upstream's text for all the others.
import sys


def cases(path):
    result = {}
    header = None
    body = []
    with open(path) as f:
        for line in f:
            if line.startswith('=== '):
                if header is not None:
                    result[header] = body
                header = line
                body = []
            elif header is not None:
                body.append(line)
    if header is not None:
        result[header] = body
    return result


up = cases(sys.argv[1])
fixed = cases(sys.argv[2])
assert list(up.keys()) == list(fixed.keys()), 'the patch changed the cases'
for header, body in fixed.items():
    if up[header] != body:
        sys.stdout.write(header)
        sys.stdout.write(''.join(body))
