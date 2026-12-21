import argparse
import re
from pathlib import Path


def verified_metrics(run):
    if (run / 'EXIT').read_text().strip() != '0' or not (run / 'formality.pass').is_file():
        raise ValueError(f'Formality did not pass: {run}')
    black_boxes = (run / 'reports/report.black_boxes.rpt').read_text()
    if "No 'black boxes' matched" not in black_boxes:
        raise ValueError(f'Formality black boxes require review: {run}')
    log = (run / 'formality.log').read_text(encoding='utf-8', errors='replace')
    if not re.search(r'^Verification SUCCEEDED\s*$', log, re.M):
        raise ValueError(f'Missing successful verification report: {run}')
    summary = log.split('Verification SUCCEEDED', 1)[1]

    def report_line(pattern, text):
        rows = re.findall(pattern, text, re.M)
        if not rows:
            raise ValueError(f'Missing Formality report row {pattern!r} in {run}')
        return ' '.join(rows[-1].split())

    passing = report_line(r'^\s*(\d+ Passing compare points)\s*$', summary)
    failing = report_line(r'^Failing \(not equivalent\)[ \t]+([^\n]+)$', summary)
    unmatched = report_line(r'^\s*(\d+\(\d+\) Unmatched reference\(implementation\) compare points)\s*$', log)
    unread = report_line(r'^\s*(\d+\(\d+\) Unmatched reference\(implementation\) unread points)\s*$', log)
    if unmatched.split()[0] != '0(0)' or any(value != '0' for value in failing.split()):
        raise ValueError(f'Unexpected failing or unmatched points: {run}')
    manifest = (run / 'reports/inputs.sha256').read_text().splitlines()
    # Implementation netlist and SVF include run metadata. Verify their function
    # above and compare the pinned library and RTL byte hashes directly.
    library_and_rtl = [line.split(maxsplit=1)[0] for line in [manifest[1], *manifest[3:]]]
    audit = run / 'ANTENNA_INPUT_LOADS.tsv'
    projection = audit.read_bytes() if audit.is_file() else b''
    return (passing, failing, unmatched, unread), library_and_rtl, projection


def main():
    parser = argparse.ArgumentParser(description='Compare two completed AES Formality runs')
    parser.add_argument('backup', type=Path)
    parser.add_argument('replay', type=Path)
    args = parser.parse_args()
    before, after = verified_metrics(args.backup), verified_metrics(args.replay)
    for expected, actual, label in zip(before, after, ('verification summary', 'library and RTL SHA-256', 'antenna projection')):
        if expected != actual:
            raise SystemExit(f'Formality comparison differs in {label}')
        print(f'MATCH: Formality {label}')
    print(before[0][0])
    print(before[0][2])
    print(f'Projected antenna loads: {len(before[2].splitlines())}')


if __name__ == '__main__':
    main()
