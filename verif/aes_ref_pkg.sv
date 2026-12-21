// ---------------------------------------------------------------------------
// aes_ref_pkg -- behavioural AES reference model used as the oracle by the
// self-checking testbenches.
//
// Written deliberately in a different style from the DUT: byte-array state and
// arithmetic loops, rather than the DUT's structural bit-slicing.  The S-box is
// COMPUTED (multiplicative inverse in GF(2^8), then the affine transform of
// FIPS-197 Sec. 5.1.1) instead of being copied from a table, so checking the
// RTL against this model is a genuine cross-check rather than a table diff
// against itself.
//
// Byte order: byte 0 of the AES state (FIPS-197 Sec. 3.4 `in0`) is the MOST
// significant byte of the 128-bit port vectors, i.e. bits [127:120].
// ---------------------------------------------------------------------------
package aes_ref_pkg;

  typedef logic [7:0]   state_t [0:15];
  typedef logic [127:0] rndarr_t [0:14];

  // ---------------- GF(2^8), reduction polynomial x^8+x^4+x^3+x+1 -----------
  function automatic logic [7:0] xtime(input logic [7:0] a);
    return {a[6:0], 1'b0} ^ (a[7] ? 8'h1b : 8'h00);
  endfunction

  function automatic logic [7:0] gmul(input logic [7:0] a, input logic [7:0] b);
    logic [7:0] p, aa, bb;
    p = 8'h00; aa = a; bb = b;
    for (int i = 0; i < 8; i++) begin
      if (bb[0]) p ^= aa;
      aa = xtime(aa);
      bb = bb >> 1;
    end
    return p;
  endfunction

  // ---------------- S-box, built once on first use --------------------------
  function automatic void build_tables(ref logic [7:0] sb [0:255], ref logic [7:0] isb [0:255]);
    localparam logic [7:0] AFFINE_C = 8'h63;
    logic [7:0] inv [0:255];
    logic [7:0] x, y;
    inv[0] = 8'h00;
    for (int a = 1; a < 256; a++)
      for (int b = 1; b < 256; b++)
        if (gmul(a[7:0], b[7:0]) == 8'h01) begin inv[a] = b[7:0]; break; end
    for (int a = 0; a < 256; a++) begin
      x = inv[a];
      y = 8'h00;
      for (int i = 0; i < 8; i++)
        y[i] = x[i] ^ x[(i+4)%8] ^ x[(i+5)%8] ^ x[(i+6)%8] ^ x[(i+7)%8] ^ AFFINE_C[i];
      sb[a] = y;
    end
    for (int a = 0; a < 256; a++) isb[sb[a]] = a[7:0];
  endfunction

  // Tables are built once, on the first lookup, and cached in function statics.
  function automatic logic [7:0] sbox_lut(input logic [7:0] x, input bit inverse);
    static logic [7:0] sb  [0:255];
    static logic [7:0] isb [0:255];
    static bit built = 1'b0;
    if (!built) begin build_tables(sb, isb); built = 1'b1; end
    return inverse ? isb[x] : sb[x];
  endfunction

  function automatic logic [7:0] sbox_of(input logic [7:0] x);
    return sbox_lut(x, 1'b0);
  endfunction

  function automatic logic [7:0] inv_sbox_of(input logic [7:0] x);
    return sbox_lut(x, 1'b1);
  endfunction

  // ---------------- packing helpers ----------------------------------------
  function automatic state_t unpack128(input logic [127:0] v);
    state_t s;
    for (int i = 0; i < 16; i++) s[i] = v[127 - 8*i -: 8];
    return s;
  endfunction

  function automatic logic [127:0] pack128(input state_t s);
    logic [127:0] v;
    for (int i = 0; i < 16; i++) v[127 - 8*i -: 8] = s[i];
    return v;
  endfunction

  // ---------------- round transforms (FIPS-197 Sec. 5.1 / 5.3) --------------
  // state index 4*c + r holds row r, column c.
  function automatic state_t sub_bytes_f(input state_t s);
    state_t t;
    for (int i = 0; i < 16; i++) t[i] = sbox_of(s[i]);
    return t;
  endfunction

  function automatic state_t inv_sub_bytes_f(input state_t s);
    state_t t;
    for (int i = 0; i < 16; i++) t[i] = inv_sbox_of(s[i]);
    return t;
  endfunction

  function automatic state_t shift_rows_f(input state_t s);       // s'[r][c] = s[r][(c+r)%4]
    state_t t;
    for (int r = 0; r < 4; r++)
      for (int c = 0; c < 4; c++) t[4*c + r] = s[4*((c + r) % 4) + r];
    return t;
  endfunction

  function automatic state_t inv_shift_rows_f(input state_t s);   // s'[r][(c+r)%4] = s[r][c]
    state_t t;
    for (int r = 0; r < 4; r++)
      for (int c = 0; c < 4; c++) t[4*((c + r) % 4) + r] = s[4*c + r];
    return t;
  endfunction

  function automatic state_t mix_columns_f(input state_t s);
    state_t t;
    for (int c = 0; c < 4; c++) begin
      logic [7:0] a0, a1, a2, a3;
      a0 = s[4*c+0]; a1 = s[4*c+1]; a2 = s[4*c+2]; a3 = s[4*c+3];
      t[4*c+0] = gmul(a0,8'h02) ^ gmul(a1,8'h03) ^ a2               ^ a3;
      t[4*c+1] = a0               ^ gmul(a1,8'h02) ^ gmul(a2,8'h03) ^ a3;
      t[4*c+2] = a0               ^ a1               ^ gmul(a2,8'h02) ^ gmul(a3,8'h03);
      t[4*c+3] = gmul(a0,8'h03) ^ a1               ^ a2               ^ gmul(a3,8'h02);
    end
    return t;
  endfunction

  function automatic state_t inv_mix_columns_f(input state_t s);
    state_t t;
    for (int c = 0; c < 4; c++) begin
      logic [7:0] a0, a1, a2, a3;
      a0 = s[4*c+0]; a1 = s[4*c+1]; a2 = s[4*c+2]; a3 = s[4*c+3];
      t[4*c+0] = gmul(a0,8'h0e) ^ gmul(a1,8'h0b) ^ gmul(a2,8'h0d) ^ gmul(a3,8'h09);
      t[4*c+1] = gmul(a0,8'h09) ^ gmul(a1,8'h0e) ^ gmul(a2,8'h0b) ^ gmul(a3,8'h0d);
      t[4*c+2] = gmul(a0,8'h0d) ^ gmul(a1,8'h09) ^ gmul(a2,8'h0e) ^ gmul(a3,8'h0b);
      t[4*c+3] = gmul(a0,8'h0b) ^ gmul(a1,8'h0d) ^ gmul(a2,8'h09) ^ gmul(a3,8'h0e);
    end
    return t;
  endfunction

  // ---------------- KeyExpansion (FIPS-197 Sec. 5.2) ------------------------
  // `key` holds the cipher key right-aligned in the low `keybits` bits.
  // Returns round keys 0 .. Nr; entries above Nr are left as 'x.
  function automatic rndarr_t key_expand(input logic [255:0] key, input int keybits);
    rndarr_t rk;
    int nk, nr, total;
    logic [7:0] w [0:59][0:3];
    logic [7:0] t [0:3];
    logic [7:0] tmp, rcon;

    nk    = keybits / 32;
    nr    = nk + 6;
    total = 4 * (nr + 1);

    for (int i = 0; i < nk; i++)
      for (int j = 0; j < 4; j++)
        w[i][j] = key[keybits - 1 - 8*(4*i + j) -: 8];

    rcon = 8'h01;
    for (int i = nk; i < total; i++) begin
      for (int j = 0; j < 4; j++) t[j] = w[i-1][j];
      if (i % nk == 0) begin
        tmp = t[0]; t[0] = t[1]; t[1] = t[2]; t[2] = t[3]; t[3] = tmp;   // RotWord
        for (int j = 0; j < 4; j++) t[j] = sbox_of(t[j]);                 // SubWord
        t[0] ^= rcon;                                                    // Rcon in the MSB
        rcon = xtime(rcon);
      end else if (nk > 6 && i % nk == 4) begin
        for (int j = 0; j < 4; j++) t[j] = sbox_of(t[j]);                 // extra SubWord, Nk=8 only
      end
      for (int j = 0; j < 4; j++) w[i][j] = w[i-nk][j] ^ t[j];
    end

    for (int i = 0; i < 15; i++) rk[i] = 'x;
    for (int r = 0; r <= nr; r++)
      for (int i = 0; i < 4; i++)
        for (int j = 0; j < 4; j++)
          rk[r][127 - 8*(4*i + j) -: 8] = w[4*r + i][j];
    return rk;
  endfunction

  // ---------------- Cipher (FIPS-197 Alg. 1) --------------------------------
  // rnd[0]      : state after the initial AddRoundKey
  // rnd[1..Nr-1]: state after round k  (SubBytes, ShiftRows, MixColumns, AddRoundKey)
  function automatic void ref_encrypt(input  logic [255:0] key, input int keybits,
                                      input  logic [127:0] pt,
                                      output rndarr_t      rnd,
                                      output logic [127:0] ct);
    rndarr_t rk;
    state_t  s;
    int      nr;
    nr = keybits/32 + 6;
    rk = key_expand(key, keybits);
    for (int i = 0; i < 15; i++) rnd[i] = 'x;

    s = unpack128(pt ^ rk[0]);
    rnd[0] = pack128(s);
    for (int r = 1; r < nr; r++) begin
      s = mix_columns_f(shift_rows_f(sub_bytes_f(s)));
      s = unpack128(pack128(s) ^ rk[r]);
      rnd[r] = pack128(s);
    end
    s  = shift_rows_f(sub_bytes_f(s));
    ct = pack128(s) ^ rk[nr];
  endfunction

  // ---------------- InvCipher (FIPS-197 Alg. 3, the straightforward inverse) -
  // rnd[0]      : state after the initial AddRoundKey with w[Nr]
  // rnd[1..Nr-1]: after InvShiftRows, InvSubBytes, AddRoundKey(w[Nr-k]), InvMixColumns
  function automatic void ref_decrypt(input  logic [255:0] key, input int keybits,
                                      input  logic [127:0] ct,
                                      output rndarr_t      rnd,
                                      output logic [127:0] pt);
    rndarr_t rk;
    state_t  s;
    int      nr;
    nr = keybits/32 + 6;
    rk = key_expand(key, keybits);
    for (int i = 0; i < 15; i++) rnd[i] = 'x;

    s = unpack128(ct ^ rk[nr]);
    rnd[0] = pack128(s);
    for (int k = 1; k < nr; k++) begin
      s = inv_sub_bytes_f(inv_shift_rows_f(s));
      s = inv_mix_columns_f(unpack128(pack128(s) ^ rk[nr-k]));
      rnd[k] = pack128(s);
    end
    s  = inv_sub_bytes_f(inv_shift_rows_f(s));
    pt = pack128(s) ^ rk[0];
  endfunction

endpackage
