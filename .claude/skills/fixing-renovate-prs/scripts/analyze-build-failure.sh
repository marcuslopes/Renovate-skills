#!/usr/bin/env bash
# analyze-build-failure.sh
# Parses a build log file and produces a severity-categorized failure report.
#
# Usage:
#   bash analyze-build-failure.sh <build-log-file>
#   get_build_logs <BUILD_ID> | bash analyze-build-failure.sh /dev/stdin
#
# Output format:
#   CRITICAL: <message>   — build won't start (config/dependency errors)
#   HIGH:     <message>   — type errors, compilation failures
#   MEDIUM:   <message>   — test failures
#   LOW:      <message>   — lint warnings
#
# Exit codes:
#   0 — no failures detected (build appears clean)
#   1 — failures found

set -euo pipefail

INPUT="${1:?Usage: analyze-build-failure.sh <build-log-file>}"

if [[ ! -f "$INPUT" && "$INPUT" != "/dev/stdin" ]]; then
    echo "ERROR: File not found: $INPUT" >&2
    exit 1
fi

LOG=$(cat "$INPUT")

FOUND_FAILURES=false

print_severity() {
    local level="$1"
    local msg="$2"
    printf "%-10s %s\n" "${level}:" "$msg"
    FOUND_FAILURES=true
}

# ---------------------------------------------------------------------------
# CRITICAL — build cannot start or dependency resolution failed
# ---------------------------------------------------------------------------

# npm/yarn/pnpm install failures
while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    print_severity "CRITICAL" "$line"
done < <(echo "$LOG" | grep -iE \
    'npm ERR! code (ERESOLVE|ENOTFOUND|E404|EUNSUPPORTEDPROTOCOL)|
Could not resolve dependency|
peer dep missing|
ERESOLVE unable to resolve|
error: cannot find module|
Cannot find module|
Module not found:|
failed to load config|
Configuration.*error|
invalid configuration|
unresolved peer|
Package.*not found' \
    --no-filename 2>/dev/null | head -20 || true)

# Missing env var / secrets at startup
while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    print_severity "CRITICAL" "$line"
done < <(echo "$LOG" | grep -iE \
    'missing required (env|environment|secret|variable)|
required environment variable.*not set|
cannot read propert(y|ies).*undefined.*config' \
    --no-filename 2>/dev/null | head -10 || true)

# Docker / container startup failures
while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    print_severity "CRITICAL" "$line"
done < <(echo "$LOG" | grep -iE \
    'Error response from daemon|
failed to pull image|
container.*exited with code [^0]|
docker.*error' \
    --no-filename 2>/dev/null | head -10 || true)

# ---------------------------------------------------------------------------
# HIGH — compilation / type errors
# ---------------------------------------------------------------------------

# TypeScript errors
while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    print_severity "HIGH" "$line"
done < <(echo "$LOG" | grep -iE \
    'TS[0-9]+:.*error|
error TS[0-9]+|
TypeScript.*error' \
    --no-filename 2>/dev/null | head -30 || true)

# General compilation errors (Java, Go, Rust, C#, Python syntax)
while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    print_severity "HIGH" "$line"
done < <(echo "$LOG" | grep -iE \
    '^.*\.java:[0-9]+: error:|
^.*\.go:[0-9]+:[0-9]+:.*undefined|
^.*\.rs:[0-9]+:[0-9]+.*error\[|
Build FAILED.*error|
Compilation failed|
error\[E[0-9]+\]:|
SyntaxError:|
ImportError:|
ModuleNotFoundError:' \
    --no-filename 2>/dev/null | head -30 || true)

# Build tool failures
while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    print_severity "HIGH" "$line"
done < <(echo "$LOG" | grep -iE \
    'Process completed with exit code [^0]|
npm run build.*failed|
Build.*failed with [0-9]+ error|
webpack.*error|
rollup.*error|
vite.*error|
tsc.*error' \
    --no-filename 2>/dev/null | head -20 || true)

# Broken imports after dependency upgrade
while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    print_severity "HIGH" "$line"
done < <(echo "$LOG" | grep -iE \
    "The requested module '.*' does not provide an export|
does not export '|
has no exported member|
is not exported from|
named export.*not found" \
    --no-filename 2>/dev/null | head -20 || true)

# ---------------------------------------------------------------------------
# MEDIUM — test failures
# ---------------------------------------------------------------------------

while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    print_severity "MEDIUM" "$line"
done < <(echo "$LOG" | grep -iE \
    'FAIL[[:space:]]+[^ ]+\.test\.|
● .*>.*|
AssertionError:|
Expected.*received|
[0-9]+ (test|spec|suite)s? failed|
Tests:.*[0-9]+ failed|
FAILED[[:space:]].*\.(test|spec)\.(js|ts|jsx|tsx|py|java|go)|
E[[:space:]]+assert|
FAILED.*::.*::' \
    --no-filename 2>/dev/null | head -30 || true)

# ---------------------------------------------------------------------------
# LOW — lint / style warnings
# ---------------------------------------------------------------------------

while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    print_severity "LOW" "$line"
done < <(echo "$LOG" | grep -iE \
    'eslint.*warning|
warning.*eslint|
prettier.*warn|
[0-9]+ warning[s]? potentially fixable|
Lint.*warning|
deprecat(ed|ion) warning' \
    --no-filename 2>/dev/null | head -20 || true)

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

if ! $FOUND_FAILURES; then
    echo "No failures detected in build log."
    exit 0
fi

exit 1
