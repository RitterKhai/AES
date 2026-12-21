#!/usr/bin/env python3.13
"""Summarize completed runs, rejecting missing results or source mismatches."""
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
from run_dual import ROOT, VERIF, BUILD, RTL, TAGS


def main():
    suites = ('protocol', 'whitebox', 'primitives', 'invalid')
    results = {}
    rtl_hashes = {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest() for p in RTL}
    for sim in ('vcs', 'verilator'):
        for suite in suites:
            file = BUILD / f'results_{sim}_{suite}.json'
            result = json.loads(file.read_text())
            assert result.get('pass') is True, f'Incomplete/failed suite: {file}'
            assert result['source_sha256'] == rtl_hashes, f'RTL changed since {file}'
            results[sim, suite] = result
    matrix = {}
    for sim in ('vcs', 'verilator'):
        protocol = results[sim, 'protocol']
        assert protocol['settings']['limit'] == 0, 'Report requires all vectors'
        assert protocol['settings']['exhaustive'], 'Report requires exhaustive control sweep'
        for record in protocol['runs']:
            assert len(record['markers']) == 6
            for source, want in record['test_source_sha256'].items():
                assert hashlib.sha256((ROOT / source).read_bytes()).hexdigest() == want, source
            for marker in record['markers']:
                tag = marker.split()[1]
                values = dict(re.findall(r'(\w+)=([^ ]+)', marker))
                matrix[sim, record['seed'], tag] = values
                assert int(values['accepted']) == int(values['completed']) + int(values['discarded'])
                hit, bins = map(int, values['reset_bins'].split('/'))
                assert hit == bins
        first_seed = protocol['runs'][0]['seed']
        log = (BUILD / f'{sim}_protocol' / f'run_{first_seed}.log').read_text()
        for tag in TAGS:
            bins = (1 << (int(tag[3:]) // 32 + 7)) * 4
            assert f'CONTROL_PASS {tag} bins={bins}/{bins}\n' in log
    # Both tools must have executed exactly the same stimulus and checks.
    seeds = [r['seed'] for r in results['vcs', 'protocol']['runs']]
    assert seeds == [r['seed'] for r in results['verilator', 'protocol']['runs']]
    for seed in seeds:
        for tag in TAGS:
            assert matrix['vcs', seed, tag] == matrix['verilator', seed, tag], (seed, tag)
    whitebox = {}
    for sim in ('vcs', 'verilator'):
        assert len(results[sim, 'whitebox']['runs']) == 6
        for record in results[sim, 'whitebox']['runs']:
            whitebox[sim, record['tag']] = int(re.search(r'(\d+) checks, 0 mismatches', record['markers'][0])[1])
        assert len(results[sim, 'invalid']['runs']) == 6
    assert all(whitebox['vcs', tag] == whitebox['verilator', tag] for tag in TAGS)
    mutations = json.loads((BUILD / 'mutations/results.json').read_text())
    assert mutations['pass'] and len(mutations['tests']) == 6
    manifest = json.loads((VERIF / 'build/vectors/manifest.json').read_text())
    for tag, info in manifest['variants'].items():
        assert hashlib.sha256((VERIF / f'build/vectors/{tag}.txt').read_bytes()).hexdigest() == info['sha256']
    payloads = sum(info['total'] for info in manifest['variants'].values())
    total = payloads * len(seeds) * 2
    lines = [
        '# AES verification report', '',
        '**PASS: all six `aes_top` configurations in VCS and Verilator.**', '',
        'No AES RTL defect was found. `aes_top.sv` and every encrypt/decrypt RTL file remain unchanged.', '',
        '| Mode | Key bits | External vectors per seed | VCS | Verilator | Control bins per simulator | Whitebox checks per simulator |',
        '|---|---:|---:|---|---|---:|---:|',
    ]
    for tag in TAGS:
        bits = int(tag[3:])
        count = manifest['variants'][tag]['total']
        bins = (1 << (bits // 32 + 7)) * 4
        lines.append(f'| {"Encrypt" if tag.startswith("enc") else "Decrypt"} | {bits} | {count:,} | PASS | PASS | {bins:,}/{bins:,} | {whitebox["vcs", tag]:,} |')
    lines += [
        '', f'The {payloads:,} external-vector records were replayed with {len(seeds)} traffic seeds on each simulator: '
        f'**{total:,} checked external-vector completions**, with zero mismatches. '
        'Both simulators produced identical per-seed cycle counts, check counts, accepted/completed/discarded counts, '
        'reset coverage and throughput/stall statistics.', '',
        '## Coverage and reference evidence', '',
        '- 2,078 published NIST ECB known-answer records: 284/350/405 for each direction at 128/192/256 bits. '
        'All records from the GFSbox, KeySbox, VarKey and VarTxt ECB files were consumed. '
        '[NIST archive](https://csrc.nist.gov/CSRC/media/Projects/Cryptographic-Algorithm-Validation-Program/documents/aes/KAT_AES.zip).',
        '- OpenSSL independently checked every NIST answer, then generated 100,000 random key/block vectors per configuration, '
        'plus corner patterns, walking ones/zeros, byte sweeps and 1,000 changing-key chained blocks. '
        'The ctypes interface was cross-checked against the OpenSSL command-line tool in all six modes.',
        '- **344,064/344,064 control bins per simulator**: every pipeline valid-bit pattern crossed with both input-valid '
        'and output-ready values. Patterns were reached through legal inputs; no forcing of DUT registers was used.',
        '- Reset asserted between active clock edges and held across edges; abort/recovery at every occupancy, '
        'with distinct keys/data in flight. All 84 reset-occupancy bins per simulator were hit. '
        'The driver checks that an unaccepted transaction remains stable.',
        '- Output and echo stability through 64-cycle stalls; sustained one-block-per-cycle traffic; '
        'per-edge validity/latency and loss/duplication accounting. VCS also injected X/Z into invalid payloads.',
        f'- {sum(whitebox["vcs", tag] for tag in TAGS):,} whitebox comparisons per simulator, including '
        '10,000 random transactions per configuration, checking occupied round states, complete round-key bundles and input/key echoes.',
        '- 413,880 primitive comparisons per simulator: all forward/inverse S-box entries, all Rcon selectors, '
        'all 65,536 input pairs of each of the three GF multipliers, all 2,048 polynomial-shift inputs, '
        'and 5,352 position-sensitive/full-state transform cases per variant.',
        '- Six unsupported configurations rejected at elaboration by each simulator. Four faulty RTL copies '
        '(stall ignored, early valid, corrupt echo and wrong final round key) were detected in VCS. '
        'A corrupted external oracle was detected by both simulators.',
        '', '## Changes and reproducibility', '',
        '- Verification-only fixes in `tb_common.svh`: move backpressure declarations before use and replace '
        'nonblocking updates of dynamic diagnostic strings with explicitly cast packed text. Both simulators passed after these fixes.',
        '- Added external vector generation, an independent control/data scoreboard, exhaustive primitive/control tests, '
        'negative tests, source/vector fingerprints, timeouts, completion-marker checks and this report generator.',
        '- The tested VCS invocation returned zero after the intentionally injected `$fatal` failures. '
        'The runner rejects fatal diagnostics and requires positive completion markers as well as checking exit status.',
        '', '```sh',
        'python3.13 verif/generate_vectors.py --random 100000',
        'bash verif/run_dual.sh --exhaustive',
        'module load synopsys/vcs/X-2025.06',
        'python3.13 verif/check_mutations.py',
        'python3.13 verif/report_results.py',
        '```', '',
        'Tools: VCS X-2025.06_Full64; ' + subprocess.check_output([str(Path.home()/'.local/bin/verilator'), '--version'], text=True).strip()
        + '; Python ' + sys.version.split()[0] + '; ' + manifest['oracle'] + '.', '',
        'Traffic seeds (hex): `' + '`, `'.join(seeds) + '`.', '',
        'Vector manifest: [build/vectors/manifest.json](build/vectors/manifest.json). '
        'Per-suite results and full build/run logs: [build/dual/](build/dual/). '
        'Mutation evidence: [build/dual/mutations/results.json](build/dual/mutations/results.json).', '',
        '`aes_top.sv` SHA-256: `' + rtl_hashes['aes_top.sv'] + '`.', '',
        'NIST archive SHA-256: `' + manifest['nist_zip_sha256'] + '`.', '',
        '## Meaning of 100%', '',
        'The defined functional/control coverage is complete for all six configurations, and every executed check passed. '
        'These simulation results do **not** constitute a universal proof over every possible block/key value '
        'and unbounded input history. No formal equivalence proof was run.', '',
    ]
    report = VERIF / 'VERIFICATION_REPORT.md'
    report.write_text('\n'.join(lines))
    print(f'REPORT_PASS: {report}; {total:,} external-vector completions; all simulator statistics agree')


if __name__ == '__main__':
    main()
