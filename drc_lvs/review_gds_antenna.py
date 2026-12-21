import argparse
import json
import re
from collections import Counter
from pathlib import Path

import klayout.db as k
import klayout.rdb as r


def sample_points(polygon):
    bounds = polygon.bbox()
    for n, m in ((2, 2), (1, 1), (1, 3), (3, 1), (3, 3)):
        point = k.DPoint(bounds.left + n * bounds.width() / 4, bounds.bottom + m * bounds.height() / 4)
        if polygon.inside(point):
            yield point


def main():
    parser = argparse.ArgumentParser(description='Map antenna marker polygons to full-stack LVS net names')
    parser.add_argument('markers', type=Path)
    parser.add_argument('lvs_database', type=Path)
    parser.add_argument('destination', type=Path)
    args = parser.parse_args()
    markers = r.ReportDatabase()
    markers.load(str(args.markers))
    lvs = k.LayoutVsSchematic()
    lvs.read(str(args.lvs_database))
    top = lvs.internal_top_cell().name
    if markers.top_cell_name != top:
        raise ValueError('The antenna and LVS reports have different top cells')

    circuit = lvs.netlist().circuit_by_name(top)
    schematic_names = {pair.first().cluster_id: pair.second().name
                       for pair in lvs.xref().each_net_pair(circuit)
                       if pair.first() is not None and pair.second() is not None}
    metal = {info.layer: lvs.layer_by_index(index) for index in lvs.layer_indexes()
             if (info := lvs.layer_info(index)).datatype == 0 and 11 <= info.layer <= 29 and info.layer % 2}
    output = []
    for item in markers.each_item():
        rule = markers.category_by_id(item.category_id()).name()
        cell = markers.cell_by_id(item.cell_id()).name()
        level = re.fullmatch(r'(?:ANTENNA\.METAL(\d+)|METAL(\d+)_ANTENNA)', rule)
        layer = metal.get(9 + 2 * int(level[1] or level[2])) if level else None
        for value in item.each_value():
            if not value.is_polygon() and not value.is_box():
                continue
            polygon = value.polygon() if value.is_polygon() else k.DPolygon(value.box())
            names = set()
            if cell == top and layer is not None:
                for point in sample_points(polygon):
                    net = lvs.probe_net(layer, point)
                    if net is not None and net.cluster_id in schematic_names:
                        names.add(schematic_names[net.cluster_id])
            output.append({'rule': rule, 'cell': cell, 'bbox_um': str(polygon.bbox()),
                           'candidate_nets': sorted(names)})
    counts = Counter(net for row in output for net in row['candidate_nets'])
    result = {'top': top, 'markers': output, 'unique_net_marker_counts': dict(counts),
              'unmapped_markers': sum(not row['candidate_nets'] for row in output)}
    args.destination.write_text(json.dumps(result, indent=2) + '\n', encoding='utf-8')
    print(f'{len(output)} marker polygons, {len(counts)} distinct LVS nets, '
          f'{result["unmapped_markers"]} without a top-level full-stack net match', flush=True)


if __name__ == '__main__':
    main()
