// Verilator C++ testbench, shared by all six AES variants (clocked, valid/ready
// streaming). Drives the DUT's clk/rst_n/in_valid/in_ready/out_valid/out_ready
// handshake and checks only the final output against the independent reference
// model in aes_ref.h -- this harness is intentionally blackbox; the
// SystemVerilog testbenches in encrypt|decrypt/key*/aes_*_tb.sv are the ones
// that additionally check every round key and intermediate round state via
// whitebox hierarchical references (which would need extra `--public` plumbing
// to do from C++).
//
// The DUT is always the aes_top wrapper, elaborated by run.sh with
// -GMODE=... -GKEY_BITS=..., so the Verilated class and the entire port list are
// the same for all six configurations -- only the reference-model direction and
// the key width vary here, selected by -DVAR_<name>.
#include <verilated.h>
#include "aes_ref.h"
#include <cstdlib>
#include <cstring>
#include <deque>
#include <string>
using namespace aesref;

#include "Vaes_top.h"
typedef Vaes_top Dut;

// Optional waveform dump. VM_TRACE is defined by Verilator only when the model
// was built with --trace-vcd, so a normal regression build compiles this away
// entirely. run.sh passes the output path as argv[2]; without it nothing is
// opened and TRACE_DUMP is a no-op even in a traced build. Two dumps per cycle
// (one each side of the edge) at 5ns apart, matching the SystemVerilog
// harness's 10ns clock so waveforms from the two harnesses line up.
#if VM_TRACE
# include <verilated_vcd_c.h>
static VerilatedVcdC *tfp = nullptr;
static uint64_t trace_time = 0;
# define TRACE_DUMP() do { if (tfp) { tfp->dump(trace_time); } trace_time += 5; } while (0)
#else
# define TRACE_DUMP() do { } while (0)
#endif

#if defined(VAR_ENC128)
  #define NAME "encrypt/key128 (aes_encrypt_128)"
  #define KEYBITS 128
  #define NR 10
  #define DIR_ENC 1
#elif defined(VAR_ENC192)
  #define NAME "encrypt/key192 (aes_encrypt_192)"
  #define KEYBITS 192
  #define NR 12
  #define DIR_ENC 1
#elif defined(VAR_ENC256)
  #define NAME "encrypt/key256 (aes_encrypt_256)"
  #define KEYBITS 256
  #define NR 14
  #define DIR_ENC 1
#elif defined(VAR_DEC128)
  #define NAME "decrypt/key128 (aes_decrypt_128)"
  #define KEYBITS 128
  #define NR 10
  #define DIR_ENC 0
#elif defined(VAR_DEC192)
  #define NAME "decrypt/key192 (aes_decrypt_192)"
  #define KEYBITS 192
  #define NR 12
  #define DIR_ENC 0
#elif defined(VAR_DEC256)
  #define NAME "decrypt/key256 (aes_decrypt_256)"
  #define KEYBITS 256
  #define NR 14
  #define DIR_ENC 0
#else
  #error "define one of VAR_ENC128/ENC192/ENC256/DEC128/DEC192/DEC256"
#endif

// ---- port packing.  Byte 0 of the AES block is the MOST significant byte of the
// port vector, so a 128-bit port word[3] holds bytes 0..3. ----
template <typename W> static void put(W &dst, const u8 *b, int nbytes) {
    int nwords = nbytes / 4;
    for (int i = 0; i < nwords; i++) {
        const u8 *p = b + 4 * i;
        dst[nwords - 1 - i] = ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
                              ((uint32_t)p[2] << 8) | (uint32_t)p[3];
    }
}
template <typename W> static void get(const W &src, u8 *b, int nbytes) {
    int nwords = nbytes / 4;
    for (int i = 0; i < nwords; i++) {
        uint32_t v = src[nwords - 1 - i];
        b[4*i+0]=(u8)(v>>24); b[4*i+1]=(u8)(v>>16); b[4*i+2]=(u8)(v>>8); b[4*i+3]=(u8)v;
    }
}

double sc_time_stamp() { return 0; }  // legacy hook referenced by verilated.cpp

static long long checks = 0, fails = 0;
static const int MAXSHOW = 12;

static void cmp(const char *what, const u8 *got, const u8 *want, int nbytes, const char *ctx) {
    checks++;
    if (memcmp(got, want, nbytes) == 0) return;
    if (fails < MAXSHOW) {
        char g[80], e[80];
        bytes2hex(got, nbytes, g); bytes2hex(want, nbytes, e);
        printf("  MISMATCH %-10s %s\n     rtl=%s\n     ref=%s\n", what, ctx, g, e);
    }
    fails++;
}

// ---- streaming driver: push_xact() offers a transaction and blocks (ticking
// the clock) until the DUT accepts it; the output side is checked every tick
// against an in-order scoreboard, independent of how many are in flight. ----
// orig_data/orig_key are the in_data and in_key that were pushed, checked
// against the DUT's echoed-back out_echo_data/out_echo_key at the same
// out_valid handshake as the result itself -- the same three-way check the
// SystemVerilog whitebox harness does every cycle, just once at the output
// here since this harness is blackbox.
struct Xact { u8 result[16]; u8 orig_data[16]; u8 orig_key[32]; std::string ctx; };
static std::deque<Xact> scoreboard;

static bool bp_enable = false;
static unsigned bp_ctr = 0;

static void set_out_ready(Dut *dut) {
    if (!bp_enable) { dut->out_ready = 1; return; }
    dut->out_ready = (bp_ctr % 3) != 0;
    bp_ctr++;
}

static void check_output(const u8 *got, const u8 *got_echo, const u8 *got_key) {
    if (scoreboard.empty()) {
        checks++; fails++;
        char g[40]; bytes2hex(got, 16, g);
        printf("  MISMATCH result     [unexpected output, scoreboard empty]\n     rtl=%s\n", g);
        return;
    }
    Xact x = scoreboard.front(); scoreboard.pop_front();
    cmp("result", got, x.result, 16, x.ctx.c_str());
    cmp("indata", got_echo, x.orig_data, 16, x.ctx.c_str());
    cmp("key", got_key, x.orig_key, KEYBITS / 8, x.ctx.c_str());
}

// A valid/ready transfer is defined by the PRE-edge combinational state (the
// same in_valid/in_ready/out_valid/out_ready/data the RTL itself samples on
// the rising edge -- e.g. valid_pipe[0] <= in_valid & in_ready). Reading any
// of that *after* eval()-ing the edge is wrong: registers (including
// valid_pipe[NR], which in_ready depends on, and out_data itself) have
// already moved on, so a plain post-edge read can silently observe the NEXT
// cycle's state instead of the one that actually just transferred. This only
// showed up under backpressure on the deepest (NR=14) pipeline in testing --
// shallower pipelines / fewer vectors happened not to hit the exact timing --
// but the mistake is generic, so settle-before-the-edge unconditionally.
static void settle(Dut *dut) { dut->clk = 0; dut->eval(); TRACE_DUMP(); }

static void do_reset(Dut *dut) {
    dut->rst_n = 0;
    dut->in_valid = 0;
    dut->out_ready = 0;
    bp_ctr = 0;
    for (int i = 0; i < 4; i++) { settle(dut); dut->clk = 1; dut->eval(); TRACE_DUMP(); }
    dut->rst_n = 1;
    settle(dut); dut->clk = 1; dut->eval(); TRACE_DUMP();
}

// One full cycle: drive this cycle's out_ready, settle (clk=0) so in_ready/
// out_valid/the data lines reflect what the upcoming edge will actually use,
// snapshot the handshake and any output data, apply the rising edge, then
// check whatever was captured. Returns whether the input side was accepted
// this cycle.
static bool cycle(Dut *dut) {
    set_out_ready(dut);
    settle(dut);
    bool accepted = dut->in_valid && dut->in_ready;
    bool produced = dut->out_valid && dut->out_ready;
    u8 outdata[16], outecho[16], outkey[32];
    if (produced) {
        get(dut->out_data, outdata, 16);
        get(dut->out_echo_data, outecho, 16);
        get(dut->out_echo_key, outkey, KEYBITS / 8);
    }
    dut->clk = 1; dut->eval(); TRACE_DUMP();
    if (produced) check_output(outdata, outecho, outkey);
    return accepted;
}

static void push_xact(Dut *dut, const u8 *key, const u8 *inblk, const std::string &ctx) {
    Xact x;
    x.ctx = ctx;
    Trace tr;
#if DIR_ENC
    encrypt(key, KEYBITS, inblk, tr);
#else
    decrypt(key, KEYBITS, inblk, tr);
#endif
    memcpy(x.result, tr.out, 16);
    memcpy(x.orig_data, inblk, 16);
    memcpy(x.orig_key, key, KEYBITS / 8);

    put(dut->in_key, key, KEYBITS / 8);
    put(dut->in_data, inblk, 16);
    dut->in_valid = 1;

    while (!cycle(dut)) { }
    scoreboard.push_back(x);
}

// end the current burst and block until every pushed transaction is checked
static void wait_drain(Dut *dut) {
    dut->in_valid = 0;
    while (!scoreboard.empty()) cycle(dut);
}

// xorshift64* -- deterministic, so a failure is always reproducible, and
// identical to the SystemVerilog harness's generator so both exercise the same
// random vectors.
static uint64_t rs = 0x9E3779B97F4A7C15ull;
static uint64_t rnd64() { rs ^= rs >> 12; rs ^= rs << 25; rs ^= rs >> 27; return rs * 2685821657736338717ull; }

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Dut *dut = new Dut;

    long long NRAND = (argc > 1) ? atoll(argv[1]) : 200000;
    printf("=== %s : KEYBITS=%d Nr=%d ===\n", NAME, KEYBITS, NR);

#if VM_TRACE
    if (argc > 2 && argv[2][0]) {
        Verilated::traceEverOn(true);
        tfp = new VerilatedVcdC;
        dut->trace(tfp, 99);
        tfp->open(argv[2]);   // run.sh reports the path and size afterwards
    }
#endif

    do_reset(dut);

    // ---- 1. Directed KATs from AES_Core_All (SP 800-38A ECB), full throughput ----
    struct KAT { const char *key; const char *pt; const char *ct; };
#if KEYBITS == 128
    static const char *KEY = "2b7e151628aed2a6abf7158809cf4f3c";
    static const KAT kats[] = {
      {KEY,"6bc1bee22e409f96e93d7e117393172a","3ad77bb40d7a3660a89ecaf32466ef97"},
      {KEY,"ae2d8a571e03ac9c9eb76fac45af8e51","f5d3d58503b9699de785895a96fdbaaf"},
      {KEY,"30c81c46a35ce411e5fbc1191a0a52ef","43b1cd7f598ece23881b00e3ed030688"},
      {KEY,"f69f2445df4f9b17ad2b417be66c3710","7b0c785e27e8ad3f8223207104725dd4"},
      // FIPS-197 Appendix B cipher example
      {"2b7e151628aed2a6abf7158809cf4f3c","3243f6a8885a308d313198a2e0370734","3925841d02dc09fbdc118597196a0b32"},
    };
#elif KEYBITS == 192
    static const char *KEY = "8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b";
    static const KAT kats[] = {
      {KEY,"6bc1bee22e409f96e93d7e117393172a","bd334f1d6e45f25ff712a214571fa5cc"},
      {KEY,"ae2d8a571e03ac9c9eb76fac45af8e51","974104846d0ad3ad7734ecb3ecee4eef"},
      {KEY,"30c81c46a35ce411e5fbc1191a0a52ef","ef7afd2270e2e60adce0ba2face6444e"},
      {KEY,"f69f2445df4f9b17ad2b417be66c3710","9a4b41ba738d6c72fb16691603c18e0e"},
    };
#else
    static const char *KEY = "603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4";
    static const KAT kats[] = {
      {KEY,"6bc1bee22e409f96e93d7e117393172a","f3eed1bdb5d2a03c064b5a7e3db181f8"},
      {KEY,"ae2d8a571e03ac9c9eb76fac45af8e51","591ccb10d410ed26dc5ba74a31362870"},
      {KEY,"30c81c46a35ce411e5fbc1191a0a52ef","b6ed21b99ca6f4f9f153e7b1beafed1d"},
      {KEY,"f69f2445df4f9b17ad2b417be66c3710","23304b7a39f9f3ff067d8d8f9e24ecc7"},
    };
#endif
    long long f0 = fails;
    bp_enable = false;
    for (auto &v : kats) {
        u8 k[32], p[16], c[16]; char ctx[128];
        hex2bytes(v.key, k, KEYBITS/8); hex2bytes(v.pt, p, 16); hex2bytes(v.ct, c, 16);
#if DIR_ENC
        sprintf(ctx, "[KAT enc pt=%s]", v.pt);
        push_xact(dut, k, p, ctx);
#else
        sprintf(ctx, "[KAT dec ct=%s]", v.ct);
        push_xact(dut, k, c, ctx);
#endif
    }
    wait_drain(dut);
    printf("  directed KATs vs AES_Core_All/FIPS-197: %s (%lld vectors)\n",
           fails == f0 ? "PASS" : "FAIL", (long long)(sizeof(kats)/sizeof(kats[0])));

    // ---- 2. Corner cases + single-bit walks, under backpressure ----
    f0 = fails;
    bp_enable = true;
    {
        u8 k[32], b[16];
        const char *corner[] = {"all-zero", "all-ones", "key0-data-ff", "keyff-data0"};
        for (int ci = 0; ci < 4; ci++) {
            memset(k, (ci==1||ci==3) ? 0xff : 0x00, sizeof k);
            memset(b, (ci==1||ci==2) ? 0xff : 0x00, 16);
            char ctx[64]; sprintf(ctx, "[corner %s]", corner[ci]);
            push_xact(dut, k, b, ctx);
        }
        // single-bit walks on key and data
        for (int bit = 0; bit < KEYBITS; bit++) {
            memset(k, 0, sizeof k); memset(b, 0, 16);
            k[bit/8] = (u8)(0x80 >> (bit%8));
            char ctx[64]; sprintf(ctx, "[keybit %d]", bit);
            push_xact(dut, k, b, ctx);
        }
        for (int bit = 0; bit < 128; bit++) {
            memset(k, 0, sizeof k); memset(b, 0, 16);
            b[bit/8] = (u8)(0x80 >> (bit%8));
            char ctx[64]; sprintf(ctx, "[databit %d]", bit);
            push_xact(dut, k, b, ctx);
        }
    }
    wait_drain(dut);
    printf("  corner + single-bit-walk vectors:       %s\n", fails == f0 ? "PASS" : "FAIL");

    // ---- 3. Randomized, full throughput (many different keys in flight) ----
    f0 = fails;
    bp_enable = false;
    for (long long n = 0; n < NRAND; n++) {
        u8 k[32], b[16];
        for (int i = 0; i < KEYBITS/8; i += 8) { uint64_t r = rnd64(); memcpy(k+i, &r, 8); }
        for (int i = 0; i < 16; i += 8)        { uint64_t r = rnd64(); memcpy(b+i, &r, 8); }
        char ctx[96]; char kh[80], bh[40];
        bytes2hex(k, KEYBITS/8, kh); bytes2hex(b, 16, bh);
        sprintf(ctx, "[rand n=%lld key=%.16s.. blk=%.16s..]", n, kh, bh);
        push_xact(dut, k, b, ctx);
        if (fails > MAXSHOW) break;
    }
    wait_drain(dut);
    printf("  randomized vectors (%lld):%*s%s\n", NRAND, 15, "", fails == f0 ? "PASS" : "FAIL");

    printf("--- %s: %lld checks, %lld mismatches ---\n\n", NAME, checks, fails);
#if VM_TRACE
    if (tfp) { tfp->close(); delete tfp; tfp = nullptr; }
#endif
    delete dut;
    return fails ? 1 : 0;
}
