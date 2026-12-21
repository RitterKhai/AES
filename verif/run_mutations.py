#!/usr/bin/env python3
"""Verilator mutation check. Production RTL is only read; copies live under verif/build."""

import os
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VERIF = ROOT / "verif"
BUILD = VERIF / "build"
WORK = BUILD / "mutations"
SOURCE = ROOT / "encrypt/key128/aes_encrypt_128.sv"
VERILATOR = os.environ.get("VERILATOR", "verilator")
LINT = [
    "-Wall",
    "--Wno-DECLFILENAME",
    "--Wno-EOFNEWLINE",
    "--Wno-UNUSEDSIGNAL",
    "--Wno-SYNCASYNCNET",
    "--Wno-MULTIDRIVEN",
    "--Wno-TIMESCALEMOD",
]
MUTANTS = {
    "ignore_stall": (
        "~(valid_pipe[NR] & ~out_ready)",
        "1'b1",
        "input readiness",
    ),
    "early_valid": (
        "assign out_valid     = valid_pipe[NR];",
        "assign out_valid     = valid_pipe[NR-1];",
        "output validity / latency",
    ),
    "corrupt_echo": (
        "assign out_echo_data = datain_pipe[NR];",
        "assign out_echo_data = datain_pipe[NR] ^ 128'b1;",
        "echo data alignment",
    ),
    "wrong_round_key": (
        ".round_key(rk_pipe[9][10])",
        ".round_key(rk_pipe[9][9])",
        "AES result",
    ),
}


def rtl_files(replacement: Path | None = None) -> list[Path]:
    files = [ROOT / "aes_top.sv"]
    files += sorted(
        p
        for d in ("encrypt", "decrypt")
        for p in (ROOT / d).glob("key*/*.sv")
        if not p.name.endswith("_tb.sv")
    )
    if replacement is not None:
        files = [replacement if p == SOURCE else p for p in files]
    return files


def build(out: Path, sources: list[Path]) -> Path:
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    binary = out / "sim.exe"
    cmd = [
        VERILATOR, "--binary", "-j", "4", "--Mdir", str(out), "-o", "sim.exe",
        "--top-module", "tb_protocol", "-CFLAGS", "-O2", f"+incdir+{VERIF}",
        *LINT, *map(str, sources), str(VERIF / "tb_protocol.sv"),
    ]
    log = out / "build.log"
    with log.open("w") as handle:
        proc = subprocess.run(cmd, stdout=handle, stderr=subprocess.STDOUT)
    if proc.returncode != 0 or not binary.is_file():
        tail = "\n".join(log.read_text(errors="replace").splitlines()[-30:])
        raise SystemExit(f"mutation build failed: {out}\n{tail}")
    return binary


def run_sim(binary: Path, vectors: Path, log_path: Path, limit: int) -> tuple[int, str]:
    with log_path.open("w") as log:
        proc = subprocess.run(
            [str(binary), f"+VECTORS={vectors}", f"+LIMIT={limit}"],
            stdout=log,
            stderr=subprocess.STDOUT,
            cwd=log_path.parent,
        )
    return proc.returncode, log_path.read_text(errors="replace")


def expect_detected(name: str, text: str, code: int, diagnostic: str) -> None:
    fatal = code != 0 or "Fatal" in text or "%Fatal" in text
    if not fatal or diagnostic not in text or "MATRIX_PASS" in text:
        raise SystemExit(f"mutation escaped detection: {name}")
    print(f"MUTATION_DETECTED verilator {name}: {diagnostic}", flush=True)


def main() -> None:
    vectors = BUILD / "vectors"
    if not (vectors / "enc128.txt").is_file():
        raise SystemExit(f"missing protocol vectors in {vectors}; run gen_protocol_vectors.py")
    original = SOURCE.read_text()
    WORK.mkdir(parents=True, exist_ok=True)
    lines = []
    for name, (before, after, diagnostic) in MUTANTS.items():
        if original.count(before) != 1:
            raise SystemExit(f"mutant anchor not unique: {name}")
        out = WORK / name
        copy = out / SOURCE.name
        out.mkdir(parents=True, exist_ok=True)
        copy.write_text(original.replace(before, after, 1))
        binary = build(out / "obj", rtl_files(copy))
        code, text = run_sim(binary, vectors, out / "run.log", 64)
        expect_detected(name, text, code, diagnostic)
        lines.append(f"MUTATION_DETECTED verilator {name}: {diagnostic}")

    bad = WORK / "bad_oracle"
    bad.mkdir(parents=True, exist_ok=True)
    for src in vectors.glob("*.txt"):
        dest = bad / src.name
        rows = src.read_text().splitlines()
        if src.stem == "enc128":
            fields = rows[0].split()
            fields[2] = f"{int(fields[2], 16) ^ 1:032x}"
            rows[0] = " ".join(fields)
        dest.write_text("\n".join(rows[:512]) + "\n")
    good = BUILD / "protocol" / "sim.exe"
    if not good.is_file():
        raise SystemExit("protocol binary missing; the protocol suite must run first")
    code, text = run_sim(good, bad, WORK / "bad_oracle.log", 64)
    expect_detected("bad_oracle", text, code, "AES result")
    lines.append("MUTATION_DETECTED verilator bad_oracle: AES result")
    lines.append("MUTATIONS_PASS")
    summary = WORK / "summary.log"
    summary.write_text("\n".join(lines) + "\n")
    print("MUTATIONS_PASS", flush=True)


if __name__ == "__main__":
    main()
