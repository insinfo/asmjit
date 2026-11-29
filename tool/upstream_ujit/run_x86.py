# Runs tool/upstream_ujit/x86_dump (upstream) and x86_listing.dart (port) for
# the given CPU profiles and vector widths and compares the listings with
# compare.py.
#
#   python3 run_x86.py <x86_dump> <out-dir> [profile:width ...]
#
# Without profile:width arguments every profile runs at 128 bits, the AVX2+
# profiles also at 256 bits and the AVX-512 profiles at 512 bits. Upstream
# traps (ASMJIT_NOT_REACHED() in a Release build) on a few cases; those are
# printed as `!crash` and the dump restarts after them. Under Rosetta the
# x86_64 binary is started with `arch -x86_64`. Run from the repository root.
import os
import platform
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
dump = sys.argv[1]
out = sys.argv[2]
os.makedirs(out, exist_ok=True)

profiles = ['sse2', 'sse3', 'ssse3', 'sse41', 'sse42', 'avx', 'avx2',
            'avx2fma', 'avx512', 'avx512x']
runs = sys.argv[3:]
if not runs:
    runs = ['%s:128' % p for p in profiles]
    runs += ['%s:256' % p for p in profiles[6:]]
    runs += ['%s:512' % p for p in profiles[8:]]

cases = os.path.join(out, 'cases.txt')
subprocess.check_call(['dart', 'run', os.path.join(HERE, 'x86_listing.dart'),
                       '--cases', cases])
n_cases = sum(1 for l in open(cases) if len(l.split()) >= 3)
prefix = ['arch', '-x86_64'] if platform.machine() == 'arm64' else []


def run_upstream(profile, width, path):
    with open(path, 'w') as f:
        first = 0
        while first < n_cases:
            p = subprocess.run(prefix + [dump, cases, profile, width, str(first)],
                               stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
            text = p.stdout.decode()
            f.write(text)
            done = text.count('\n=== ') + (1 if text.startswith('=== ') else 0)
            if p.returncode == 0:
                break
            if not text.endswith('\n'):
                f.write('\n')
            f.write('!crash %d\n' % p.returncode)
            first += max(done, 1)


for r in runs:
    profile, width = r.split(':')
    up = os.path.join(out, 'up_%s_%s.txt' % (profile, width))
    port = os.path.join(out, 'port_%s_%s.txt' % (profile, width))
    # UJIT_REUSE_UPSTREAM=1 keeps an existing upstream listing (the case list
    # must not have changed).
    if not (os.environ.get('UJIT_REUSE_UPSTREAM') == '1' and os.path.exists(up)):
        run_upstream(profile, width, up)
    with open(port, 'w') as f:
        subprocess.check_call(['dart', 'run', os.path.join(HERE, 'x86_listing.dart'),
                               cases, profile, width], stdout=f)
    diff = os.path.join(out, 'diff_%s_%s.txt' % (profile, width))
    with open(diff, 'w') as f:
        subprocess.call(['python3', os.path.join(HERE, 'compare.py'), up, port], stdout=f)
    summary = open(diff).read().split('--- summary')[-1].strip().replace('\n', '  ')
    print('%-8s %-4s %s' % (profile, width, summary))
