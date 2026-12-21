import argparse
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as et
from collections import Counter
from pathlib import Path
from xml.sax.saxutils import escape


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def apply_lab_rules(deck, lab_text, include_vias):
    if not re.search(r'Poly\.3\s*\{[^}]*ENCLOSURE active poly < 0\.05\b', lab_text):
        raise ValueError('Expected 50 nm poly extension in the course deck')
    pattern = r'^poly\.enclosing\(gate, 55\.nm, projection\).*"POLY\.3".*$'
    deck, count = re.subn(pattern, lambda match: match[0].replace('55.nm', '50.nm').replace('55nm', '50nm'),
                          deck, flags=re.M)
    if count != 1:
        raise ValueError('Unexpected POLY.3 rule in the pinned deck')
    if include_vias:
        for via in range(1, 10):
            rule = re.search(rf'Via{via}\.1\s*\{{[^}}]*INTERNAL via{via} < (0\.\d+)\b', lab_text)
            if not rule:
                raise ValueError(f'Missing Via{via}.1 minimum width in the course deck')
            minimum = round(float(rule[1]) * 1000)
            pattern = rf'^via{via}\.edges\.without_length\(\d+\.nm\)\.output\([^\n]+$'
            replacement = (f'via{via}.width({minimum}.nm, euclidian).output("VIA{via}.1", '
                           f'"VIA{via}.1 : Minimum width of via{via} per lab deck : {minimum}nm")')
            deck, count = re.subn(pattern, replacement, deck, flags=re.M)
            if count != 1:
                raise ValueError(f'Unexpected VIA{via}.1 rule in the pinned deck')
    return deck


def apply_lab_antenna(deck, lab_text):
    if not re.search(r'^diode = contact AND active\s*$', lab_text, re.M):
        raise ValueError('Expected contact/active diode recognition in the course deck')
    start, marker, end = deck.partition('\nif ANTENNA\n')
    if not marker or '</text>' not in end:
        raise ValueError('Unexpected antenna section in the pinned deck')
    lines = ['if ANTENNA', 'info("Lab antenna checks")', 'diode = cont & active',
             'connect(gate, poly)', 'connect(poly, cont)', 'connect(cont, metal1)', 'connect(metal1, diode)']
    for level in range(11):
        primary = f'metal{level}' if level else 'poly'
        match = re.search(rf'Antenna\.{primary}\s*\{{[^}}]*?NET AREA RATIO[^>]+>\s*(\d+)\s*\[([^]]+)\]',
                          lab_text)
        if not match or not re.search(r'!AREA\(diode\).*?\s*/\s*AREA\(gate\)', match[2], re.S):
            raise ValueError(f'Unexpected antenna area expression for {primary}')
        metals = re.findall(r'(?<![!])AREA\((poly|metal\d+)\)', match[2])
        if not metals or any(layer not in ['poly', *(f'metal{i}' for i in range(1, level + 1))]
                              for layer in metals):
            raise ValueError(f'Unexpected antenna area layers for {primary}')
        if level > 1:
            lines.extend([f'connect(metal{level - 1}, via{level - 1})',
                          f'connect(via{level - 1}, metal{level})'])
        layers = ['"G" => gate', '"D" => diode'] + [f'"{layer}" => {layer}' for layer in metals if layer != primary]
        numerator = ' + '.join('area' if layer == primary else f'area({layer})' for layer in metals)
        expression = f'skip(area(G) <= 0 || area(D) > 0 || ({numerator}) <= {match[1]} * area(G))'
        lines.append(f'evaluate_nets({primary}, {{ {", ".join(layers)} }}, "{expression}")'
                     f'.output("ANTENNA.{primary.upper()}", "Course area ratio {primary}")')
    return start + '\n' + escape('\n'.join(lines) + '\nend\n') + '</text>' + end.split('</text>', 1)[1]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--release', type=Path)
    parser.add_argument('--gds', type=Path)
    parser.add_argument('--top')
    check_modes = parser.add_mutually_exclusive_group()
    check_modes.add_argument('--geometry-only', action='store_true')
    check_modes.add_argument('--antenna-only', action='store_true')
    parser.add_argument('--tiled', action='store_true')
    lab_options = parser.add_mutually_exclusive_group()
    lab_options.add_argument('--lab-poly-extension', action='store_true')
    lab_options.add_argument('--lab-rule-variants', action='store_true')
    parser.add_argument('--lab-antenna', action='store_true')
    args = parser.parse_args()
    if args.tiled and not args.geometry_only:
        parser.error('--tiled requires --geometry-only because antenna is connectivity based')
    if args.lab_antenna and not args.antenna_only:
        parser.error('--lab-antenna requires --antenna-only')
    root = Path(__file__).resolve().parent
    release = args.release.resolve(strict=True) if args.release else root.parent / 'layout' / 'final_result'
    pointer = (release / 'checkpoints_nangate45' / 'export.ckpt').read_text().split(maxsplit=2)
    stream = re.fullmatch(r'aes_top_g_(\d{8}_\d{6}_\d+)', pointer[1])
    if not stream:
        raise ValueError('Unexpected export checkpoint')
    output = release / 'outputs_nangate45' / stream[1]
    manifest = output / 'EXPORT_INFO.txt'
    if args.gds is None:
        gds = output / 'aes_top_layout.gds'
        expected = re.search(r'^aes_top_layout\.gds \d+ bytes SHA-256 ([0-9a-f]{64})$',
                             manifest.read_text(), re.M)
        if not expected or digest(gds) != expected[1]:
            raise ValueError('GDS does not match the approved manifest')
    else:
        gds = args.gds.resolve(strict=True)
    top = args.top or stream[0]
    kit = root / 'freepdk45_inputs'
    deck = kit / 'drc_freepdk45.lydrc'
    expected_deck = next(line.split()[1] for line in (kit / 'SOURCES_SHA256.txt').read_text().splitlines()
                         if line.startswith(deck.name + ' '))
    if digest(deck) != expected_deck:
        raise ValueError('Deck checksum does not match the pinned source')
    binary = next((root / 'tools' / 'klayout-0.30.13-win64').rglob('klayout_app.exe'))
    run = Path(tempfile.mkdtemp(prefix='gds_drc_', dir=root / 'runs'))
    print(f'KLAYOUT_DRC_RUN={run}', flush=True)
    (run / 'INPUT.txt').write_text(f'GDS: {gds}\nGDS SHA-256: {digest(gds)}\nTop: {top}\n'
                                  f'Deck SHA-256: {expected_deck}\nTool: {binary}\n')
    for item in (Path(__file__), manifest, deck, kit / 'SOURCES_SHA256.txt'):
        shutil.copy2(item, run)
    derived = deck.read_text()
    if args.geometry_only:
        derived, antenna_count = re.subn(r'^ANTENNA = true\s*$', 'ANTENNA = false', derived, flags=re.M)
        if antenna_count != 1:
            raise ValueError('Unexpected geometry DRC setup in the pinned deck')
    if args.antenna_only:
        derived, geometry_count = re.subn(r'^(OFFGRID|DRC) = true\s*$', r'\1 = false', derived, flags=re.M)
        if geometry_count != 2:
            raise ValueError('Unexpected antenna DRC setup in the pinned deck')
    if args.tiled:
        derived, count = re.subn(r'^deep\s*$', 'tiles(120.um)\ntile_borders(8.um)', derived, flags=re.M)
        if count != 1:
            raise ValueError('Unexpected hierarchical DRC setup in the pinned deck')
    if args.lab_poly_extension or args.lab_rule_variants:
        lab = root.parent / 'layout/lib/icc_lab/verify/drc/calibreDRC.rul'
        derived = apply_lab_rules(derived, lab.read_text(), args.lab_rule_variants)
        shutil.copy2(lab, run / 'lab_calibreDRC_reference.rul')
    if args.lab_antenna:
        lab = root.parent / 'layout/lib/icc_lab/verify/drc/calibreDRC.rul'
        derived = apply_lab_antenna(derived, lab.read_text())
        shutil.copy2(lab, run / 'lab_calibreDRC_reference.rul')
    if args.lab_poly_extension or args.lab_rule_variants or args.geometry_only or args.antenna_only:
        deck = run / 'FreePDK45_configured.lydrc'
        deck.write_text(derived)
    report = run / 'FreePDK45_DRC.lyrdb'
    opts = ['-b', '-r', str(deck), '-rd', f'input={gds}', '-rd', f'topcell={top}', '-rd', f'output={report}']
    home = root / 'tools' / 'klayout-runhome'
    home.mkdir(exist_ok=True)
    with (run / 'klayout.log').open('w') as log, (run / 'klayout.err').open('w') as err:
        result = subprocess.run([str(binary), *opts], cwd=run, stdout=log, stderr=err,
                                env={**os.environ, 'KLAYOUT_HOME': str(home)},
                                creationflags=subprocess.CREATE_NO_WINDOW)
    if result.returncode or not report.is_file():
        raise RuntimeError(f'KLayout DRC did not finish (exit {result.returncode}). See {run}')
    counts = Counter()
    for event, element in et.iterparse(report, events=('start', 'end')):
        if event == 'start' and element.tag == 'items':
            items = element
        if event == 'end' and element.tag == 'item':
            category = element.findtext('category')
            if category is None:
                raise ValueError('DRC item has no category')
            counts[category] += 1
            items.remove(element)
    total = sum(counts.values())
    scope = 'geometric and off-grid checks' if args.geometry_only else 'full deck as authored'
    if args.antenna_only:
        scope = 'KLayout metal antenna rules'
    if args.lab_antenna:
        scope = 'KLayout translation of course antenna area ratios and diode recognition'
    if args.lab_poly_extension or args.lab_rule_variants:
        scope = scope.replace(' as authored', '') + '; poly extension per lab Calibre deck (50 nm)'
    if args.lab_rule_variants:
        scope += '; minimum via widths per lab Calibre deck'
    summary = f'KLayout FreePDK45 DRC\nScope: {scope}\nTop: {top}\nTotal markers: {total}\n'
    summary += ''.join(f'{category} {count}\n' for category, count in counts.most_common())
    (run / 'SUMMARY.txt').write_text(summary)
    print(summary, end='')
    return 2 if total else 0


if __name__ == '__main__':
    sys.exit(main())
