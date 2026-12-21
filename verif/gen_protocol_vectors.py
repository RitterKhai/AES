#!/usr/bin/env python3
"""Write OpenSSL AES-ECB vectors for tb_protocol. No local AES model is used."""

import random
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent
OUT = ROOT / "build" / "vectors"
OPENSSL = "openssl"
COUNT = 512

# Published ECB blocks. OpenSSL must reproduce the ciphertext before the file is written.
KNOWN = {
    128: (
        "2b7e151628aed2a6abf7158809cf4f3c",
        (
            ("6bc1bee22e409f96e93d7e117393172a", "3ad77bb40d7a3660a89ecaf32466ef97"),
            ("3243f6a8885a308d313198a2e0370734", "3925841d02dc09fbdc118597196a0b32"),
        ),
    ),
    192: (
        "8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b",
        (
            ("6bc1bee22e409f96e93d7e117393172a", "bd334f1d6e45f25ff712a214571fa5cc"),
        ),
    ),
    256: (
        "603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4",
        (
            ("6bc1bee22e409f96e93d7e117393172a", "f3eed1bdb5d2a03c064b5a7e3db181f8"),
        ),
    ),
}


def openssl_encrypt(bits: int, key: str, block: bytes) -> bytes:
    proc = subprocess.run(
        [OPENSSL, "enc", f"-aes-{bits}-ecb", "-K", key, "-nopad"],
        input=block,
        capture_output=True,
        check=False,
    )
    if proc.returncode != 0 or len(proc.stdout) != 16:
        raise SystemExit(f"openssl AES-{bits} failed: {proc.stderr.decode(errors='replace')[:300]}")
    return proc.stdout


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    rng = random.Random(0x6A09E667F3BCC909)
    for bits, (key, pairs) in KNOWN.items():
        enc_rows = []
        dec_rows = []
        for pt, ct in pairs:
            got = openssl_encrypt(bits, key, bytes.fromhex(pt)).hex()
            if got != ct:
                raise SystemExit(f"OpenSSL disagrees with the published AES-{bits} ciphertext")
            enc_rows.append((key, pt, ct))
            dec_rows.append((key, ct, pt))
        while len(enc_rows) < COUNT:
            block = rng.randbytes(16)
            fresh = rng.randbytes(bits // 8)
            ct = openssl_encrypt(bits, fresh.hex(), block).hex()
            enc_rows.append((fresh.hex(), block.hex(), ct))
            dec_rows.append((fresh.hex(), ct, block.hex()))
        width = bits // 4
        for tag, rows in ((f"enc{bits}", enc_rows), (f"dec{bits}", dec_rows)):
            text = "".join(f"{k:0>{width}} {d:0>32} {a:0>32}\n" for k, d, a in rows[:COUNT])
            (OUT / f"{tag}.txt").write_text(text)
            print(f"wrote {tag}.txt ({COUNT} openssl vectors)")


if __name__ == "__main__":
    main()
