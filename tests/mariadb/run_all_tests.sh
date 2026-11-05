#!/usr/bin/env bash
# ==============================================================================
# Inception MariaDB Master Test Runner
# ==============================================================================
# Executes all offline mock, unit, and static compliance test suites for M2.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

echo "======================================================================"
echo "Starting Inception MariaDB Test Suite"
echo "======================================================================"

TOTAL_SUITES=0
PASSED_SUITES=0

run_suite() {
    local suite_script="$1"
    local suite_name="$2"
    TOTAL_SUITES=$((TOTAL_SUITES + 1))
    echo ""
    echo ">>> Running Suite: ${suite_name}"
    if "${suite_script}"; then
        PASSED_SUITES=$((PASSED_SUITES + 1))
        echo ">>> Suite PASSED: ${suite_name}"
    else
        echo ">>> Suite FAILED: ${suite_name}" >&2
        return 1
    fi
}

run_suite "${SCRIPT_DIR}/test_static_audit.sh" "Static Compliance and Security Audit"
run_suite "${SCRIPT_DIR}/test_entrypoint.sh" "Entrypoint and Lifecycle Invariants"
run_suite "${SCRIPT_DIR}/test_healthcheck.sh" "Readiness Healthcheck Invariants"
run_suite "${REPO_ROOT}/tests/test_invariants.sh" "Milestone M1 Baseline Regression Invariants"

echo ""
echo "======================================================================"
echo "Master Test Suite Complete: ${PASSED_SUITES}/${TOTAL_SUITES} suites passed"
echo "======================================================================"

if [[ ${PASSED_SUITES} -ne ${TOTAL_SUITES} ]]; then
    exit 1
fi
exit 0
