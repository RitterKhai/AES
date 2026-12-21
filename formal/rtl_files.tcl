# Exact AES-128 RTL list from supplied Formality script and DC log.
set RTL_RELATIVE_FILES [list \
    "decrypt/key128/add_round_key.sv" \
    "decrypt/key128/aes_decrypt_128.sv" \
    "decrypt/key128/expand_single_round.sv" \
    "decrypt/key128/imix_single_col.sv" \
    "decrypt/key128/inv_mix_columns.sv" \
    "decrypt/key128/inv_rotate_word.sv" \
    "decrypt/key128/inv_sbox.sv" \
    "decrypt/key128/inv_shift_rows.sv" \
    "decrypt/key128/inv_sub_bytes.sv" \
    "decrypt/key128/key_expansion.sv" \
    "decrypt/key128/poly_mul.sv" \
    "decrypt/key128/poly_shift.sv" \
    "decrypt/key128/rcon.sv" \
    "decrypt/key128/rotate_word.sv" \
    "decrypt/key128/sbox.sv" \
    "decrypt/key128/single_round.sv" \
    "encrypt/key128/add_round_key.sv" \
    "encrypt/key128/aes_encrypt_128.sv" \
    "encrypt/key128/expand_single_round.sv" \
    "encrypt/key128/gmix_column.sv" \
    "encrypt/key128/key_expansion.sv" \
    "encrypt/key128/mix_columns.sv" \
    "encrypt/key128/rcon.sv" \
    "encrypt/key128/rotate_word.sv" \
    "encrypt/key128/sbox.sv" \
    "encrypt/key128/shift_rows.sv" \
    "encrypt/key128/single_round.sv" \
    "encrypt/key128/sub_bytes.sv" \
    "aes_top.sv" \
]
