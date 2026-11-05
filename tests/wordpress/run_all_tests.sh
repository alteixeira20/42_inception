#!/usr/bin/env bash
# ==============================================================================
# Inception WordPress Service: Master Test Runner
# Runs static validation suite and unit/lifecycle mock suite.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "######################################################################"
echo "Running All WordPress Service Tests"
echo "######################################################################"
echo ""

echo ">>> Stage 1: Static Configuration and Security Validation"
"${SCRIPT_DIR}/test_config_validation.sh"
echo ""

echo ">>> Stage 2: Unit, Lifecycle, and Credential Isolation Tests"
"${SCRIPT_DIR}/test_wordpress_unit.sh"
echo ""

echo "######################################################################"
echo "All WordPress Service Test Suites Passed Successfully!"
echo "######################################################################"
