import argparse
import csv
import hashlib
import json
import re
from collections import Counter
from pathlib import Path


def def_connections(path, wanted):
    found = {}
    name = None
    with path.open() as stream:
        for line in stream:
            if line.startswith('NETS '):
                break
        for line in stream:
            if line.startswith('END NETS'):
                break
            entry = re.match(r'^\s+- (\S+)', line)
            if entry:
                name = entry[1] if entry[1].upper() in wanted else None
                if name:
                    if name.upper() in found:
                        raise ValueError('Ambiguous DEF net name: ' + name)
                    found[name.upper()] = (name, [])
            elif name and line.lstrip().startswith('+'):
                name = None
            elif name:
                endpoints = re.findall(r'\(\s*(\S+)\s+(\S+)\s*\)', line)
                found[name.upper()][1].extend(endpoints)
    if found.keys() != wanted.keys():
        raise ValueError('Missing DEF net names: ' + ', '.join(sorted(wanted.keys() - found.keys())))
    return found


def write_def_rows(path, output):
    units = None
    count = 0
    with path.open() as stream, output.open('w', newline='') as dest:
        writer = csv.writer(dest, delimiter='\t', lineterminator='\n')
        writer.writerow(('left', 'bottom', 'right', 'orientation'))
        for line in stream:
            if line.startswith('COMPONENTS '):
                break
            if match := re.match(r'UNITS DISTANCE MICRONS (\d+) ;', line):
                units = int(match[1])
            if not line.startswith('ROW '):
                continue
            match = re.fullmatch(r'ROW \S+ unit (\d+) (\d+) (N|FS) DO (\d+) BY 1 STEP (\d+) 0 ;\s*', line)
            if not match or not units:
                raise ValueError('Unexpected Nangate45 DEF row: ' + line)
            x, y, sites, pitch = map(int, (match[1], match[2], match[4], match[5]))
            if pitch * 100 != 19 * units:
                raise ValueError('Unexpected Nangate45 row site width')
            writer.writerow((f'{x / units:.4f}', f'{y / units:.4f}', f'{(x + sites * pitch) / units:.4f}', match[3]))
            count += 1
    if not count:
        raise ValueError('Missing Nangate45 DEF rows')


def main():
    parser = argparse.ArgumentParser(description='Resolve independent antenna markers against the same export DEF')
    parser.add_argument('report', type=Path)
    parser.add_argument('bundle', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--rows', type=Path)
    args = parser.parse_args()
    report = json.loads(args.report.read_text())
    manifest = (args.bundle / 'EXPORT_INFO.txt').read_text()
    if 'Streamed CEL: ' + report['top'] not in manifest.splitlines():
        raise ValueError('Antenna markers and export manifest use different CELs')
    def_file = args.bundle / 'aes_top_layout.def'
    record = re.search(r'^aes_top_layout\.def \d+ bytes SHA-256 ([a-f0-9]{64})$', manifest, re.M)
    with def_file.open('rb') as stream:
        if not record or hashlib.file_digest(stream, 'sha256').hexdigest() != record[1]:
            raise ValueError('DEF differs from export manifest')

    hits = {}
    for marker in report['markers']:
        rule = re.fullmatch(r'ANTENNA\.METAL(\d+)', marker['rule'])
        if not rule or len(marker['candidate_nets']) != 1:
            raise ValueError('Unresolved antenna marker: ' + str(marker))
        net = marker['candidate_nets'][0].upper()
        hits.setdefault(net, []).append(int(rule[1]))

    connections = def_connections(def_file, hits)
    with args.output.open('w', newline='') as stream:
        writer = csv.writer(stream, delimiter='\t', lineterminator='\n')
        writer.writerow(('net', 'first_metal', 'markers', 'ports', 'instance_pins'))
        for key, (name, pins) in sorted(connections.items()):
            if not pins:
                raise ValueError('Missing DEF endpoints: ' + name)
            ports = ','.join(pin for instance, pin in pins if instance == 'PIN')
            writer.writerow((name, min(hits[key]), len(hits[key]), ports,
                             sum(instance != 'PIN' for instance, _ in pins)))
    print(f'{len(connections)} DEF nets, earliest marker layers {dict(sorted(Counter(map(min, hits.values())).items()))}')
    if args.rows:
        write_def_rows(def_file, args.rows)


if __name__ == '__main__':
    main()
