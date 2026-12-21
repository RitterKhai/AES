import argparse
import hashlib
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path


def sha256(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def main():
    parser = argparse.ArgumentParser(description='Verify the Nangate45 AES engineering GDS')
    parser.add_argument('--check', choices=('both', 'drc', 'lvs'), default='both')
    parser.add_argument('--with-antenna', action='store_true', help='also evaluate the course antenna area ratios')
    parser.add_argument('--release', type=Path, help='read a candidate layout without publishing it')
    args = parser.parse_args()
    if args.with_antenna and args.check == 'lvs':
        parser.error('--with-antenna requires a DRC check')
    root = Path(__file__).resolve().parent
    project = root.parent
    approved_release = project / 'layout/final_result'
    release = args.release.resolve(strict=True) if args.release else approved_release
    _, top, _ = (release / 'checkpoints_nangate45/export.ckpt').read_text().split(maxsplit=2)
    match = re.fullmatch(r'aes_top_g_(\d{8}_\d{6}_\d+)', top)
    if not match:
        raise ValueError('Unexpected AES export CEL')
    bundle = release / 'outputs_nangate45' / match[1]
    export = bundle / 'EXPORT_INFO.txt'
    manifest = export.read_text()
    for extension in ('gds', 'def', 'v'):
        leaf = 'aes_top_layout.' + extension
        item = re.search(r'^' + re.escape(leaf) + r' \d+ bytes SHA-256 ([a-f0-9]{64})$', manifest, re.M)
        if not item or sha256(bundle / leaf) != item[1]:
            raise ValueError('Input does not match export manifest: ' + leaf)

    kit = root / 'freepdk45_inputs'
    origins = kit / 'SOURCES_SHA256.txt'
    for line in origins.read_text().splitlines():
        file, expected, _ = line.split(maxsplit=2)
        if sha256(kit / file) != expected:
            raise ValueError('Pinned reference checksum differs: ' + file)

    run = Path(tempfile.mkdtemp(prefix='gds_checks_', dir=root / 'runs'))
    script_dir = run / 'scripts'
    script_dir.mkdir()
    for name in ('run_gds_checks.py', 'prepare_gds.py', 'inspect_gds.py', 'build_spice.py',
                 'run_gds_drc.py', 'run_gds_lvs.py', 'review_gds_lvs.py', 'review_gds_antenna.py',
                 'gds_standard_cell.lvs'):
        shutil.copy2(root / name, script_dir)
    shutil.copy2(export, run)
    shutil.copy2(origins, run)
    print('GDS_CHECK_RUN=' + str(run), flush=True)

    def invoke(script, argv, name, run_prefix=None, timeout=None):
        command = [sys.executable, str(root / script), *map(str, argv)]
        with (run / (name + '.log')).open('w', encoding='utf-8') as log:
            try:
                result = subprocess.run(command, cwd=root, stdout=log, stderr=subprocess.STDOUT, timeout=timeout)
            except subprocess.TimeoutExpired:
                log.write(f'Optional report review timed out after {timeout} seconds.\n')
                return 124
        if run_prefix:
            log = (run / (name + '.log')).read_text(encoding='utf-8', errors='replace')
            location = re.search(r'^' + run_prefix + r'=(.+)$', log, re.M)
            if location:
                source = Path(location[1]).resolve(strict=True)
                if source.parent != root / 'runs':
                    raise ValueError('Unexpected subrun destination')
                shutil.copytree(source, run / name)
        return result.returncode

    completed = run / 'aes_top_complete.gds'
    if invoke('prepare_gds.py', [bundle / 'aes_top_layout.gds', kit / 'NangateOpenCellLibrary.gds',
                               bundle / 'aes_top_layout.def', completed], 'assembly'):
        raise RuntimeError('GDS assembly failed. See ' + str(run))
    states = {}
    if args.check in ('both', 'lvs'):
        schematic = run / 'aes_top_source.spi'
        source_status = invoke('build_spice.py', [bundle / 'aes_top_layout.v', kit / 'NangateOpenCellLibrary.cdl',
                                                 schematic, top, bundle / 'aes_top_layout.def'], 'spice')
        if source_status:
            states['KLayout standard-cell LVS'] = 'SOURCE ERROR'
        else:
            status = invoke('run_gds_lvs.py', [completed, schematic, completed.with_suffix('.json')],
                            'lvs', 'KLAYOUT_LVS_RUN')
            states['KLayout standard-cell LVS'] = {0: 'MATCH', 2: 'MISMATCH'}.get(status, 'EXECUTION ERROR')
            report = run / 'lvs' / 'standard_cell.lvsdb'
            if report.is_file():
                invoke('review_gds_lvs.py', [report, run / 'lvs' / 'LVS_DIAGNOSTICS.json'], 'lvs_review', timeout=180)
    if args.check in ('both', 'drc'):
        geometry = ['--release', release, '--gds', completed, '--lab-rule-variants', '--geometry-only']
        outcomes = {0: 'PASS', 2: 'MARKERS PRESENT'}
        if args.with_antenna:
            antenna = ['--release', release, '--gds', completed, '--antenna-only', '--lab-antenna']
            with ThreadPoolExecutor(max_workers=2) as executor:
                geometric_check = executor.submit(invoke, 'run_gds_drc.py', geometry, 'drc', 'KLAYOUT_DRC_RUN')
                antenna_check = executor.submit(invoke, 'run_gds_drc.py', antenna, 'antenna', 'KLAYOUT_DRC_RUN')
                geometry_status = geometric_check.result()
                antenna_status = antenna_check.result()
        else:
            geometry_status = invoke('run_gds_drc.py', geometry, 'drc', 'KLAYOUT_DRC_RUN')
        states['KLayout DRC (geometry and off-grid)'] = outcomes.get(geometry_status, 'EXECUTION ERROR')
        if args.with_antenna:
            states['KLayout course antenna translation'] = outcomes.get(antenna_status, 'EXECUTION ERROR')
            lvs_database = run / 'lvs' / 'standard_cell.lvsdb'
            markers = run / 'antenna' / 'FreePDK45_DRC.lyrdb'
            if antenna_status == 2 and lvs_database.is_file() and markers.is_file():
                invoke('review_gds_antenna.py', [markers, lvs_database, run / 'antenna' / 'NETS.json'],
                       'antenna_review', timeout=180)

    result = '\n'.join(['Layout export: ' + match[1], 'Stream CEL: ' + top, *[f'{key}: {value}' for key, value in states.items()],
                        'Calibre GDSII deck execution: NOT RUN', ''])
    (run / 'RESULT.txt').write_text(result, encoding='utf-8')
    print(result, end='')
    if any(value not in ('PASS', 'MATCH') for value in states.values()):
        return 2
    if args.check == 'both' and args.release is None:
        approved = root / 'final' / 'independent'
        approved.parent.mkdir(exist_ok=True)
        staged = approved.parent / ('.independent_' + run.name)
        previous = root / 'runs' / ('previous_independent_' + run.name)
        shutil.copytree(run, staged)
        if approved.exists():
            approved.rename(previous)
        try:
            staged.rename(approved)
        except OSError:
            if previous.exists():
                previous.rename(approved)
            raise
    return 0


if __name__ == '__main__':
    sys.exit(main())
