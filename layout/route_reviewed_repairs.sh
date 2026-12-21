#!/usr/bin/env bash
# Marker fingerprints from the verified AES 45% closure on ICC L-2016.03-SP1.
reviewed_marker_fingerprint() {
    awk -F ' = ' '
        /^marker [0-9]+:/ {if (record != "") print record; record=""}
        $1 ~ /^  (type|bbox|layer_names|net1_name|net2_name)$/ {
            sub(/\r$/,"")
            record=record "|" $0
        }
        END {if (record != "") print record}
    ' "$1" | LC_ALL=C sort | sha256sum | cut -d ' ' -f 1
}

reviewed_repair() {
    local report=$1 drc=$2 dir fingerprint
    dir=$(dirname "$report")
    [[ ${AES_ROUTE_CORES:-4} == 4 && -s "$dir/DRC_MARKERS.txt" ]] || return 1
    grep -Fqx '0.450000 1.0 30.0' "$dir/FLOORPLAN_CONFIG.txt" || return 1
    fingerprint=$(reviewed_marker_fingerprint "$dir/DRC_MARKERS.txt") || return 1
    reviewed_options=()
    case "$drc:$fingerprint" in
        31:1f829f698f450caeb514d43ed73b3ecb4d44b71733cce2bb70dd3efd71b918f9)
            reviewed_mode=clip
            reviewed_label=decrypt_clip
            reviewed_options=(
                'AES_ROUTE_FIX_NETS=u_decrypt/n49188 u_decrypt/n49190 u_decrypt/n49193 u_decrypt/n49204 u_decrypt/n49508 u_decrypt/n49524 u_decrypt/n49535 u_decrypt/n49540 u_decrypt/n49786 u_decrypt/n50067 u_decrypt/n50071 u_decrypt/n50078 u_decrypt/n50088 u_decrypt/n50101 u_decrypt/n50105 u_decrypt/n50319 u_decrypt/n50532'
            )
            ;;
        27:8d1b1f7e59170767474ba6ad924130802748b171c6ee6541675721bc790b1157)
            reviewed_mode=local_place
            reviewed_label=decrypt_placement
            reviewed_options=(AES_ROUTE_FIX_ITERATIONS=5 'AES_ROUTE_FIX_BOX={335 64} {356 87}')
            ;;
        10:7979fd0b7f354da28e64d2f1aa7696cbc5f132bbd9451678556966cd17e1963a)
            reviewed_mode=local_place
            reviewed_label=encrypt_first_placement
            reviewed_options=(AES_ROUTE_FIX_ITERATIONS=5 'AES_ROUTE_FIX_BOX={396.4 829.0} {399.3 833.5}')
            ;;
        7:a31e20e3180cb2beac18694eefc9f5a18268af539fd221900c0db9295e103d52)
            reviewed_mode=local_place
            reviewed_label=encrypt_second_placement
            reviewed_options=(AES_ROUTE_FIX_ITERATIONS=5 'AES_ROUTE_FIX_BOX={394.3 830.2} {396.5 834.2}')
            ;;
        1:4085197c078f6755adb3cdc076d36e539f1cbf6c2d178089e44e11889fd6eb93)
            reviewed_mode=local_place
            reviewed_label=encrypt_signal_pg_short
            reviewed_options=(
                'AES_ROUTE_FIX_BOX={394.8 827.4} {400.4 832.9}'
                AES_ROUTE_FIX_CELL=u_encrypt/U8101
                AES_ROUTE_FIX_CELL_DX=3.04
                AES_ROUTE_FIX_NETS=u_encrypt/n20503
                AES_ROUTE_FIX_RECONNECT=listed
            )
            ;;
        *) return 1 ;;
    esac
}
