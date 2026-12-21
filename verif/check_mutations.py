#!/usr/bin/env python3.13
"""Verify that AES/checker faults are detected; never modify production RTL."""
import argparse
import json
from pathlib import Path
import subprocess
from run_dual import ROOT, VERIF, BUILD, RTL, run


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--oracle-only', action='store_true')
    args = parser.parse_args()
    work = BUILD / 'mutations'
    work.mkdir(parents=True, exist_ok=True)
    evidence = []
    report = work / 'results.json'
    report.write_text(json.dumps({'pass': False, 'tests': []}, indent=2) + '\n')
    if not args.oracle_only:
        source = ROOT / 'encrypt/key128/aes_encrypt_128.sv'
        original = source.read_text()
        mutants = {
            'ignore_stall': ('~(valid_pipe[NR] & ~out_ready)', "1'b1", 'input readiness'),
            'early_valid': ('assign out_valid     = valid_pipe[NR];',
                            'assign out_valid     = valid_pipe[NR-1];', 'output validity / latency'),
            'corrupt_echo': ('assign out_echo_data = datain_pipe[NR];',
                             "assign out_echo_data = datain_pipe[NR] ^ 128'b1;", 'echo data alignment'),
            'wrong_round_key': ('.round_key(rk_pipe[9][10])',
                                '.round_key(rk_pipe[9][9])', 'AES result'),
        }
        for name, (before, after, diagnostic) in mutants.items():
            out = work / name
            out.mkdir(exist_ok=True)
            assert original.count(before) == 1
            modified = out / source.name
            modified.write_text(original.replace(before, after))
            sources = [modified if path == source else path for path in RTL]
            binary = out / 'sim.exe'
            command = ['vcs', '-full64', '-sverilog', '-timescale=1ns/1ps', '-top', 'tb_protocol',
                       *sources, VERIF / 'tb_protocol.sv', '-Mdir=' + str(out / 'csrc'), '-o', binary]
            run(command, out / 'build.log', 180)
            log_path = out / 'run.log'
            with log_path.open('w') as log:
                proc = subprocess.run([str(binary), f'+VECTORS={VERIF / "build/vectors"}', '+LIMIT=512'],
                                      stdout=log, stderr=subprocess.STDOUT, timeout=120, cwd=out)
            text = log_path.read_text(errors='replace')
            # This VCS runtime can exit zero after $fatal; verify the actual
            # fatal diagnostic and absence of the positive completion marker.
            if 'Fatal:' not in text or diagnostic not in text or 'MATRIX_PASS' in text:
                raise RuntimeError(f'Mutation escaped detection: {name}: {log_path}')
            evidence.append({'mutation': name, 'simulator': 'vcs', 'detected': True,
                             'diagnostic': diagnostic, 'returncode': proc.returncode})
            print(f'MUTATION_DETECTED vcs {name}: {diagnostic}', flush=True)
    # Corrupt one expected answer and use the unchanged real RTL/binary in both
    # simulators. This ensures the external oracle comparison is live.
    vector_dir = work / 'bad_oracle'
    vector_dir.mkdir(exist_ok=True)
    for source in (VERIF / 'build/vectors').glob('*.txt'):
        target = vector_dir / source.name
        if source.stem == 'enc128':
            fields = source.read_text().splitlines()[0].split()
            fields[2] = f'{int(fields[2], 16) ^ 1:032x}'
            # Enough rows to get beyond pipeline latency before the error.
            target.write_text(' '.join(fields) + '\n' +
                              '\n'.join(source.read_text().splitlines()[1:512]) + '\n')
        elif not target.exists():
            target.symlink_to(source.resolve())
    for sim in ('vcs', 'verilator'):
        binary = BUILD / f'{sim}_protocol/sim.exe'
        log_path = work / f'{sim}_bad_oracle.log'
        with log_path.open('w') as log:
            proc = subprocess.run([str(binary), f'+VECTORS={vector_dir}', '+LIMIT=512'],
                                  stdout=log, stderr=subprocess.STDOUT, timeout=120, cwd=work)
        text = log_path.read_text(errors='replace')
        fatal_seen = 'Fatal:' in text if sim == 'vcs' else proc.returncode != 0
        if not fatal_seen or 'AES result' not in text or 'MATRIX_PASS' in text:
            raise RuntimeError(f'Corrupted oracle escaped detection: {sim}')
        evidence.append({'mutation': 'bad_oracle', 'simulator': sim, 'detected': True,
                         'returncode': proc.returncode})
        print(f'MUTATION_DETECTED {sim} corrupted oracle', flush=True)
    report.write_text(json.dumps({'pass': True, 'tests': evidence}, indent=2) + '\n')


if __name__ == '__main__':
    main()
