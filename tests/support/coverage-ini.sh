#!/usr/bin/env bash
# Turns on PHP coverage (pcov + tests/support/coverage-prepend.php) for the following CI steps.
# Usage: tests/support/coverage-ini.sh >> "$GITHUB_ENV"   – prints PHP_INI_SCAN_DIR, appending to PHP's own scan dir.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
dir="${RUNNER_TEMP:-/tmp}/nr-coverage-ini"
mkdir -p "$dir" "${NR_COVERAGE:?NR_COVERAGE must be set}"
# INFO: pcov replaces zend_execute_ex – with the JIT on, PHP warns on every start and the tests fail on that warning
printf 'pcov.enabled=1\npcov.directory=/\nopcache.jit=disable\nauto_prepend_file=%s/tests/support/coverage-prepend.php\n' "$root" > "$dir/nr-coverage.ini"
echo "PHP_INI_SCAN_DIR=:$dir"
