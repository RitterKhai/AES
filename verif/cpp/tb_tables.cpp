// Exhaustive check of the RTL lookup tables against spec-derived values.
// -DTBL_SBOX / -DTBL_INVSBOX / -DTBL_RCON select which primitive is the top module.
//
// Every leaf module carries its variant's prefix (enc128_sbox, dec256_inv_sbox,
// ...) so that all six variants can be elaborated together, so the Verilated
// class name differs per variant too. run.sh passes it in:
//   -DTBL_HDR='"Venc128_sbox.h"' -DTBL_CLASS=Venc128_sbox
#include <verilated.h>
#include "aes_ref.h"
using namespace aesref;
double sc_time_stamp() { return 0; }

#if !defined(TBL_HDR) || !defined(TBL_CLASS)
  #error "define TBL_HDR and TBL_CLASS (see run.sh)"
#endif
#include TBL_HDR
typedef TBL_CLASS Dut;

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Dut *dut = new Dut;
    int bad = 0;

#if defined(TBL_SBOX)
    for (int i = 0; i < 256; i++) {
        dut->a = (uint8_t)i; dut->eval();
        if (dut->c != T().sbox[i]) {
            if (bad < 20) printf("  SBOX[%02x] rtl=%02x spec=%02x\n", i, dut->c, T().sbox[i]);
            bad++;
        }
    }
    printf("  sbox: 256/256 entries checked, %d wrong\n", bad);

#elif defined(TBL_INVSBOX)
    for (int i = 0; i < 256; i++) {
        dut->sbin = (uint8_t)i; dut->eval();
        if (dut->sbout != T().inv_sbox[i]) {
            if (bad < 20) printf("  INV_SBOX[%02x] rtl=%02x spec=%02x\n", i, dut->sbout, T().inv_sbox[i]);
            bad++;
        }
    }
    printf("  inv_sbox: 256/256 entries checked, %d wrong\n", bad);

#elif defined(TBL_RCON)
    // FIPS-197 Sec 5.2: Rcon[j] = [x^(j-1), 00, 00, 00] in GF(2^8), for j = 1..10.
    uint8_t r = 0x01;
    for (int sel = 0; sel < 16; sel++) {
        dut->sel = (uint8_t)sel; dut->eval();
        uint32_t want;
        if (sel >= 1 && sel <= 10) { want = (uint32_t)r << 24; r = xtime(r); }
        else want = 0;  // unused encodings must be a defined constant, not a latch
        if (dut->outs != want) { printf("  RCON[%x] rtl=%08x spec=%08x\n", sel, dut->outs, want); bad++; }
    }
    printf("  rcon: 16/16 selects checked (10 defined + 6 unused), %d wrong\n", bad);
#endif

    delete dut;
    return bad ? 1 : 0;
}
