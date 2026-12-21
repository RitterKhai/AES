#!/usr/bin/env bash

set -uo pipefail

# =============================================================================
# AES-128 Combined ENCRYPT + DECRYPT
# VCS + UVM 1.2 + FSDB
#
# Usage:
#
#   ./run_vcs_aes128_uvm_fsdb.sh
#       -> aes_test, NITEMS=100
#
#   ./run_vcs_aes128_uvm_fsdb.sh 100
#       -> aes_test, NITEMS=100
#
#   ./run_vcs_aes128_uvm_fsdb.sh aes_smoke_test
#
#   ./run_vcs_aes128_uvm_fsdb.sh aes_random_test 1000
#
#   ./run_vcs_aes128_uvm_fsdb.sh aes_back_to_back_test 100
#
#   ./run_vcs_aes128_uvm_fsdb.sh aes_backpressure_test 100
#
#   ./run_vcs_aes128_uvm_fsdb.sh aes_reset_test 100
# =============================================================================


# =============================================================================
# ARGUMENTS
# =============================================================================

TESTNAME="aes_test"
NITEMS="100"


if [[ $# -ge 1 ]]; then

    # Backward-compatible usage:
    #
    #   ./run_vcs_aes128_uvm_fsdb.sh 100
    #
    if [[ "$1" =~ ^[0-9]+$ ]]; then

        NITEMS="$1"

    else

        TESTNAME="$1"

        if [[ $# -ge 2 ]]; then
            NITEMS="$2"
        fi

    fi

fi


if [[ $# -gt 2 ]]; then

    echo "ERROR: too many arguments"
    echo
    echo "Usage:"
    echo "  $0"
    echo "  $0 100"
    echo "  $0 aes_smoke_test"
    echo "  $0 aes_random_test 1000"

    exit 2

fi


if ! [[ "${NITEMS}" =~ ^[1-9][0-9]*$ ]]; then

    echo "ERROR: NITEMS must be a positive integer."
    echo
    echo "Examples:"
    echo "  $0"
    echo "  $0 100"
    echo "  $0 aes_nist_test"
    echo "  $0 aes_random_test 1000"

    exit 2

fi


# =============================================================================
# PROJECT PATHS
# =============================================================================

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

UVM_DIR="${ROOT}/uvm_env"
VERIF_DIR="${ROOT}/verif"


# =============================================================================
# BUILD / LOG / WAVEFORM PATHS
#
# IMPORTANT:
# Build on native Linux filesystem.
# Do NOT build VCS directly under /mnt/hgfs because VMware HGFS can cause
# symbolic-link problems.
# =============================================================================

BUILD_BASE="${HOME}/aes_vcs_build"

BUILD_DIR="${BUILD_BASE}/vcs_aes128_combined"

LOG_DIR="${BUILD_BASE}/logs"

WAVE_DIR="${BUILD_BASE}/waves"


COMPILE_LOG="${LOG_DIR}/compile_${TESTNAME}.log"

RUN_LOG="${LOG_DIR}/run_${TESTNAME}.log"

FSDB_FILE="${WAVE_DIR}/aes128_${TESTNAME}.fsdb"


# =============================================================================
# MAIN FILES
# =============================================================================

AES_TOP="${ROOT}/aes_top.sv"

AES_REF_PKG="${VERIF_DIR}/aes_ref_pkg.sv"

AES_IF="${UVM_DIR}/aes_if.sv"

UVM_PKG="${UVM_DIR}/uvm_aes_pkg.sv"

UVM_TB="${UVM_DIR}/tb_aes_uvm.sv"


mkdir -p "${BUILD_BASE}"
mkdir -p "${LOG_DIR}"
mkdir -p "${WAVE_DIR}"


: > "${COMPILE_LOG}"
: > "${RUN_LOG}"


# =============================================================================
# CHECK VCS
# =============================================================================

if ! command -v vcs >/dev/null 2>&1; then

    echo "ERROR: vcs was not found in PATH." | tee -a "${COMPILE_LOG}"

    echo "COMPILE FAIL" | tee -a "${COMPILE_LOG}"

    exit 127

fi


# =============================================================================
# FIND VERDI
# =============================================================================

if [[ -z "${VERDI_HOME:-}" ]]; then

    if command -v verdi >/dev/null 2>&1; then

        VERDI_BIN="$(readlink -f "$(command -v verdi)")"

        VERDI_HOME="$(cd "$(dirname "${VERDI_BIN}")/.." && pwd)"

        export VERDI_HOME

    fi

fi


if [[ -z "${VERDI_HOME:-}" ]]; then

    echo "ERROR: VERDI_HOME is not set and verdi is not in PATH." \
        | tee -a "${COMPILE_LOG}"

    echo "COMPILE FAIL" \
        | tee -a "${COMPILE_LOG}"

    exit 10

fi


# =============================================================================
# FIND VERDI FSDB PLI
# =============================================================================

NOVAS_TAB=""
PLI_A=""


for PLI_DIR in \
    "${VERDI_HOME}/share/PLI/VCS/LINUX64" \
    "${VERDI_HOME}/share/PLI/VCS/linux64" \
    "${VERDI_HOME}/share/PLI/VCS"
do

    if [[ -f "${PLI_DIR}/novas.tab" && \
          -f "${PLI_DIR}/pli.a" ]]; then

        NOVAS_TAB="${PLI_DIR}/novas.tab"

        PLI_A="${PLI_DIR}/pli.a"

        break

    fi

done


if [[ -z "${NOVAS_TAB}" || \
      -z "${PLI_A}" ]]; then

    echo "ERROR: Cannot find Verdi FSDB PLI files." \
        | tee -a "${COMPILE_LOG}"

    echo "VERDI_HOME=${VERDI_HOME}" \
        | tee -a "${COMPILE_LOG}"

    echo \
        | tee -a "${COMPILE_LOG}"

    echo "Try:" \
        | tee -a "${COMPILE_LOG}"

    echo "  find \"${VERDI_HOME}\" \\( -name novas.tab -o -name pli.a \\)" \
        | tee -a "${COMPILE_LOG}"

    echo "COMPILE FAIL" \
        | tee -a "${COMPILE_LOG}"

    exit 11

fi


# =============================================================================
# CHECK REQUIRED FILES
# =============================================================================

REQUIRED_FILES=(

    "${AES_TOP}"

    "${AES_REF_PKG}"

    "${AES_IF}"

    "${UVM_DIR}/aes_txn.sv"

    "${UVM_DIR}/aes_cfg.sv"

    "${UVM_DIR}/aes_sequencer.sv"

    "${UVM_DIR}/aes_driver.sv"

    "${UVM_DIR}/aes_monitor.sv"

    "${UVM_DIR}/aes_agent.sv"

    "${UVM_DIR}/aes_scoreboard.sv"

    "${UVM_DIR}/aes_env.sv"

    "${UVM_DIR}/aes_sequences.sv"

    "${UVM_DIR}/aes_test.sv"

    "${UVM_DIR}/aes_plan_sequences.sv"

    "${UVM_DIR}/aes_plan_tests.sv"

    "${UVM_PKG}"

    "${UVM_TB}"

)


MISSING=0


for FILE in "${REQUIRED_FILES[@]}"; do

    if [[ ! -f "${FILE}" ]]; then

        echo "ERROR: missing required file:" \
            | tee -a "${COMPILE_LOG}"

        echo "  ${FILE}" \
            | tee -a "${COMPILE_LOG}"

        MISSING=1

    fi

done


if [[ ${MISSING} -ne 0 ]]; then

    echo "COMPILE FAIL" \
        | tee -a "${COMPILE_LOG}"

    exit 3

fi


# =============================================================================
# CHECK AES RTL DIRECTORIES
# =============================================================================

if [[ ! -d "${ROOT}/encrypt/key128" ]]; then

    echo "ERROR: missing directory:" \
        | tee -a "${COMPILE_LOG}"

    echo "  ${ROOT}/encrypt/key128" \
        | tee -a "${COMPILE_LOG}"

    echo "COMPILE FAIL" \
        | tee -a "${COMPILE_LOG}"

    exit 3

fi


if [[ ! -d "${ROOT}/decrypt/key128" ]]; then

    echo "ERROR: missing directory:" \
        | tee -a "${COMPILE_LOG}"

    echo "  ${ROOT}/decrypt/key128" \
        | tee -a "${COMPILE_LOG}"

    echo "COMPILE FAIL" \
        | tee -a "${COMPILE_LOG}"

    exit 3

fi


# =============================================================================
# COLLECT AES-128 RTL
#
# Exclude:
#
#   *_tb.sv
#
# and accidental duplicate download files such as:
#
#   module(1).sv
#   module(2).sv
# =============================================================================

mapfile -t RTL_FILES < <(

    find \
        "${ROOT}/decrypt/key128" \
        "${ROOT}/encrypt/key128" \
        -type f \
        -name '*.sv' \
        ! -name '*_tb.sv' \
        -print \
        | sort \
        | grep -Ev '\([0-9]+\)\.sv$'

)


if [[ ${#RTL_FILES[@]} -eq 0 ]]; then

    echo "ERROR: no AES-128 RTL files found." \
        | tee -a "${COMPILE_LOG}"

    echo "COMPILE FAIL" \
        | tee -a "${COMPILE_LOG}"

    exit 4

fi


# =============================================================================
# CLEAN BUILD
# =============================================================================

rm -rf "${BUILD_DIR}"

mkdir -p "${BUILD_DIR}"


cd "${BUILD_DIR}" || exit 1


# =============================================================================
# INFORMATION
# =============================================================================

echo
echo "========================================================================"
echo " AES-128 COMBINED ENCRYPT + DECRYPT UVM"
echo "========================================================================"
echo
echo "PROJECT ROOT : ${ROOT}"
echo
echo "BUILD DIR    : ${BUILD_DIR}"
echo
echo "TEST         : ${TESTNAME}"
echo "NITEMS       : ${NITEMS}"
echo
echo "COMPILE LOG  : ${COMPILE_LOG}"
echo "RUN LOG      : ${RUN_LOG}"
echo "FSDB         : ${FSDB_FILE}"
echo
echo "VERDI_HOME   : ${VERDI_HOME}"
echo "NOVAS_TAB    : ${NOVAS_TAB}"
echo "PLI_A        : ${PLI_A}"
echo
echo "========================================================================"
echo


# =============================================================================
# COMPILE
# =============================================================================

set +e


vcs \
    -full64 \
    -sverilog \
    -lca \
    -kdb \
    -assert svaext \
    -ntb_opts uvm-1.2 \
    -timescale=1ns/1ps \
    -debug_access+all \
    +vcs+lic+wait \
    -P "${NOVAS_TAB}" "${PLI_A}" \
    +incdir+"${UVM_DIR}" \
    +incdir+"${VERIF_DIR}" \
    "${AES_REF_PKG}" \
    "${RTL_FILES[@]}" \
    "${AES_TOP}" \
    "${AES_IF}" \
    "${UVM_PKG}" \
    "${UVM_TB}" \
    -top tb_aes_uvm \
    -o simv \
    -l "${COMPILE_LOG}"


COMPILE_RC=$?


set -e


# =============================================================================
# COMPILE RESULT
# =============================================================================

echo >> "${COMPILE_LOG}"


if [[ ${COMPILE_RC} -eq 0 && \
      -x ./simv ]]; then

    echo "COMPILE SUCCESS" \
        | tee -a "${COMPILE_LOG}"

else

    echo "COMPILE FAIL" \
        | tee -a "${COMPILE_LOG}"

    echo
    echo "Compile log:"
    echo "  ${COMPILE_LOG}"

    exit 1

fi


# =============================================================================
# REMOVE OLD WAVEFORM
# =============================================================================

rm -f "${FSDB_FILE}"


# =============================================================================
# RUN SIMULATION
# =============================================================================

echo
echo "========================================================================"
echo " RUNNING ${TESTNAME}"
echo "========================================================================"
echo


set +e


./simv \
    +UVM_TESTNAME="${TESTNAME}" \
    +NITEMS="${NITEMS}" \
    +UVM_VERBOSITY=UVM_MEDIUM \
    +UVM_NO_RELNOTES \
    +FSDBFILE="${FSDB_FILE}" \
    -l "${RUN_LOG}"


SIM_RC=$?


set -e


# =============================================================================
# DETERMINE TEST RESULT
# =============================================================================

TEST_OK=0


if [[ ${SIM_RC} -eq 0 ]]; then

    if grep -q \
        "AES_TEST_RESULT.*TEST PASS" \
        "${RUN_LOG}"
    then

        if ! grep -Eq \
            'UVM_ERROR[[:space:]]*:[[:space:]]*[1-9][0-9]*' \
            "${RUN_LOG}"
        then

            if ! grep -Eq \
                'UVM_FATAL[[:space:]]*:[[:space:]]*[1-9][0-9]*' \
                "${RUN_LOG}"
            then

                TEST_OK=1

            fi

        fi

    fi

fi


# =============================================================================
# FINAL RUN LOG RESULT
# =============================================================================

echo >> "${RUN_LOG}"


if [[ ${TEST_OK} -eq 1 ]]; then

    echo "TEST PASS" \
        | tee -a "${RUN_LOG}"

else

    echo "TEST FAIL" \
        | tee -a "${RUN_LOG}"

fi


# =============================================================================
# SUMMARY
# =============================================================================

echo
echo "========================================================================"
echo " SIMULATION FINISHED"
echo "========================================================================"
echo
echo "TEST         : ${TESTNAME}"
echo
echo "COMPILE LOG  : ${COMPILE_LOG}"
echo "RUN LOG      : ${RUN_LOG}"
echo "FSDB         : ${FSDB_FILE}"
echo


if [[ -f "${FSDB_FILE}" ]]; then

    echo "FSDB created successfully."

else

    echo "WARNING: FSDB file was not created."

fi


echo
echo "Open waveform with:"
echo
echo "verdi \\"
echo "  -dbdir ${BUILD_DIR}/simv.daidir \\"
echo "  -ssf ${FSDB_FILE} &"
echo
echo "========================================================================"
echo


# =============================================================================
# RETURN STATUS
# =============================================================================

if [[ ${TEST_OK} -eq 1 ]]; then

    exit 0

else

    exit 1

fi