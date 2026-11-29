#!/usr/bin/env python3
# Splits the state machine of a translated `_emit()` (x86_emit.dart,
# a64_emit.dart) into methods of a few hundred lines each.
#
#   python3 tool/upstream_port/split_emit.py <file.dart> <class> <lines-per-part>
#
# The Dart VM does not optimize a function whose unoptimized code exceeds
# `huge_method_cutoff_in_code_size` (or `huge_method_cutoff_in_ast_nodes`):
# run by the JIT (`dart run`, `dart test`) the single `_emit()` of several
# thousand lines stayed unoptimized and made the encoders 3-4 times slower.
# The script expects `_emit()` to be already rewritten so that its locals
# are fields of the class (see the comment above `_emit()` in the files),
# and to end with
#
#     var <state> = <initial state>;
#     loop:
#     while (true) {
#       switch (<state>) {
#         case _S.<state>:
#           ...
#       }
#     }
#   }
#
# It moves the cases into `_emitPart<N>()` methods (consecutive cases, each
# part with its own `loop: while (true) switch (s)` and `default: return s;`
# for the states of other parts), `return;` (the end of the instruction)
# into `return null;`, and writes the dispatcher and the `_emitPartOf` table
# (the part of every state of [_S]). The cases themselves are not changed,
# so the result can still be compared with the translated upstream code.
import re
import sys

path, cls, per_part = sys.argv[1], sys.argv[2], int(sys.argv[3])
src = open(path).read()
lines = src.split('\n')

start = next(i for i, l in enumerate(lines)
             if l.startswith('  void _emit(') and l.endswith('{'))
init = next(i for i in range(start, len(lines))
            if re.match(r'^    var \w+ = ', lines[i]) and
            lines[i + 1] == '    loop:')
var = re.match(r'^    var (\w+) = ', lines[init]).group(1)
assert lines[init + 2] == '    while (true) {', lines[init + 2]
assert lines[init + 3] == f'      switch ({var}) {{', lines[init + 3]
# The end of the switch, the loop and the method.
end = init + 4
while not (lines[end] == '      }' and lines[end + 1] == '    }' and
           lines[end + 2] == '  }'):
    end += 1
cases = lines[init + 4:end]

case_re = re.compile(r'^        case _S\.(\w+):')
blocks = []
prev_case = False
for l in cases:
    m = case_re.match(l)
    if m and not prev_case:
        blocks.append([])
    if not blocks:
        blocks.append([])
    blocks[-1].append(l)
    if m:
        prev_case = True
    elif l.strip() and not l.strip().startswith('//'):
        prev_case = False

parts = []
for b in blocks:
    if not parts or len(parts[-1]) + len(b) > per_part:
        parts.append([])
    parts[-1].extend(b)

enum_start = next(i for i, l in enumerate(lines) if l == 'enum _S {')
enum_end = next(i for i in range(enum_start, len(lines)) if lines[i] == '}')
states = [l.strip().rstrip(',') for l in lines[enum_start + 1:enum_end]
          if l.strip() and not l.strip().startswith('//')]
part_of = {}
for n, p in enumerate(parts):
    for l in p:
        m = case_re.match(l)
        if m:
            assert m.group(1) not in part_of, m.group(1)
            part_of[m.group(1)] = n
missing = [s for s in states if s not in part_of]
assert not missing, missing

out = lines[:init + 1]
out += [
    '    for (;;) {',
    f'      final next = switch (_emitPartOf[{var}.index]) {{',
]
out += [f'        {n} => _emitPart{n}({var}),' for n in range(len(parts))]
out += [
    f"        _ => throw StateError('${var}'),",
    '      };',
    '      if (next == null) return;',
    f'      {var} = next;',
    '    }',
    '  }',
]
for n, p in enumerate(parts):
    body = [re.sub(r'^(\s*)return;$', r'\1return null;', l) for l in p]
    out += [
        '',
        f'  /// States {", ".join(sorted({case_re.match(l).group(1) for l in p if case_re.match(l)}, key=states.index)[:3])}... of [_emit].',
        f'  _S? _emitPart{n}(_S {var}) {{',
        '    loop:',
        '    while (true) {',
        f'      switch ({var}) {{',
    ] + body + [
        '        default:',
        f'          return {var};',
        '      }',
        '    }',
        '  }',
    ]
out += lines[end + 3:]
text = '\n'.join(out)
table = ('\n/// The `_emitPart<N>()` method of every state of [_S] (in the order of\n'
         '/// [_S]); written by tool/upstream_port/split_emit.py.\n'
         'const _emitPartOf = <int>[\n' +
         ''.join(f'  {part_of[s]}, // {s}\n' for s in states) + '];\n')
text = text.rstrip('\n') + '\n' + table
open(path, 'w').write(text)
print(f'{len(parts)} parts, sizes {[len(p) for p in parts]}')
