// Validate the reference model against FIPS-197 App. A/B and the AES_Core_All KATs
// BEFORE it is used to judge the RTL.
#include "aes_ref.h"
using namespace aesref;

static int fails = 0;
static void chk(const char *what, const u8 *got, const char *want_hex, int n = 16) {
    u8 w[32]; hex2bytes(want_hex, w, n);
    char g[80], e[80];
    bytes2hex(got, n, g); bytes2hex(w, n, e);
    if (memcmp(got, w, n) != 0) { printf("  FAIL %-28s got=%s want=%s\n", what, g, e); fails++; }
    else printf("  ok   %-28s %s\n", what, g);
}

int main() {
    printf("== S-box spot checks (algebraically generated) ==\n");
    printf("  sbox[00]=%02x (want 63)  sbox[01]=%02x (want 7c)  sbox[53]=%02x (want ed)  sbox[ff]=%02x (want 16)\n",
           T().sbox[0x00], T().sbox[0x01], T().sbox[0x53], T().sbox[0xff]);
    if (T().sbox[0x00]!=0x63||T().sbox[0x01]!=0x7c||T().sbox[0x53]!=0xed||T().sbox[0xff]!=0x16) { printf("  FAIL sbox\n"); fails++; }
    for (int i = 0; i < 256; i++) if (T().inv_sbox[T().sbox[i]] != i) { printf("  FAIL sbox involution at %d\n", i); fails++; break; }

    printf("== FIPS-197 App. A.1 key schedule (Nk=4) ==\n");
    { u8 k[16]; hex2bytes("2b7e151628aed2a6abf7158809cf4f3c", k, 16); Sched s(k,128);
      chk("w[4..7]  (round key 1)", s.rk(1), "a0fafe1788542cb123a339392a6c7605");
      chk("w[40..43](round key 10)", s.rk(10), "d014f9a8c9ee2589e13f0cc8b6630ca6"); }

    printf("== FIPS-197 App. B cipher example (AES-128) ==\n");
    { u8 k[16], p[16]; Trace tr;
      hex2bytes("2b7e151628aed2a6abf7158809cf4f3c", k, 16);
      hex2bytes("3243f6a8885a308d313198a2e0370734", p, 16);
      encrypt(k, 128, p, tr);
      chk("round0 (start of round 1)", tr.round[0], "193de3bea0f4e22b9ac68d2ae9f84808");
      chk("round1 (start of round 2)", tr.round[1], "a49c7ff2689f352b6b5bea43026a5049");
      // App. B prints the state row-major; read down the columns for the byte order.
      chk("round9 (start of round10)", tr.round[9], "eb40f21e592e38848ba113e71bc342d2");
      chk("ciphertext",                tr.out,      "3925841d02dc09fbdc118597196a0b32"); }

    printf("== AES_Core_All / SP800-38A ECB known-answer tests ==\n");
    struct KAT { const char *key; int bits; const char *pt; const char *ct; };
    static const KAT kats[] = {
      {"2b7e151628aed2a6abf7158809cf4f3c",128,"6bc1bee22e409f96e93d7e117393172a","3ad77bb40d7a3660a89ecaf32466ef97"},
      {"2b7e151628aed2a6abf7158809cf4f3c",128,"ae2d8a571e03ac9c9eb76fac45af8e51","f5d3d58503b9699de785895a96fdbaaf"},
      {"2b7e151628aed2a6abf7158809cf4f3c",128,"30c81c46a35ce411e5fbc1191a0a52ef","43b1cd7f598ece23881b00e3ed030688"},
      {"2b7e151628aed2a6abf7158809cf4f3c",128,"f69f2445df4f9b17ad2b417be66c3710","7b0c785e27e8ad3f8223207104725dd4"},
      {"8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b",192,"6bc1bee22e409f96e93d7e117393172a","bd334f1d6e45f25ff712a214571fa5cc"},
      {"8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b",192,"ae2d8a571e03ac9c9eb76fac45af8e51","974104846d0ad3ad7734ecb3ecee4eef"},
      {"8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b",192,"30c81c46a35ce411e5fbc1191a0a52ef","ef7afd2270e2e60adce0ba2face6444e"},
      {"8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b",192,"f69f2445df4f9b17ad2b417be66c3710","9a4b41ba738d6c72fb16691603c18e0e"},
      {"603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4",256,"6bc1bee22e409f96e93d7e117393172a","f3eed1bdb5d2a03c064b5a7e3db181f8"},
      {"603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4",256,"ae2d8a571e03ac9c9eb76fac45af8e51","591ccb10d410ed26dc5ba74a31362870"},
      {"603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4",256,"30c81c46a35ce411e5fbc1191a0a52ef","b6ed21b99ca6f4f9f153e7b1beafed1d"},
      {"603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4",256,"f69f2445df4f9b17ad2b417be66c3710","23304b7a39f9f3ff067d8d8f9e24ecc7"},
    };
    for (auto &v : kats) {
        u8 k[32], p[16], c[16]; Trace tr; char nm[64];
        hex2bytes(v.key, k, v.bits/8); hex2bytes(v.pt, p, 16); hex2bytes(v.ct, c, 16);
        encrypt(k, v.bits, p, tr);  sprintf(nm, "AES-%d enc %.8s", v.bits, v.pt); chk(nm, tr.out, v.ct);
        decrypt(k, v.bits, c, tr);  sprintf(nm, "AES-%d dec %.8s", v.bits, v.ct); chk(nm, tr.out, v.pt);
    }

    printf("\n%s (%d failures)\n", fails ? "REFERENCE MODEL INVALID" : "REFERENCE MODEL VALIDATED", fails);
    return fails ? 1 : 0;
}
