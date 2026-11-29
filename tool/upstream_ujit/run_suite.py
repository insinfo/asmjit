# Runs tool/upstream_ujit/suite_dump (upstream) and suite_listing.dart (port)
# for the given profiles and vector widths and compares the final assembly of
# every function of upstream's UniCompiler test suite shapes.
#
#   python3 run_suite.py <suite_dump> <out-dir> <x86|a64> [profile:width ...]
#
# x86 without profile:width arguments runs every profile at 128 bits, the
# AVX2+ profiles also at 256 bits and the AVX-512 ones at 512 bits (the dump
# is an x86_64 binary; on Apple Silicon it runs under Rosetta); a64 runs
# `a64:128`. Absolute addresses (the constant table pointer) are replaced by
# `<addr>`. Only the cases the port builds run upstream (the operations the
# port rejects trap upstream). Prints the number of differing cases per group
# and writes
# <out-dir>/suite_diff_<profile>_<width>.txt. Run from the repository root.
import os
import platform
import re
import subprocess
import sys
from collections import OrderedDict, Counter

HERE = os.path.dirname(os.path.abspath(__file__))
dump = sys.argv[1]
out = sys.argv[2]
arch = sys.argv[3]
os.makedirs(out, exist_ok=True)

profiles = ['sse2', 'sse3', 'ssse3', 'sse41', 'sse42', 'avx', 'avx2',
            'avx2fma', 'avx512', 'avx512x']
runs = sys.argv[4:]
if not runs:
    if arch == 'a64':
        runs = ['a64:128']
    else:
        runs = ['%s:128' % p for p in profiles]
        runs += ['%s:256' % p for p in profiles[6:]]
        runs += ['%s:512' % p for p in profiles[8:]]

cases = os.path.join(out, 'suite_cases_%s.txt' % arch)
# UJIT_REUSE_CASES=1 keeps an existing case list (parallel runs).
if not (os.environ.get('UJIT_REUSE_CASES') == '1' and os.path.exists(cases)):
    subprocess.check_call(['dart', 'run', os.path.join(HERE, 'suite_listing.dart'),
                           '--cases', cases, arch])
prefix = ['arch', '-x86_64'] if arch == 'x86' and platform.machine() == 'arm64' else []


def run_upstream(profile, width, path, case_file):
    n = sum(1 for l in open(case_file) if len(l.split()) >= 3)
    with open(path, 'w') as f:
        first = 0
        while first < n:
            p = subprocess.run(prefix + [dump, case_file, profile, width, str(first)],
                               stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
            text = p.stdout.decode(errors='replace')
            f.write(text)
            done = text.count('\n=== ') + (1 if text.startswith('=== ') else 0)
            if p.returncode == 0:
                break
            if not text.endswith('\n'):
                f.write('\n')
            f.write('!crash %d\n' % p.returncode)
            first += max(done, 1)


def load(path):
    res = OrderedDict()
    cur = None
    for line in open(path, errors='replace'):
        line = line.rstrip('\n')
        if line.startswith('=== '):
            cur = line[4:]
            res[cur] = []
        elif cur is not None:
            res[cur].append(line)
    return res


def norm(lines):
    o = []
    for l in lines:
        # The port's register allocator doesn't annotate the code
        # (kRAAnnotate comments).
        l = re.sub(r'\s*;.*$', '', l)
        # Absolute addresses (the constant table) differ from run to run.
        l = re.sub(r'\b[0-9]{10,}\b', lambda m: '<addr>' if int(m.group(0)) >= 1 << 32 else m.group(0), l)
        l = re.sub(r'\b0x[0-9A-Fa-f]{9,}\b', '<addr>', l)
        o.append(l.rstrip())
    return o


def unsupported(lines):
    return any(l.startswith('!crash') or l.startswith('!exception') or
               'AsmJit Error' in l or l.startswith('!unknown') for l in lines)


for r in runs:
    profile, width = r.split(':')
    up = os.path.join(out, 'suite_up_%s_%s.txt' % (profile, width))
    port = os.path.join(out, 'suite_port_%s_%s.txt' % (profile, width))
    with open(port, 'w') as f:
        subprocess.check_call(['dart', 'run', os.path.join(HERE, 'suite_listing.dart'),
                               cases, profile, width], stdout=f)
    p = load(port)
    # Upstream only builds the cases the port builds: the operations the port
    # rejects (it throws) trap upstream (ASMJIT_NOT_REACHED()), and every trap
    # costs a restart of the dump.
    built = os.path.join(out, 'suite_cases_%s_%s.txt' % (profile, width))
    with open(built, 'w') as f:
        for k, v in p.items():
            if not unsupported(v):
                f.write(k + '\n')
    if not (os.environ.get('UJIT_REUSE_UPSTREAM') == '1' and os.path.exists(up)):
        run_upstream(profile, width, up, built)
    u = load(up)
    total = Counter()
    diff = Counter()
    skipped = Counter()
    with open(os.path.join(out, 'suite_diff_%s_%s.txt' % (profile, width)), 'w') as f:
        for k, v in u.items():
            g = k.split(' ')[0]
            pv = p.get(k, ['<missing>'])
            # Cases one side doesn't build (an unsupported operation traps
            # upstream; the port throws) are not compared.
            if unsupported(v) or unsupported(pv):
                if not (unsupported(v) and unsupported(pv)):
                    diff[g] += 1
                    f.write('### %s\n' % k)
                    f.write(''.join('  U %s\n' % l for l in v))
                    f.write(''.join('  P %s\n' % l for l in pv))
                else:
                    skipped[g] += 1
                continue
            total[g] += 1
            if norm(v) != norm(pv):
                diff[g] += 1
                f.write('### %s\n' % k)
                f.write(''.join('  U %s\n' % l for l in v))
                f.write(''.join('  P %s\n' % l for l in pv))
    print('%-8s %-4s %s' % (profile, width, '  '.join(
        '%s %d/%d' % (g, diff[g], total[g]) for g in total)), flush=True)
