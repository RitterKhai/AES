#!/usr/bin/env python3.13
"""Reproducible external AES oracle. No RTL or local AES reference is imported."""
import argparse
import ctypes as C
import ctypes.util
import hashlib
import json
from pathlib import Path
import random
import re
import subprocess
import zipfile

HERE = Path(__file__).resolve().parent
NIST_URL = ('https://csrc.nist.gov/CSRC/media/Projects/'
            'Cryptographic-Algorithm-Validation-Program/documents/aes/KAT_AES.zip')


class OpenSSL:
    def __init__(self):
        self.lib = C.CDLL(ctypes.util.find_library('crypto'))
        signatures = {
            'EVP_CIPHER_CTX_new': (C.c_void_p, []),
            'EVP_CIPHER_CTX_free': (None, [C.c_void_p]),
            'EVP_CipherInit_ex': (C.c_int, [C.c_void_p, C.c_void_p, C.c_void_p,
                                           C.c_void_p, C.c_void_p, C.c_int]),
            'EVP_CIPHER_CTX_set_padding': (C.c_int, [C.c_void_p, C.c_int]),
            'EVP_CipherUpdate': (C.c_int, [C.c_void_p, C.c_void_p,
                                         C.POINTER(C.c_int), C.c_void_p, C.c_int]),
        }
        for bits in (128, 192, 256):
            signatures[f'EVP_aes_{bits}_ecb'] = (C.c_void_p, [])
        for name, (ret, args) in signatures.items():
            func = getattr(self.lib, name)
            func.restype, func.argtypes = ret, args
        self.ctx = self.lib.EVP_CIPHER_CTX_new()
        if not self.ctx:
            raise RuntimeError('OpenSSL context allocation failed')

    def block(self, key, data, decrypt=False):
        assert len(key) in (16, 24, 32) and len(data) == 16
        cipher = getattr(self.lib, f'EVP_aes_{len(key)*8}_ecb')()
        if self.lib.EVP_CipherInit_ex(self.ctx, cipher, None, key, None, int(not decrypt)) != 1:
            raise RuntimeError('OpenSSL initialization failed')
        if self.lib.EVP_CIPHER_CTX_set_padding(self.ctx, 0) != 1:
            raise RuntimeError('OpenSSL padding setting failed')
        buf, length = C.create_string_buffer(32), C.c_int()
        if self.lib.EVP_CipherUpdate(self.ctx, buf, C.byref(length), data, 16) != 1 or length.value != 16:
            raise RuntimeError('OpenSSL block operation failed')
        return buf.raw[:16]

    def close(self):
        self.lib.EVP_CIPHER_CTX_free(self.ctx)


def nist_records(archive, bits, decrypt):
    direction = 'DECRYPT' if decrypt else 'ENCRYPT'
    for name in sorted(archive.namelist()):
        if not re.fullmatch(r'ECB(GFSbox|KeySbox|VarKey|VarTxt)' + str(bits) + r'\.rsp', name):
            continue
        fields, section = {}, ''
        for line in archive.read(name).decode('ascii').splitlines():
            line = line.strip()
            if line.startswith('['):
                section = line.strip('[]')
            elif '=' in line:
                k, v = map(str.strip, line.split('=', 1))
                if k == 'COUNT':
                    fields = {}
                fields[k] = v
                if all(k in fields for k in ('KEY', 'PLAINTEXT', 'CIPHERTEXT')):
                    if section == direction:
                        yield (
                            bytes.fromhex(fields['KEY']),
                            bytes.fromhex(fields['CIPHERTEXT' if decrypt else 'PLAINTEXT']),
                            bytes.fromhex(fields['PLAINTEXT' if decrypt else 'CIPHERTEXT']))
                    fields = {}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--random', type=int, default=100000)
    p.add_argument('--seed', type=lambda s: int(s, 0), default=0xA35F19720260909)
    p.add_argument('--out', type=Path, default=HERE / 'build' / 'vectors')
    args = p.parse_args()
    if args.random < 1:
        p.error('--random must be positive')
    args.out.mkdir(parents=True, exist_ok=True)
    archive_path = HERE / 'vectors' / 'KAT_AES.zip'
    archive = zipfile.ZipFile(archive_path)
    aes = OpenSSL()
    manifest = {'oracle': subprocess.check_output(['openssl', 'version'], text=True).strip(),
                'seed': args.seed, 'random_per_variant': args.random,
                'nist_url': NIST_URL,
                'nist_zip_sha256': hashlib.sha256(archive_path.read_bytes()).hexdigest(),
                'variants': {}}
    # Independently check ctypes marshaling against the OpenSSL command-line API.
    for bits in (128, 192, 256):
        key, data = bytes(range(bits // 8)), bytes(range(16))
        for decrypt in (False, True):
            cmd = ['openssl', 'enc', f'-aes-{bits}-ecb', '-nopad', '-nosalt', '-K', key.hex()]
            if decrypt:
                cmd.append('-d')
            assert subprocess.check_output(cmd, input=data) == aes.block(key, data, decrypt)
    for bits in (128, 192, 256):
        for decrypt in (False, True):
            tag = ('dec' if decrypt else 'enc') + str(bits)
            rng = random.Random(args.seed ^ bits ^ (int(decrypt) << 32))
            path = args.out / (tag + '.txt')
            counts = dict(nist=0, fips=0, corner=0, walking=0, byte=0, random=0, chain=0)
            with path.open('w') as f:
                def emit(kind, key, data, expected=None):
                    out = aes.block(key, data, decrypt)
                    if expected is not None and out != expected:
                        raise AssertionError(f'{tag}: OpenSSL disagrees with published answer')
                    f.write(f'{key.hex():0>64} {data.hex()} {out.hex()}\n')
                    counts[kind] += 1
                    return out
                for key, data, expected in nist_records(archive, bits, decrypt):
                    emit('nist', key, data, expected)
                assert counts['nist'] > 250, f'NIST records missing: {tag}'
                # Original FIPS 197 Appendix C, unambiguous external literals.
                key = bytes(range(bits // 8))
                pt = bytes.fromhex('00112233445566778899aabbccddeeff')
                ct = bytes.fromhex({128: '69c4e0d86a7b0430d8cdb78070b4c55a',
                                    192: 'dda97ca4864cdfe06eaf70a0ec0d7191',
                                    256: '8ea2b7ca516745bfeafc49904b496089'}[bits])
                emit('fips', key, ct if decrypt else pt, pt if decrypt else ct)
                for kb in (0, 255, 0x55, 0xaa):
                    for db in (0, 255, 0x55, 0xaa):
                        emit('corner', bytes([kb]) * (bits // 8), bytes([db]) * 16)
                for complement in (False, True):
                    for i in range(bits):
                        k = (1 << i) ^ (((1 << bits) - 1) if complement else 0)
                        emit('walking', k.to_bytes(bits // 8, 'big'), bytes(16))
                    for i in range(128):
                        d = (1 << i) ^ (((1 << 128) - 1) if complement else 0)
                        emit('walking', bytes(bits // 8), d.to_bytes(16, 'big'))
                for b in range(256):
                    emit('byte', bytes([b]) * (bits // 8), bytes([b]) * 16)
                for _ in range(args.random):
                    emit('random', rng.randbytes(bits // 8), rng.randbytes(16))
                data = bytes(16)
                for _ in range(1000):
                    data = emit('chain', rng.randbytes(bits // 8), data)
            manifest['variants'][tag] = {'counts': counts, 'total': sum(counts.values()),
                                        'sha256': hashlib.sha256(path.read_bytes()).hexdigest()}
            print(tag, manifest['variants'][tag], flush=True)
    (args.out / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    aes.close()


if __name__ == '__main__':
    main()
