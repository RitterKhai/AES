// Independent AES reference model, derived from FIPS-197 definitions.
// The S-box is COMPUTED algebraically (multiplicative inverse in GF(2^8) then the
// affine transform of Sec. 5.1.1), not copied from the RTL or from any table, so
// comparing it against the RTL table is a genuine cross-check.
#pragma once
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <vector>

namespace aesref {

typedef uint8_t u8;

// ---- GF(2^8) with the AES reduction polynomial m(x) = x^8+x^4+x^3+x+1 (0x11b) ----
static inline u8 xtime(u8 a) { return (u8)((a << 1) ^ ((a & 0x80) ? 0x1b : 0x00)); }

static inline u8 gmul(u8 a, u8 b) {
    u8 p = 0;
    for (int i = 0; i < 8; i++) {
        if (b & 1) p ^= a;
        a = xtime(a);
        b >>= 1;
    }
    return p;
}

struct Tables {
    u8 sbox[256];
    u8 inv_sbox[256];
    Tables() {
        // multiplicative inverse (0 maps to 0), by exhaustive search
        u8 inv[256];
        inv[0] = 0;
        for (int a = 1; a < 256; a++) {
            for (int b = 1; b < 256; b++) {
                if (gmul((u8)a, (u8)b) == 1) { inv[a] = (u8)b; break; }
            }
        }
        // affine transform: b'_i = b_i ^ b_(i+4)%8 ^ b_(i+5)%8 ^ b_(i+6)%8 ^ b_(i+7)%8 ^ c_i, c=0x63
        for (int a = 0; a < 256; a++) {
            u8 x = inv[a], y = 0;
            for (int i = 0; i < 8; i++) {
                int bit = ((x >> i) & 1) ^ ((x >> ((i + 4) % 8)) & 1) ^
                          ((x >> ((i + 5) % 8)) & 1) ^ ((x >> ((i + 6) % 8)) & 1) ^
                          ((x >> ((i + 7) % 8)) & 1) ^ ((0x63 >> i) & 1);
                y |= (u8)(bit << i);
            }
            sbox[a] = y;
        }
        for (int a = 0; a < 256; a++) inv_sbox[sbox[a]] = (u8)a;
    }
};

static const Tables& T() { static Tables t; return t; }

// ---- state helpers.  state[] is the 16-byte sequence in FIPS-197 input order:
// state[4*c + r] is the byte at row r, column c.  Byte 0 is the most significant
// byte of the 128-bit port vector. ----
static void SubBytes(u8 s[16])    { for (int i = 0; i < 16; i++) s[i] = T().sbox[s[i]]; }
static void InvSubBytes(u8 s[16]) { for (int i = 0; i < 16; i++) s[i] = T().inv_sbox[s[i]]; }

static void ShiftRows(u8 s[16]) {
    u8 t[16];
    for (int r = 0; r < 4; r++)
        for (int c = 0; c < 4; c++) t[4 * c + r] = s[4 * ((c + r) % 4) + r];
    memcpy(s, t, 16);
}
static void InvShiftRows(u8 s[16]) {
    u8 t[16];
    for (int r = 0; r < 4; r++)
        for (int c = 0; c < 4; c++) t[4 * ((c + r) % 4) + r] = s[4 * c + r];
    memcpy(s, t, 16);
}

static void MixColumns(u8 s[16]) {
    for (int c = 0; c < 4; c++) {
        u8 *p = s + 4 * c, a0 = p[0], a1 = p[1], a2 = p[2], a3 = p[3];
        p[0] = (u8)(gmul(a0,2) ^ gmul(a1,3) ^ a2 ^ a3);
        p[1] = (u8)(a0 ^ gmul(a1,2) ^ gmul(a2,3) ^ a3);
        p[2] = (u8)(a0 ^ a1 ^ gmul(a2,2) ^ gmul(a3,3));
        p[3] = (u8)(gmul(a0,3) ^ a1 ^ a2 ^ gmul(a3,2));
    }
}
static void InvMixColumns(u8 s[16]) {
    for (int c = 0; c < 4; c++) {
        u8 *p = s + 4 * c, a0 = p[0], a1 = p[1], a2 = p[2], a3 = p[3];
        p[0] = (u8)(gmul(a0,0x0e) ^ gmul(a1,0x0b) ^ gmul(a2,0x0d) ^ gmul(a3,0x09));
        p[1] = (u8)(gmul(a0,0x09) ^ gmul(a1,0x0e) ^ gmul(a2,0x0b) ^ gmul(a3,0x0d));
        p[2] = (u8)(gmul(a0,0x0d) ^ gmul(a1,0x09) ^ gmul(a2,0x0e) ^ gmul(a3,0x0b));
        p[3] = (u8)(gmul(a0,0x0b) ^ gmul(a1,0x0d) ^ gmul(a2,0x09) ^ gmul(a3,0x0e));
    }
}
static void AddRoundKey(u8 s[16], const u8 rk[16]) { for (int i = 0; i < 16; i++) s[i] ^= rk[i]; }

// ---- KeyExpansion (FIPS-197 Sec 5.2), Nk words in, 4*(Nr+1) words out ----
struct Sched {
    int Nk, Nr;
    u8 w[15 * 16];  // round keys, laid out as (Nr+1) x 16 bytes
    Sched(const u8 *key, int keybits) {
        Nk = keybits / 32;
        Nr = Nk + 6;
        int total = 4 * (Nr + 1);
        u8 W[60][4];
        for (int i = 0; i < Nk; i++)
            for (int j = 0; j < 4; j++) W[i][j] = key[4 * i + j];
        u8 rcon = 0x01;
        for (int i = Nk; i < total; i++) {
            u8 t[4] = {W[i-1][0], W[i-1][1], W[i-1][2], W[i-1][3]};
            if (i % Nk == 0) {
                u8 tmp = t[0];                                    // RotWord
                t[0] = t[1]; t[1] = t[2]; t[2] = t[3]; t[3] = tmp;
                for (int j = 0; j < 4; j++) t[j] = T().sbox[t[j]];  // SubWord
                t[0] ^= rcon;                                      // Rcon in the MSB
                rcon = xtime(rcon);
            } else if (Nk > 6 && i % Nk == 4) {
                for (int j = 0; j < 4; j++) t[j] = T().sbox[t[j]];  // extra SubWord, Nk=8 only
            }
            for (int j = 0; j < 4; j++) W[i][j] = (u8)(W[i - Nk][j] ^ t[j]);
        }
        for (int i = 0; i < total; i++)
            for (int j = 0; j < 4; j++) w[4 * i + j] = W[i][j];
    }
    const u8 *rk(int round) const { return w + 16 * round; }
};

// ---- Cipher / InvCipher with full intermediate capture ----
// enc_round[k] for k=0     : state after the initial AddRoundKey
//              for k=1..Nr-1: state after round k (SubBytes,ShiftRows,MixColumns,AddRoundKey)
struct Trace {
    u8 round[15][16];
    u8 out[16];
};

static void encrypt(const u8 *key, int keybits, const u8 pt[16], Trace &tr) {
    Sched ks(key, keybits);
    u8 s[16]; memcpy(s, pt, 16);
    AddRoundKey(s, ks.rk(0));
    memcpy(tr.round[0], s, 16);
    for (int r = 1; r < ks.Nr; r++) {
        SubBytes(s); ShiftRows(s); MixColumns(s); AddRoundKey(s, ks.rk(r));
        memcpy(tr.round[r], s, 16);
    }
    SubBytes(s); ShiftRows(s); AddRoundKey(s, ks.rk(ks.Nr));
    memcpy(tr.out, s, 16);
}

// InvCipher, FIPS-197 Alg. 3 (the straightforward inverse, which is what this RTL builds).
// dec_round[k] for k=0     : state after the initial AddRoundKey with w[Nr]
//              for k=1..Nr-1: state after InvShiftRows,InvSubBytes,AddRoundKey(w[Nr-k]),InvMixColumns
static void decrypt(const u8 *key, int keybits, const u8 ct[16], Trace &tr) {
    Sched ks(key, keybits);
    u8 s[16]; memcpy(s, ct, 16);
    AddRoundKey(s, ks.rk(ks.Nr));
    memcpy(tr.round[0], s, 16);
    for (int k = 1; k < ks.Nr; k++) {
        InvShiftRows(s); InvSubBytes(s); AddRoundKey(s, ks.rk(ks.Nr - k)); InvMixColumns(s);
        memcpy(tr.round[k], s, 16);
    }
    InvShiftRows(s); InvSubBytes(s); AddRoundKey(s, ks.rk(0));
    memcpy(tr.out, s, 16);
}

// ---- hex helpers ----
static bool hex2bytes(const char *h, u8 *out, int n) {
    int k = 0;
    for (int i = 0; i < n; i++) {
        int hi = -1, lo = -1;
        auto nib = [&](char c) -> int {
            if (c >= '0' && c <= '9') return c - '0';
            if (c >= 'a' && c <= 'f') return c - 'a' + 10;
            if (c >= 'A' && c <= 'F') return c - 'A' + 10;
            return -1;
        };
        while (h[k] && nib(h[k]) < 0) k++;
        hi = nib(h[k++]);
        while (h[k] && nib(h[k]) < 0) k++;
        lo = nib(h[k++]);
        if (hi < 0 || lo < 0) return false;
        out[i] = (u8)((hi << 4) | lo);
    }
    return true;
}
static void bytes2hex(const u8 *b, int n, char *out) {
    for (int i = 0; i < n; i++) sprintf(out + 2 * i, "%02x", b[i]);
    out[2 * n] = 0;
}

} // namespace aesref
