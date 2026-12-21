import json
import sys
from pathlib import Path

import klayout.db as k


def text_locations(cell, layer, scale):
    return set((s.text.string, s.text.trans.disp.x * scale, s.text.trans.disp.y * scale)
               for s in cell.shapes(layer).each() if s.is_text())


def metal(cell, layer, scale):
    region = k.Region(cell.shapes(layer)).merged()
    return region.transformed(k.ICplxTrans(scale, 0, False, 0, 0))


def main():
    gds, reference, out = map(Path, sys.argv[1:])
    stream, cells = k.Layout(), k.Layout()
    stream.read(str(gds))
    cells.read(str(reference))
    top = stream.top_cell()
    assert top and top.name.startswith('aes_top_g_'), 'Unexpected GDS top'
    grid = min(stream.dbu, cells.dbu)
    stream_scale, ref_scale = round(stream.dbu / grid), round(cells.dbu / grid)
    assert abs(stream.dbu - grid * stream_scale) < 1e-12
    assert abs(cells.dbu - grid * ref_scale) < 1e-12
    stream_layer, ref_layer = stream.find_layer(11, 0), cells.find_layer(11, 0)
    assert stream_layer is not None and ref_layer is not None
    checked = []
    for index in sorted(set(inst.cell_index for inst in top.each_inst())):
        abstract = stream.cell(index)
        ref = cells.cell(abstract.name)
        if ref is None:
            raise ValueError('Missing reference layout for ' + abstract.name)
        abstract_m1 = metal(abstract, stream_layer, stream_scale)
        full_m1 = metal(ref, ref_layer, ref_scale)
        before = text_locations(abstract, stream_layer, stream_scale)
        after = text_locations(ref, ref_layer, ref_scale)
        checked.append({
            'cell': abstract.name,
            'metal1_abstract_area_outside_reference_dbu2': (abstract_m1 - full_m1).area(),
            'metal1_reference_area_not_in_abstract_dbu2': (full_m1 - abstract_m1).area(),
            'same_metal1_labels': before == after,
            'abstract_labels': len(before),
            'reference_labels': len(after),
        })
    report = {
        'top': top.name,
        'dbu_um': stream.dbu,
        'comparison_grid_um': grid,
        'top_instance_count': sum(1 for _ in top.each_inst()),
        'top_metal1_labels': len(text_locations(top, stream_layer, stream_scale)),
        'stream_layers': sorted(str(x) for x in stream.layer_infos()),
        'reference_layers': sorted(str(x) for x in cells.layer_infos()),
        'cells': checked,
    }
    out.write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')
    print('INSPECTED', report['top'], len(checked), 'standard-cell masters')
    print('ABSTRACT_M1_OUTSIDE_REFERENCE', sum(x['metal1_abstract_area_outside_reference_dbu2'] > 0 for x in checked))
    print('DIFFERENT_M1_LABELS', sum(not x['same_metal1_labels'] for x in checked))


if __name__ == '__main__':
    main()
