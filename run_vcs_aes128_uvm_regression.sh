#!/usr/bin/env bash

set -uo pipefail

# =============================================================================
# AES-128 COMPLETE UVM REGRESSION
#
# Runs:
#
#   1. aes_smoke_test
#   2. aes_nist_test
#   3. aes_zero_test
#   4. aes_ones_test
#   5. aes_random_test
#   6. aes_back_to_back_test
#   7. aes_backpressure_test
#   8. aes_reset_test
#
#
# Usage:
#
#   ./run_vcs_aes128_uvm_regression.sh
#
#       -> NITEMS=100
#
#
#   ./run_vcs_aes128_uvm_regression.sh 1000
#
#       -> random/protocol tests use NITEMS=1000
# =============================================================================


# =============================================================================
# PATHS
# =============================================================================

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

SINGLE_RUNNER="${ROOT}/run_vcs_aes128_uvm_fsdb.sh"


# =============================================================================
# ARGUMENT
# =============================================================================

NITEMS="${1:-100}"


if [[ $# -gt 1 ]]; then

    echo "ERROR: too many arguments"
    echo
    echo "Usage:"
    echo "  $0"
    echo "  $0 100"
    echo "  $0 1000"

    exit 2

fi


if ! [[ "${NITEMS}" =~ ^[1-9][0-9]*$ ]]; then

    echo "ERROR: NITEMS must be a positive integer."

    exit 2

fi


# =============================================================================
# CHECK SINGLE TEST RUNNER
# =============================================================================

if [[ ! -f "${SINGLE_RUNNER}" ]]; then

    echo "ERROR: missing single-test runner:"
    echo
    echo "  ${SINGLE_RUNNER}"

    exit 2

fi


if [[ ! -x "${SINGLE_RUNNER}" ]]; then

    echo "ERROR: single-test runner is not executable:"
    echo
    echo "  ${SINGLE_RUNNER}"
    echo
    echo "Run:"
    echo
    echo "  chmod +x ${SINGLE_RUNNER}"

    exit 2

fi


# =============================================================================
# TEST LIST
# =============================================================================

TESTS=(

    aes_smoke_test

    aes_nist_test

    aes_zero_test

    aes_ones_test

    aes_random_test

    aes_back_to_back_test

    aes_backpressure_test

    aes_reset_test

)


# =============================================================================
# COUNTERS
# =============================================================================

PASSED=0

FAILED=0

FAILED_TESTS=()


# =============================================================================
# START
# =============================================================================

echo
echo "========================================================================"
echo " AES-128 UVM FULL REGRESSION"
echo "========================================================================"
echo
echo "NITEMS = ${NITEMS}"
echo
echo "Tests  = ${#TESTS[@]}"
echo
echo "========================================================================"
echo


# =============================================================================
# RUN TESTS
# =============================================================================

for TEST_NAME in "${TESTS[@]}"; do

    echo
    echo "========================================================================"
    echo " RUNNING: ${TEST_NAME}"
    echo " NITEMS : ${NITEMS}"
    echo "========================================================================"
    echo


    if "${SINGLE_RUNNER}" \
        "${TEST_NAME}" \
        "${NITEMS}"
    then

        PASSED=$((PASSED + 1))

        echo
        echo "REGRESSION PASS: ${TEST_NAME}"

    else

        FAILED=$((FAILED + 1))

        FAILED_TESTS+=(
            "${TEST_NAME}"
        )

        echo
        echo "REGRESSION FAIL: ${TEST_NAME}"

    fi


    echo
    echo "------------------------------------------------------------------------"

done


# =============================================================================
# FINAL SUMMARY
# =============================================================================

echo
echo
echo "========================================================================"
echo " AES-128 UVM REGRESSION SUMMARY"
echo "========================================================================"
echo
echo "TOTAL  : ${#TESTS[@]}"
echo "PASS   : ${PASSED}"
echo "FAIL   : ${FAILED}"
echo


if (( FAILED != 0 )); then

    echo "FAILED TESTS:"

    for TEST_NAME in "${FAILED_TESTS[@]}"; do

        echo "  - ${TEST_NAME}"

    done

    echo
    echo "========================================================================"
    echo "REGRESSION FAIL"
    echo "========================================================================"

    exit 1

fi


echo "All AES-128 UVM tests passed."
echo
echo "========================================================================"
echo "REGRESSION PASS"
echo "========================================================================"


exit 0