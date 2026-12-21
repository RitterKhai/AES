#!/usr/bin/env python3.13
"""Build/run both simulator flows with timeouts, checked status, and saved evidence."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import time

ROOT = Path(__file__).resolve().parent.parent
VERIF = ROOT / 'verif'
BUILD = VERIF / 'build' / 'dual'
RTL = [ROOT / 'aes_top.sv'] + sorted(p for d in ('encrypt', 'decrypt')
          for p in (ROOT / d).glob('key*/*.sv') if not p.name.endswith('_tb.sv'))
TAGS = [d + str(k) for d in ('enc', 'dec') for k in (128, 192, 256)]
WAIVERS = ['DECLFILENAME', 'EOFNEWLINE', 'UNUSEDSIGNAL', 'TIMESCALEMOD']


def run(command, log, timeout):
    command = list(map(str, command))
    print(f'Running {log.relative_to(ROOT)}', flush=True)
    start = time.monotonic()
    with log.open('w') as f:
        f.write('$ ' + shlex.join(command) + '\n')
        f.flush()
        try:
            proc = subprocess.run(command, cwd=log.parent, stdout=f, stderr=subprocess.STDOUT,
                                  timeout=timeout)
        except subprocess.TimeoutExpired:
            raise RuntimeError(f'Timeout: {log}') from None
    elapsed = time.monotonic() - start
    text = log.read_text(errors='replace')
    if proc.returncode != 0 or re.search(r'^(Fatal:|Error-\[|%Error)', text, re.M):
        print('\n'.join(text.splitlines()[-25:]), flush=True)
        raise RuntimeError(f'Command failed (exit {proc.returncode}): {log}')
    return text, round(elapsed, 3)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--sim', choices=('both', 'vcs', 'verilator'), default='both')
    p.add_argument('--suite', choices=('all', 'protocol', 'whitebox', 'primitives', 'invalid'), default='all')
    p.add_argument('--skip-build', action='store_true')
    p.add_argument('--limit', type=int, default=0, help='0 = all external vectors')
    p.add_argument('--nrand', type=int, default=10000, help='whitebox random vectors per variant')
    p.add_argument('--seeds', default='6a09e667f3bcc909,bb67ae8584caa73b,3c6ef372fe94f82b')
    p.add_argument('--exhaustive', action='store_true', help='all valid-pattern/control crosses on first seed')
    p.add_argument('--vectors', type=Path, default=VERIF / 'build' / 'vectors')
    p.add_argument('--timeout', type=int, default=1800, help='timeout per build or run (seconds)')
    args = p.parse_args()
    if args.limit < 0 or args.nrand < 0:
        p.error('counts must not be negative')
    seeds = args.seeds.split(',')
    if any(not re.fullmatch(r'[0-9a-fA-F]{1,16}', s) or int(s, 16) == 0 for s in seeds):
        p.error('seeds must be nonzero 64-bit hex integers')
    BUILD.mkdir(parents=True, exist_ok=True)
    simulators = ('vcs', 'verilator') if args.sim == 'both' else (args.sim,)
    suites = ('protocol', 'whitebox', 'primitives', 'invalid') if args.suite == 'all' else (args.suite,)
    results = {'settings': vars(args) | {'vectors': str(args.vectors)},
               'source_sha256': {str(f.relative_to(ROOT)): hashlib.sha256(f.read_bytes()).hexdigest()
                                 for f in RTL}, 'runs': []}
    if 'protocol' in suites:
        manifest = json.loads((args.vectors / 'manifest.json').read_text())
        for tag in TAGS:
            data = (args.vectors / f'{tag}.txt').read_bytes()
            if hashlib.sha256(data).hexdigest() != manifest['variants'][tag]['sha256']:
                raise RuntimeError(f'Vector checksum mismatch: {tag}')
        results['vectors'] = manifest
    results_path = BUILD / f'results_{args.sim}_{args.suite}.json'
    # Emit both the requested aggregate and stable per-simulator/suite files.
    # Clear old passes before running, so a failed rerun cannot look successful.
    def save_results():
        results_path.write_text(json.dumps(results, indent=2) + '\n')
        for selected_sim in simulators:
            for selected_suite in suites:
                records = [r for r in results['runs'] if r['simulator'] == selected_sim and
                           r['suite'] == selected_suite]
                expected = {'protocol': len(seeds), 'whitebox': 6,
                            'primitives': 1, 'invalid': 6}[selected_suite]
                part = results | {'runs': records, 'pass': len(records) == expected}
                (BUILD / f'results_{selected_sim}_{selected_suite}.json').write_text(
                    json.dumps(part, indent=2) + '\n')
    save_results()
    for sim in simulators:
        executable = os.environ.get('VERILATOR', str(Path.home() / '.local/bin/verilator')) if sim == 'verilator' else 'vcs'
        if shutil.which(executable) is None:
            raise RuntimeError(f'{executable} not found; for VCS: module load synopsys/vcs/X-2025.06')
        for suite in suites:
            configs = TAGS if suite == 'whitebox' else [suite]
            if suite == 'invalid':
                run_invalid(sim, executable, args.timeout, results)
                save_results()
                continue
            for tag in configs:
                out = BUILD / f'{sim}_{tag}'
                out.mkdir(exist_ok=True)
                if suite == 'whitebox':
                    direction = 'encrypt' if tag.startswith('enc') else 'decrypt'
                    top = f'aes_{direction}_{tag[3:]}_tb'
                    tb = ROOT / direction / ('key' + tag[3:]) / (top + '.sv')
                    sources = [VERIF / 'aes_ref_pkg.sv', *RTL, tb]
                else:
                    top = 'tb_' + suite
                    sources = [VERIF / 'aes_ref_pkg.sv', *RTL, VERIF / (top + '.sv')]
                binary = out / 'sim.exe'
                hashed_sources = sources + ([VERIF / 'tb_common.svh'] if suite == 'whitebox' else [])
                source_hashes = {str(f.relative_to(ROOT)): hashlib.sha256(f.read_bytes()).hexdigest()
                                 for f in hashed_sources}
                build_manifest = out / 'sources.json'
                if args.skip_build and (not build_manifest.exists() or
                                       json.loads(build_manifest.read_text()) != source_hashes):
                    raise RuntimeError(f'Stale or unrecorded build: {out}; rebuild without --skip-build')
                if not args.skip_build:
                    binary.unlink(missing_ok=True)
                    if sim == 'vcs':
                        # VCS otherwise trusts this stamp even when its output
                        # executable was removed, and exits zero without linking.
                        (out / 'sim.exe.daidir/.vcs.timestamp').unlink(missing_ok=True)
                        command = [executable, '-full64', '-sverilog', '-timescale=1ns/1ps',
                                   '+incdir+' + str(VERIF), '-top', top, *sources,
                                   '-Mdir=' + str(out / 'csrc'), '-o', binary]
                    else:
                        waived = WAIVERS + (['SYNCASYNCNET', 'MULTIDRIVEN'] if suite == 'whitebox' else [])
                        command = [executable, '--binary', '--timing', '-j', '4', '--top-module', top,
                                   '--Mdir', out, '-o', 'sim.exe', '-MAKEFLAGS',
                                   'OPT_FAST=-O2 OPT_SLOW=-O0', '-Wall',
                                   *['-Wno-' + w for w in waived], '+incdir+' + str(VERIF), *sources]
                    _, elapsed = run(command, out / 'build.log', args.timeout)
                    print(f'Built {sim}/{tag} in {elapsed}s', flush=True)
                if not binary.is_file():
                    raise RuntimeError(f'Missing executable {binary}')
                if not args.skip_build:
                    build_manifest.write_text(json.dumps(source_hashes, indent=2) + '\n')
                for index, seed in enumerate(seeds if suite == 'protocol' else ['default']):
                    extra = []
                    if suite == 'protocol':
                        extra = [f'+VECTORS={args.vectors.resolve()}', f'+LIMIT={args.limit}', f'+SEED={seed}']
                        if sim == 'vcs':
                            extra.append('+POISON')
                        if args.exhaustive and index == 0:
                            extra.append('+EXHAUSTIVE')
                    elif suite == 'whitebox':
                        extra = [f'+NRAND={args.nrand}']
                    text, elapsed = run([binary, *extra], out / f'run_{seed}.log', args.timeout)
                    if suite == 'protocol':
                        markers = re.findall(r'^PROTOCOL_PASS .+$', text, re.M)
                        if len(markers) != 6 or 'MATRIX_PASS' not in text:
                            raise RuntimeError('Missing protocol completion markers')
                        for vector_tag in TAGS:
                            total = manifest['variants'][vector_tag]['total']
                            expected = min(args.limit, total) if args.limit else total
                            if f'VECTORS_PASS {vector_tag} vectors={expected}\n' not in text:
                                raise RuntimeError(f'Incomplete external-vector coverage: {vector_tag}')
                        if args.exhaustive and index == 0 and text.count('CONTROL_PASS') != 6:
                            raise RuntimeError('Missing exhaustive control coverage')
                    elif suite == 'whitebox':
                        markers = re.findall(r'^--- .+: \d+ checks, 0 mismatches ---$', text, re.M)
                        if len(markers) != 1 or 'FAIL' in text:
                            raise RuntimeError('Missing whitebox pass marker')
                    else:
                        markers = re.findall(r'^PRIMITIVES_PASS .+$', text, re.M)
                        if len(markers) != 1:
                            raise RuntimeError('Missing primitives pass marker')
                    for line in markers:
                        print(line, flush=True)
                    results['runs'].append({'simulator': sim, 'suite': suite, 'tag': tag,
                                            'seed': seed, 'seconds': elapsed, 'markers': markers,
                                            'test_source_sha256': source_hashes})
                    save_results()
    results['pass'] = True
    save_results()
    print('DUAL_REGRESSION_PASS', flush=True)


def run_invalid(sim, executable, timeout, results):
    for mode, bits in [('INVALID', 128), ('encrypt', 128), ('', 256),
                       ('ENCRYPT', 64), ('DECRYPT', 129), ('DECRYPT', 512)]:
        out = BUILD / f'{sim}_invalid_{mode or "empty"}_{bits}'
        out.mkdir(exist_ok=True)
        tb = out / 'tb_invalid.sv'
        tb.write_text(f'''module tb_invalid;
  aes_top #(.MODE("{mode}"), .KEY_BITS({bits})) dut();
  initial begin #10; $fatal(1, "BAD_CONFIGURATION_WAS_ACCEPTED"); end
endmodule
''')
        if sim == 'vcs':
            cmd = [executable, '-full64', '-sverilog', '-timescale=1ns/1ps',
                   '-top', 'tb_invalid', *RTL, tb, '-Mdir=' + str(out/'csrc'), '-o', out/'sim.exe']
        else:
            cmd = [executable, '--lint-only', '--timing', '-Wno-fatal', '-Werror-USERERROR',
                   '--top-module', 'tb_invalid', *RTL, tb]
        with (out / 'build.log').open('w') as f:
            proc = subprocess.run(list(map(str, cmd)), cwd=out, stdout=f, stderr=subprocess.STDOUT, timeout=timeout)
        log = (out / 'build.log').read_text(errors='replace')
        if proc.returncode == 0 or 'aes_top: unsupported configuration' not in log:
            raise RuntimeError(f'Invalid configuration not rejected at elaboration: {sim}/{mode}/{bits}')
        results['runs'].append({'simulator': sim, 'suite': 'invalid', 'mode': mode, 'key_bits': bits, 'pass': True})
        print(f'INVALID_CONFIG_PASS {sim} MODE={mode!r} KEY_BITS={bits}', flush=True)


if __name__ == '__main__':
    main()
