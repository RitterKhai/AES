from __future__ import print_function

import os
import re
import shutil
import sys


def replace_directive(text, name, value):
    pattern = r'^' + name + r'\s+"[^"\r\n]+"[^\r\n]*$'
    text, count = re.compile(pattern, re.M).subn(name + ' "' + value + '"', text)
    if count != 1:
        raise ValueError('Expected exactly one ' + name + ' directive')
    return text


project, bundle, top, stream, out = sys.argv[1:]
kit = os.path.join(project, 'layout', 'lib', 'icc_lab', 'verify')
os.mkdir(out)
for mode in ('drc', 'lvs'):
    work = os.path.join(out, mode)
    os.mkdir(work)
    name = 'calibre' + mode.upper() + '.rul'
    with open(os.path.join(kit, mode, name)) as source:
        deck = source.read()
    deck = replace_directive(deck, 'LAYOUT PATH', os.path.join(bundle, 'aes_top_layout.gds'))
    deck = replace_directive(deck, 'LAYOUT PRIMARY', stream)
    if mode == 'lvs':
        deck = replace_directive(deck, 'SOURCE PRIMARY', top)
        deck = replace_directive(deck, 'SOURCE PATH', './aes_top.spi')
        for name_to_copy in ('NangateOpenCellLibrary_lvs.v', 'NangateOpenCellLibrary_lvs.spi'):
            shutil.copyfile(os.path.join(kit, mode, name_to_copy), os.path.join(work, name_to_copy))
    with open(os.path.join(work, name), 'w') as target:
        target.write(deck)

with open(os.path.join(out, 'SOURCE_VERILOG.txt'), 'w') as target:
    target.write(os.path.join(bundle, 'aes_top_layout.v') + '\n')

with open(os.path.join(out, 'lvs', 'convert_source.sh'), 'w') as target:
    target.write('''#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
read -r netlist < ../SOURCE_VERILOG.txt
v2lvs -v "$netlist" -l NangateOpenCellLibrary_lvs.v \\
    -s NangateOpenCellLibrary_lvs.spi -o aes_top.spi -s1 VDD -s0 VSS
''')
