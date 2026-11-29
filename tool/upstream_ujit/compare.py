# Compares two listings written by a64_dump / a64_listing.dart case by case.
#
#   python3 compare.py upstream.txt port.txt [--all]
#
# Prints the cases whose instructions differ (upstream first, then the port)
# and a summary per operation group.
import re
import sys
from collections import OrderedDict, Counter


def load(path):
    cases = OrderedDict()
    cur = None
    for line in open(path):
        line = line.rstrip('\n')
        if line.startswith('=== '):
            cur = line[4:]
            cases[cur] = []
        elif cur is not None:
            cases[cur].append(line)
    return cases


def norm(lines):
    # Constants: upstream addresses the global table through a pointer loaded
    # with `mov common_table_ptr, <address>`; ignore how the pointer is made.
    out = []
    for l in lines:
        if l.startswith('!finalize'):
            continue
        if re.match(r'^(mov|adr) (common|local)_table_ptr', l):
            continue
        l = re.sub(r'\b(common|local)_table_ptr\b', 'table_ptr', l)
        # The port's Formatter prints a stack area without upstream's `&`.
        l = l.replace('[&', '[')
        l = re.sub(r'\[table_ptr(, #?-?(0x)?[0-9A-Fa-f]+)?\]', '[table_ptr+N]', l)
        # Constant registers are named by value upstream (`c_0x3F800000`).
        l = re.sub(r'\bL[0-9]+\b', 'L', l)
        l = re.sub(r'\b(c_0x[0-9A-F]+|vec_const)\b', 'CONST', l)
        out.append(l)
    return out


up = load(sys.argv[1])
port = load(sys.argv[2])
show_all = '--all' in sys.argv
diff_groups = Counter()
total = Counter()
for k, v in up.items():
    g = k.split(' ')[0]
    total[g] += 1
    p = port.get(k)
    # An operation upstream doesn't support (it traps in
    # ASMJIT_NOT_REACHED(), x86_dump prints `!crash`) is expected to throw in
    # the port.
    if p is not None and any(l.startswith('!crash') for l in v) and \
            any(l.startswith('!exception') for l in p):
        continue
    # Upstream's error handler returns and the code generation goes on; the
    # port throws after reporting the error, so only the first error is
    # compared.
    ue = [l for l in v if l.startswith('!error')]
    pe = [l for l in (p or []) if l.startswith('!error')]
    if ue and pe and ue[0] == pe[0]:
        continue
    if p is None or norm(v) != norm(p):
        diff_groups[g] += 1
        print('### ' + k)
        for l in v:
            print('  U ' + l)
        for l in (p or ['<missing>']):
            print('  P ' + l)
print('--- summary (differing / total)')
for g in total:
    print('%-10s %d / %d' % (g, diff_groups[g], total[g]))
