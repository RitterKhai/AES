import json
import re
import sys
from pathlib import Path

import klayout.db as k

sys.path.insert(0, str(Path(__file__).resolve().parent))
from inspect_gds import metal, text_locations


def def_pins(path, dbu):
    pins = []
    current_power = None
    in_pins = False
    supply_points = set()
    entry = ''
    with path.open() as file:
        for line in file:
            units = re.match(r'UNITS DISTANCE MICRONS (\d+) ;', line)
            if units:
                scale = 1 / (int(units[1]) * dbu)
            if line.startswith('PINS '):
                expected_count = int(line.split()[1])
                in_pins = True
            elif line.startswith('END PINS'):
                in_pins = False
            elif in_pins:
                entry += line
                if ';' not in line:
                    continue
                name = re.match(r'^\s*-\s+(\S+)', entry)[1]
                box = re.search(r'\+ LAYER metal(\d+)\s+\( (-?\d+) (-?\d+) \)\s+\( (-?\d+) (-?\d+) \)', entry)
                point = re.search(r'\+ (?:PLACED|FIXED) \( (-?\d+) (-?\d+) \) (\w+)', entry)
                if name not in ('VDD', 'VSS'):
                    if not box or not point or point[3] != 'N':
                        raise ValueError('Unexpected pin geometry: ' + entry)
                    layer, x1, y1, x2, y2 = map(int, box.groups())
                    x, y = int(point[1]), int(point[2])
                    rect = k.Box(round((x + x1) * scale), round((y + y1) * scale),
                                 round((x + x2) * scale), round((y + y2) * scale))
                    pins.append((name, layer, rect.center().x, rect.center().y, rect))
                entry = ''
            power = re.match(r'^\s*- (VDD|VSS)\s*$', line)
            if power:
                current_power = power[1]
            if current_power:
                stripe = re.match(r'^\s*\+ ROUTED metal(\d+) \d+ \+ SHAPE STRIPE \( (\d+) (\d+) \) \( (\d+) \* \)', line)
                if stripe:
                    layer, x1, y, x2 = map(int, stripe.groups())
                    pins.append((current_power, layer, round((x1 + x2) / 2 * scale), round(y * scale), None))
                    supply_points.add(current_power)
                    current_power = None
                    if len(supply_points) == 2:
                        break
    if len(pins) != expected_count or len({p[0] for p in pins}) != expected_count:
        raise ValueError('Missing or duplicated DEF pin locations')
    return pins


def pin_on_metal(cell, layer, x, y):
    point = k.Point(x, y)
    for shape in cell.shapes(layer).each_overlapping(k.Box(x - 1, y - 1, x + 1, y + 1)):
        if shape.is_box() and shape.box.contains(point):
            return True
        if shape.is_path() and shape.path.polygon().inside(point):
            return True
        if shape.is_polygon() and shape.polygon.inside(point):
            return True
        if shape.is_simple_polygon() and shape.simple_polygon.inside(point):
            return True
    return False


def restore_port_shape(cell, layer, rect):
    present = k.Region()
    for shape in cell.shapes(layer).each_touching(rect):
        if shape.is_box():
            present.insert(shape.box)
        elif shape.is_path():
            present.insert(shape.path.polygon())
        elif shape.is_polygon() or shape.is_simple_polygon():
            present.insert(shape.polygon)
    wanted = k.Region(rect)
    if present.interacting(wanted).is_empty():
        return False, False
    missing = wanted - present
    if not missing.is_empty():
        cell.shapes(layer).insert(missing)
    return True, not missing.is_empty()


def main():
    gds, master_gds, def_path, output = map(Path, sys.argv[1:])
    stream, masters = k.Layout(), k.Layout()
    stream.read(str(gds))
    masters.read(str(master_gds))
    top = stream.top_cell()
    assert top and top.name.startswith('aes_top_g_')

    merged = k.Layout()
    merged.dbu = min(masters.dbu, stream.dbu)
    target = merged.create_cell(top.name)
    target.copy_tree(top)
    if target.dbbox() != top.dbbox():
        raise ValueError('Top physical bounds changed during database-unit conversion')
    m1 = merged.find_layer(11, 0)
    ref_m1 = masters.find_layer(11, 0)
    m1_label = merged.layer(11, 1)
    mapping = k.LayerMapping()
    for layer in masters.layer_indexes():
        info = masters.get_info(layer)
        if info.datatype == 0 and 1 <= info.layer <= 29:
            mapping.map(layer, merged.layer(info))
    scale = round(masters.dbu / merged.dbu)
    masters_used = []
    for index in sorted({inst.cell_index for inst in target.each_inst()}):
        abstract = merged.cell(index)
        ref = masters.cell(abstract.name)
        if ref is None:
            raise ValueError('Missing GDS master: ' + abstract.name)
        m_ref = metal(ref, ref_m1, scale)
        if not (metal(abstract, m1, 1) - m_ref).is_empty():
            raise ValueError('Abstract metal differs from reference on ' + abstract.name)
        before = text_locations(abstract, m1, 1)
        after = text_locations(ref, ref_m1, scale)
        if {x[0] for x in before} != {x[0] for x in after}:
            raise ValueError('Reference pin labels differ for ' + abstract.name)
        polygons = list(m_ref.each_merged())
        for name, x, y in before:
            if not any(poly.inside(k.Point(x, y)) and
                       any(name == source and poly.inside(k.Point(sx, sy)) for source, sx, sy in after)
                       for poly in polygons):
                raise ValueError('Reference label does not resolve to the same metal: ' + abstract.name + '/' + name)
        abstract.clear()
        abstract.copy_shapes(ref, mapping)
        for name, x, y in after:
            abstract.shapes(m1_label).insert(k.Text(name, k.Trans(x, y)))
        masters_used.append(abstract.name)

    pins = def_pins(def_path, merged.dbu)
    restored_ports = []
    for name, number, x, y, rect in pins:
        layer_number = 9 + 2 * number
        layer = merged.find_layer(layer_number, 0)
        if rect is not None:
            touches, restored = restore_port_shape(target, layer, rect)
            if not touches:
                raise ValueError('DEF pin rectangle misses GDS routing: ' + name)
            if restored:
                restored_ports.append(name)
        elif not pin_on_metal(target, layer, x, y):
            raise ValueError('DEF pin location misses GDS metal: ' + name)
        target.shapes(merged.layer(layer_number, 1)).insert(k.Text(name, k.Trans(x, y)))
    save_options = k.SaveLayoutOptions()
    save_options.gds2_write_timestamps = False
    merged.write(str(output), save_options)
    report = {'source': str(gds), 'reference_masters': str(master_gds), 'top': top.name,
              'layout_dbu_um': merged.dbu, 'def_labels': len(pins), 'masters': masters_used,
              'restored_def_port_shapes': restored_ports}
    output.with_suffix('.json').write_text(json.dumps(report, indent=2) + '\n')
    print(f'WROTE {output} with {len(masters_used)} verified cell masters and {len(pins)} port labels')


if __name__ == '__main__':
    main()
