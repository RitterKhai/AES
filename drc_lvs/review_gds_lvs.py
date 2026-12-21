import json
import sys
from collections import Counter
from pathlib import Path

import klayout.db as k


def circuit_summary(circuit):
    if circuit is None:
        return None
    return {'name': circuit.name, 'pins': circuit.pin_count(),
            'instances': sum(1 for _ in circuit.each_subcircuit()),
            'nets': sum(1 for _ in circuit.each_net())}


def summarize(lvs):
    # Release all borrowed KLayout objects before the owner is destroyed.
    crossref = lvs.xref()
    circuits = []
    top_nets = Counter()
    examples = []
    unlisted_schematic_nets = []
    for pair in crossref.each_circuit_pair():
        layout, schematic = pair.first(), pair.second()
        summary = {'status': str(pair.status()), 'layout': circuit_summary(layout),
                   'schematic': circuit_summary(schematic)}
        circuits.append(summary)
        if layout is None or not layout.name.startswith('aes_top_g_'):
            continue
        compared_schematic_names = set()
        for net in crossref.each_net_pair(layout):
            first, second = net.first(), net.second()
            if second is not None:
                compared_schematic_names.add(second.name)
            status = str(net.status())
            top_nets[status] += 1
            if len(examples) < 25 and status != 'Match':
                examples.append({'status': status, 'layout': first.name if first else None,
                                 'schematic': second.name if second else None})
        if schematic is not None:
            for net in schematic.each_net():
                if net.name not in compared_schematic_names:
                    unlisted_schematic_nets.append({'name': net.name, 'top_pins': net.pin_count(),
                                                    'instance_pins': net.subcircuit_pin_count(),
                                                    'device_terminals': net.terminal_count()})
    return {'circuit_status': dict(Counter(row['status'] for row in circuits)),
            'circuit_pairs': circuits, 'top_net_status': dict(top_nets), 'unpaired_net_examples': examples,
            'unlisted_schematic_nets': unlisted_schematic_nets}


def main():
    report, destination = map(Path, sys.argv[1:])
    lvs = k.LayoutVsSchematic()
    lvs.read(str(report))
    output = summarize(lvs)
    destination.write_text(json.dumps(output, indent=2) + '\n')
    for row in output['circuit_pairs']:
        if any(item and item['name'].startswith('aes_top_g_') for item in (row['layout'], row['schematic'])):
            print(row, flush=True)
    print('Top-level net matches:', output['top_net_status'], flush=True)
    if output['unlisted_schematic_nets']:
        print('Schematic nets absent from comparator cross-reference:', output['unlisted_schematic_nets'][:25], flush=True)


if __name__ == '__main__':
    main()
