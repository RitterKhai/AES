import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def main():
    gds, schematic, manifest = (Path(name).resolve(strict=True) for name in sys.argv[1:])
    metadata = json.loads(manifest.read_text())
    root = Path(__file__).resolve().parent
    deck = root / 'gds_standard_cell.lvs'
    tool = next((root / 'tools' / 'klayout-0.30.13-win64').rglob('klayout_app.exe'))
    run = Path(tempfile.mkdtemp(prefix='gds_lvs_', dir=root / 'runs'))
    print('KLAYOUT_LVS_RUN=' + str(run), flush=True)
    for path in (Path(__file__), deck, manifest):
        shutil.copy2(path, run)
    report, status = run / 'standard_cell.lvsdb', run / 'MATCH.txt'
    options = {
        'input': gds, 'topcell': metadata['top'], 'assembly': manifest,
        'schematic': schematic, 'report': report, 'status': status,
    }
    command = [str(tool), '-b', '-r', str(deck)]
    for key, value in options.items():
        command.extend(('-rd', f'{key}={value}'))
    (run / 'INPUTS.json').write_text(json.dumps({k: str(v) for k, v in options.items()}, indent=2) + '\n')
    home = root / 'tools' / 'klayout-runhome'
    home.mkdir(exist_ok=True)
    with (run / 'klayout.log').open('w') as log, (run / 'klayout.err').open('w') as err:
        proc = subprocess.run(command, cwd=run, stdout=log, stderr=err,
                              env={**os.environ, 'KLAYOUT_HOME': str(home)},
                              creationflags=subprocess.CREATE_NO_WINDOW)
    if proc.returncode or not report.is_file() or not status.is_file():
        raise RuntimeError(f'KLayout LVS execution incomplete (exit {proc.returncode}). See {run}.')
    print('Standard-cell LVS: ' + status.read_text().strip())
    return 0 if status.read_text().strip() == 'MATCH' else 2


if __name__ == '__main__':
    sys.exit(main())
