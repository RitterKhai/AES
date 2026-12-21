import json
import sys
from pathlib import Path

import klayout.db as k


def main():
    ref_path, assembly_path, out_path = map(Path, sys.argv[1:])
    source = k.Layout()
    source.read(str(ref_path))
    names = json.loads(assembly_path.read_text())['masters']
    probe = source.create_cell('AES_NANGATE45_MASTER_PROBE')
    spacing = round(20 / source.dbu)
    for number, name in enumerate(names):
        cell = source.cell(name)
        if cell is None:
            raise ValueError('Missing Nangate master ' + name)
        x, y = number % 10 * spacing, number // 10 * spacing
        probe.insert(k.CellInstArray(cell.cell_index(), k.Trans(x, y)))
    options = k.SaveLayoutOptions()
    options.select_cell(probe.cell_index())
    source.write(str(out_path), options)
    print(f'WROTE {len(names)} separated master cells to {out_path}')


if __name__ == '__main__':
    main()
